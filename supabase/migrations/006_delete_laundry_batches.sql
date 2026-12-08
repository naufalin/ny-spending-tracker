begin;

create function public.delete_laundry_batch(
  p_batch_id uuid, p_expected_sent_on date, p_expected_closed_at timestamptz, p_expected_items jsonb
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_batch public.laundry_batches%rowtype;
  v_items jsonb;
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

  select jsonb_object_agg(i.id, jsonb_build_object(
    'name', i.name, 'owner_key', i.owner_key, 'quantity', i.quantity, 'returns', i.returns
  )) into v_items
  from public.laundry_items i where i.batch_id = p_batch_id;

  if v_batch.sent_on is distinct from p_expected_sent_on
    or v_batch.closed_at is distinct from p_expected_closed_at
    or v_items is distinct from p_expected_items then
    raise exception 'This batch changed. Review the latest version before deleting it.' using errcode = '40001';
  end if;

  delete from public.laundry_batches where id = p_batch_id;
end;
$$;

revoke execute on function public.delete_laundry_batch(uuid, date, timestamptz, jsonb) from public, anon;
grant execute on function public.delete_laundry_batch(uuid, date, timestamptz, jsonb) to authenticated;

commit;
