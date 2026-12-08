-- Run against a local database with Laundry migrations 004 and 005 applied.
\set ON_ERROR_STOP on
begin;

insert into auth.users (id) values
  ('a0000000-0000-4000-8000-000000000001'),
  ('a0000000-0000-4000-8000-000000000002'),
  ('a0000000-0000-4000-8000-000000000003');
insert into public.households (id, name) values ('b0000000-0000-4000-8000-000000000001', 'Laundry test household');
insert into public.household_members (household_id, user_id) values
  ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001'),
  ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002');

set local role authenticated;
set local request.jwt.claim.sub = 'a0000000-0000-4000-8000-000000000001';

do $$
declare
  household constant uuid := 'b0000000-0000-4000-8000-000000000001';
  batch constant uuid := 'c0000000-0000-4000-8000-000000000001';
  today constant date := (now() at time zone 'Asia/Jakarta')::date;
  shirt uuid;
begin
  perform public.create_laundry_batch(batch, household, today - 5,
    '[{"name":"Work shirts","quantity":3},{"name":"Towels","quantity":2}]');
  select id into strict shirt from public.laundry_items where batch_id = batch and position = 1;
  perform public.set_laundry_return(batch, shirt, '{}', 2, today - 3);
  perform public.close_laundry_batch(batch,
    (select jsonb_object_agg(id, returns) from public.laundry_items where batch_id = batch), 'Missing one shirt.');
end;
$$;

set local request.jwt.claim.sub = 'a0000000-0000-4000-8000-000000000003';
do $$
begin
  begin
    perform public.reopen_laundry_batch('c0000000-0000-4000-8000-000000000001', now());
    raise sqlstate 'P0004' using message = 'non-member reopened batch';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.edit_laundry_batch('c0000000-0000-4000-8000-000000000001', current_date, '{}', current_date, '[]');
    raise sqlstate 'P0004' using message = 'non-member edited batch';
  exception when insufficient_privilege then null;
  end;
end;
$$;

set local request.jwt.claim.sub = 'a0000000-0000-4000-8000-000000000002';

do $$
declare
  batch constant uuid := 'c0000000-0000-4000-8000-000000000001';
  today constant date := (now() at time zone 'Asia/Jakarta')::date;
  drop_off constant date := today - 5;
  shirt uuid;
  closed timestamptz;
  snapshot jsonb;
  edited_items jsonb;
begin
  select closed_at into strict closed from public.laundry_batches where id = batch;
  select id into strict shirt from public.laundry_items where batch_id = batch and position = 1;
  select jsonb_object_agg(id, jsonb_build_object('name', name, 'owner_key', owner_key, 'quantity', quantity, 'returns', returns))
    into snapshot from public.laundry_items where batch_id = batch;
  edited_items := jsonb_build_array(
    jsonb_build_object('id', shirt, 'name', 'Striped work shirts', 'owner_key', 'shared', 'quantity', 4),
    jsonb_build_object('name', 'Bath mat', 'quantity', 1)
  );

  begin
    perform public.edit_laundry_batch(batch, drop_off, snapshot, drop_off, edited_items);
    raise sqlstate 'P0004' using message = 'closed batch was edited';
  exception when serialization_failure then null;
  end;
  begin
    perform public.reopen_laundry_batch(batch, closed - interval '1 second');
    raise sqlstate 'P0004' using message = 'reopen accepted a stale closure';
  exception when serialization_failure then null;
  end;
  perform public.reopen_laundry_batch(batch, closed);
  perform public.reopen_laundry_batch(batch, closed);
  assert (select closed_at is null and discrepancy_note = 'Missing one shirt.' from public.laundry_batches where id = batch);

  begin
    perform public.edit_laundry_batch(batch, drop_off, snapshot, drop_off, jsonb_build_array(edited_items->1));
    raise sqlstate 'P0004' using message = 'edit removed an item with returns';
  exception when raise_exception then
    assert sqlerrm = 'Items with recorded returns cannot be removed.';
  end;
  begin
    perform public.edit_laundry_batch(batch, drop_off, snapshot, drop_off, jsonb_set(edited_items, '{0,quantity}', '1'));
    raise sqlstate 'P0004' using message = 'edit lowered quantity below returned';
  exception when raise_exception then
    assert sqlerrm = 'Quantity sent cannot be less than the quantity returned.';
  end;
  assert (select count(*) from public.laundry_items where batch_id = batch) = 2, 'failed edit partially deleted rows';
  begin
    perform public.edit_laundry_batch(batch, drop_off, snapshot, today - 2, edited_items);
    raise sqlstate 'P0004' using message = 'edit moved drop-off past a recorded return';
  exception when raise_exception then
    assert sqlerrm = 'The drop-off date cannot be after a recorded return.';
  end;

  perform public.edit_laundry_batch(batch, drop_off, snapshot, today - 4, edited_items);
  assert (select sent_on = today - 4 from public.laundry_batches where id = batch);
  assert (select name = 'Striped work shirts' and quantity = 4 and owner_label = 'Shared'
    and returns = jsonb_build_object(to_char(today - 3, 'YYYY-MM-DD'), 2)
    from public.laundry_items where id = shirt), 'edit did not preserve dated returns on the same item';
  assert (select count(*) from public.laundry_items where batch_id = batch) = 2;
  assert exists (select 1 from public.laundry_items where batch_id = batch and name = 'Bath mat' and returns = '{}');
  assert not exists (select 1 from public.laundry_items where batch_id = batch and name = 'Towels');

  begin
    perform public.edit_laundry_batch(batch, drop_off, snapshot, today - 4, edited_items);
    raise sqlstate 'P0004' using message = 'stale edit overwrote updates';
  exception when serialization_failure then null;
  end;
end;
$$;

rollback;
