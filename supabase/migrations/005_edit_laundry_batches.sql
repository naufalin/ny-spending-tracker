begin;

-- Keep the discrepancy note available when a batch is reopened.
alter table public.laundry_batches drop constraint laundry_batches_check;

create function public.reopen_laundry_batch(p_batch_id uuid, p_closed_at timestamptz)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_batch public.laundry_batches%rowtype;
begin
  select b.* into v_batch
  from public.laundry_batches b
  where b.id = p_batch_id and exists (
    select 1 from public.household_members m
    where m.household_id = b.household_id and m.user_id = auth.uid()
  )
  for update;

  if not found then
    raise exception 'Laundry batch not found.' using errcode = '42501';
  end if;
  if v_batch.closed_at is null then return; end if;
  if v_batch.closed_at is distinct from p_closed_at then
    raise exception 'This batch was closed again. Review it before reopening.' using errcode = '40001';
  end if;

  update public.laundry_batches set closed_at = null where id = p_batch_id;
end;
$$;

create function public.edit_laundry_batch(
  p_batch_id uuid, p_expected_sent_on date, p_expected_items jsonb, p_sent_on date, p_items jsonb
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_batch public.laundry_batches%rowtype;
  v_snapshot jsonb;
  v_input record;
  v_item public.laundry_items%rowtype;
  v_label text;
  v_last_position integer;
begin
  select b.* into v_batch
  from public.laundry_batches b
  where b.id = p_batch_id and exists (
    select 1 from public.household_members m
    where m.household_id = b.household_id and m.user_id = auth.uid()
  )
  for update;

  if not found then
    raise exception 'Laundry batch not found.' using errcode = '42501';
  end if;
  if v_batch.closed_at is not null then
    raise exception 'Reopen this batch before editing it.' using errcode = '40001';
  end if;

  select jsonb_object_agg(i.id, jsonb_build_object(
      'name', i.name, 'owner_key', i.owner_key, 'quantity', i.quantity, 'returns', i.returns
    )), coalesce(max(i.position), 0) into v_snapshot, v_last_position
  from public.laundry_items i where i.batch_id = p_batch_id;

  if v_batch.sent_on is distinct from p_expected_sent_on or v_snapshot is distinct from p_expected_items then
    raise exception 'This batch changed. Review the latest version before editing.' using errcode = '40001';
  end if;

  if p_sent_on is null or p_sent_on > (now() at time zone 'Asia/Jakarta')::date then
    raise exception 'Choose a drop-off date no later than today.';
  end if;
  if exists (
    select 1 from public.laundry_items i
    cross join lateral jsonb_object_keys(i.returns) as r(day)
    where i.batch_id = p_batch_id and r.day::date < p_sent_on
  ) then
    raise exception 'The drop-off date cannot be after a recorded return.';
  end if;

  if jsonb_typeof(p_items) is distinct from 'array' then
    raise exception 'Enter at least one item.';
  end if;
  if jsonb_array_length(p_items) not between 1 and 100 then
    raise exception 'Enter between 1 and 100 item rows.';
  end if;
  if exists (
    select 1 from jsonb_to_recordset(p_items) as input(id uuid)
    where input.id is not null group by input.id having count(*) > 1
  ) then
    raise exception 'Each existing item can appear only once.';
  end if;
  if exists (
    select 1 from public.laundry_items i
    where i.batch_id = p_batch_id and i.returns <> '{}'::jsonb and not exists (
      select 1 from jsonb_to_recordset(p_items) as input(id uuid) where input.id = i.id
    )
  ) then
    raise exception 'Items with recorded returns cannot be removed.';
  end if;

  delete from public.laundry_items i
  where i.batch_id = p_batch_id and not exists (
    select 1 from jsonb_to_recordset(p_items) as input(id uuid) where input.id = i.id
  );

  for v_input in
    select (entry->>'id')::uuid as id, btrim(entry->>'name') as name,
      entry->>'owner_key' as owner_key, (entry->>'quantity')::integer as quantity
    from jsonb_array_elements(p_items) with ordinality as rows(entry, position)
    order by position
  loop
    select * into v_item from public.laundry_items i
    where i.id = v_input.id and i.batch_id = p_batch_id;

    if v_input.id is not null and not found then
      raise exception 'Laundry item not found in this batch.';
    end if;
    if v_input.quantity < (
      select coalesce(sum(value::integer), 0) from jsonb_each_text(v_item.returns)
    ) then
      raise exception 'Quantity sent cannot be less than the quantity returned.';
    end if;

    if v_input.owner_key is not distinct from v_item.owner_key then
      v_label := v_item.owner_label;
    elsif v_input.owner_key = 'shared' then
      v_label := 'Shared';
    elsif v_input.owner_key is null then
      v_label := null;
    else
      select owner.label into v_label from public.laundry_owners(v_batch.household_id) owner
      where owner.key = v_input.owner_key;
      if not found then
        raise exception 'Choose a current household member as the owner.';
      end if;
    end if;

    if v_input.id is null then
      v_last_position := v_last_position + 1;
      insert into public.laundry_items (batch_id, position, name, owner_key, owner_label, quantity)
      values (p_batch_id, v_last_position, v_input.name, v_input.owner_key, v_label, v_input.quantity);
    else
      update public.laundry_items
      set name = v_input.name, owner_key = v_input.owner_key, owner_label = v_label, quantity = v_input.quantity
      where id = v_input.id;
    end if;
  end loop;

  update public.laundry_batches set sent_on = p_sent_on where id = p_batch_id;
end;
$$;

revoke execute on function public.reopen_laundry_batch(uuid, timestamptz),
  public.edit_laundry_batch(uuid, date, jsonb, date, jsonb) from public, anon;
grant execute on function public.reopen_laundry_batch(uuid, timestamptz),
  public.edit_laundry_batch(uuid, date, jsonb, date, jsonb) to authenticated;

commit;
