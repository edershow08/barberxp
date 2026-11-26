begin;
create table if not exists public.booking_opportunities_v96 (
 id uuid primary key default gen_random_uuid(),
 unit_id bigint not null references public.barberxp_units(id),
 requested_at timestamp without time zone not null check(isfinite(requested_at)),
 customer_type text not null check(customer_type in ('subscriber','walkin')),
 reason text not null check(reason in ('full','unavailable')),
 outcome text not null check(outcome in ('rescheduled','lost'))
);
create index if not exists booking_opportunities_unit_time_v96 on public.booking_opportunities_v96(unit_id,requested_at desc,id);
alter table public.booking_opportunities_v96 enable row level security;
revoke all on public.booking_opportunities_v96 from public,anon,authenticated;
grant select,insert,update(outcome) on public.booking_opportunities_v96 to authenticated;
drop policy if exists booking_opportunities_access_v96 on public.booking_opportunities_v96;
create policy booking_opportunities_access_v96 on public.booking_opportunities_v96 for all to authenticated
 using (public.can_manage_retention_v95(unit_id))
 with check (public.can_manage_retention_v95(unit_id));
notify pgrst,'reload schema';
commit;
