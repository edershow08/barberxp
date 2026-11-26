begin;
alter table public.retention_month_v95 add column if not exists referred_count integer;
do $$
begin
 if not exists (select 1 from pg_constraint where conrelid='public.retention_month_v95'::regclass and conname='retention_referred_count_v97') then
  alter table public.retention_month_v95 add constraint retention_referred_count_v97
   check (referred_count is null or (new_count is not null and referred_count between 0 and new_count));
 end if;
end $$;
notify pgrst,'reload schema';
commit;
