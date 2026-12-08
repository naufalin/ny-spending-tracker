-- Run against a local database with Laundry migrations 004 through 006 applied.
\set ON_ERROR_STOP on
begin;

insert into auth.users (id) values
  ('a0000000-0000-4000-8000-000000000001'),
  ('a0000000-0000-4000-8000-000000000002'),
  ('a0000000-0000-4000-8000-000000000003');
insert into public.households (id, name) values
  ('b0000000-0000-4000-8000-000000000001', 'Laundry test household');
insert into public.household_members (household_id, user_id) values
  ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001'),
  ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002');

set local role authenticated;
set local request.jwt.claim.sub = 'a0000000-0000-4000-8000-000000000001';

do $$
declare
  household constant uuid := 'b0000000-0000-4000-8000-000000000001';
  open_batch constant uuid := 'c0000000-0000-4000-8000-000000000001';
  closed_batch constant uuid := 'c0000000-0000-4000-8000-000000000002';
  sent constant date := (now() at time zone 'Asia/Jakarta')::date - 3;
  item uuid;
begin
  perform public.create_laundry_batch(open_batch, household, sent, '[{"name":"Shirts","quantity":2}]');
  perform public.create_laundry_batch(closed_batch, household, sent, '[{"name":"Towel","quantity":1}]');
  select id into strict item from public.laundry_items where batch_id = closed_batch;
  perform public.set_laundry_return(closed_batch, item, '{}', 1, sent + 1);
  perform public.close_laundry_batch(closed_batch,
    (select jsonb_object_agg(id, returns) from public.laundry_items where batch_id = closed_batch), null);
end;
$$;

set local request.jwt.claim.sub = 'a0000000-0000-4000-8000-000000000003';

do $$
begin
  begin
    perform public.delete_laundry_batch('c0000000-0000-4000-8000-000000000002', current_date, null, '{}');
    raise sqlstate 'P0004' using message = 'non-member deleted a batch';
  exception when insufficient_privilege then null;
  end;
end;
$$;

set local request.jwt.claim.sub = 'a0000000-0000-4000-8000-000000000002';

do $$
declare
  open_batch constant uuid := 'c0000000-0000-4000-8000-000000000001';
  closed_batch constant uuid := 'c0000000-0000-4000-8000-000000000002';
  entry record;
  item uuid;
  stale jsonb;
begin
  select id into strict item from public.laundry_items where batch_id = open_batch;
  select jsonb_object_agg(id, jsonb_build_object('name', name, 'owner_key', owner_key, 'quantity', quantity, 'returns', returns))
    into stale from public.laundry_items where batch_id = open_batch;
  perform public.set_laundry_return(open_batch, item, '{}', 1, (now() at time zone 'Asia/Jakarta')::date);
  begin
    perform public.delete_laundry_batch(open_batch,
      (select sent_on from public.laundry_batches where id = open_batch), null, stale);
    raise sqlstate 'P0004' using message = 'stale delete erased a newly recorded return';
  exception when serialization_failure then null;
  end;
  assert (select returns <> '{}' from public.laundry_items where id = item);

  for entry in
    select b.id, b.sent_on, b.closed_at,
      jsonb_object_agg(i.id, jsonb_build_object('name', i.name, 'owner_key', i.owner_key, 'quantity', i.quantity, 'returns', i.returns)) as items
    from public.laundry_batches b join public.laundry_items i on i.batch_id = b.id
    where b.id in (open_batch, closed_batch)
    group by b.id
  loop
    perform public.delete_laundry_batch(entry.id, entry.sent_on, entry.closed_at, entry.items);
  end loop;
  assert not exists (select 1 from public.laundry_batches where id in (open_batch, closed_batch));
end;
$$;

-- Check the actual child rows as their owner, since RLS could hide orphans.
reset role;
do $$
begin
  assert not exists (select 1 from public.laundry_items where batch_id in
    ('c0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000002'));
end;
$$;

rollback;
