begin;
create table if not exists public.retention_month_v95 (
 unit_id bigint not null references public.barberxp_units(id), month date not null check(extract(day from month)=1),
 new_count integer check(new_count>=0), canceled integer check(canceled>=0),
 active_base integer check(active_base>=0), overdue integer check(overdue>=0),
 frequency numeric(8,2) check(frequency>=0),
 primary key(unit_id,month), check(overdue<=active_base)
);
create table if not exists public.retention_clients_v95 (
 id uuid primary key default gen_random_uuid(), unit_id bigint not null references public.barberxp_units(id),
 name text not null check(length(btrim(name)) between 1 and 120),
 last_visit date not null, last_contact date, note text not null default '' check(length(note)<=500),
 archived boolean not null default false
);
create or replace function public.can_manage_retention_v95(p_unit bigint) returns boolean
language sql stable security definer set search_path=public,pg_temp as $$
 select exists(select 1 from profiles p left join barberxp_member_units m on m.user_id=p.id
 where p.id=auth.uid() and p.active and (p.role='leader' or (p.role='manager' and m.unit_id=p_unit)))
$$;
revoke all on function public.can_manage_retention_v95(bigint) from public,anon;
grant execute on function public.can_manage_retention_v95(bigint) to authenticated;
create or replace function public.retention_units_v95() returns table(id bigint,name text)
language sql stable security definer set search_path=public,pg_temp as $$
 select u.id,u.name from barberxp_units u where can_manage_retention_v95(u.id) order by u.id
$$;
revoke all on function public.retention_units_v95() from public,anon;
grant execute on function public.retention_units_v95() to authenticated;
alter table public.retention_month_v95 enable row level security;
alter table public.retention_clients_v95 enable row level security;
revoke all on public.retention_month_v95,public.retention_clients_v95 from public,anon,authenticated;
grant select,insert,update on public.retention_month_v95,public.retention_clients_v95 to authenticated;
drop policy if exists retention_access_v95 on public.retention_month_v95;
create policy retention_access_v95 on public.retention_month_v95 for all to authenticated using (can_manage_retention_v95(unit_id)) with check(can_manage_retention_v95(unit_id));
drop policy if exists retention_access_v95 on public.retention_clients_v95;
create policy retention_access_v95 on public.retention_clients_v95 for all to authenticated using (can_manage_retention_v95(unit_id)) with check(can_manage_retention_v95(unit_id));
notify pgrst,'reload schema';
commit;
