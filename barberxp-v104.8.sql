begin;
create table if not exists public.bx108_commissions (
 user_id uuid not null references public.profiles(id), month_key text not null check(month_key ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
 avulsos numeric(12,2) not null check(avulsos>=0), extras numeric(12,2) not null check(extras>=0), produtos numeric(12,2) not null check(produtos>=0), clube numeric(12,2) not null check(clube>=0), premios numeric(12,2) not null check(premios>=0),
 released_at timestamptz not null default now(), released_by uuid not null references public.profiles(id), primary key(user_id,month_key)
);
alter table public.bx108_commissions enable row level security;
revoke all on public.bx108_commissions from public,anon,authenticated;
create or replace function public.bx108_my_commissions() returns jsonb language sql stable security definer set search_path=public,pg_temp as $$
 select coalesce(jsonb_agg(jsonb_build_object('month_key',month_key,'total',avulsos+extras+produtos+clube,'avulsos',avulsos,'extras',extras,'produtos',produtos,'clube',clube,'premios',premios) order by month_key),'[]'::jsonb) from public.bx108_commissions where user_id=auth.uid() and exists(select 1 from public.profiles where id=auth.uid() and active=true);
$$;
create or replace function public.bx108_release_commission(p jsonb) returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare uid uuid := (p->>'uid')::uuid; m text := p->>'month';
begin
 if not exists(select 1 from public.profiles where id=auth.uid() and role='leader' and active=true) then raise exception 'Acesso negado'; end if;
 if m is null or m !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' or m>=to_char(now() at time zone 'America/Sao_Paulo','YYYY-MM') then raise exception 'Somente competências encerradas'; end if;
 if not exists(select 1 from public.profiles where id=uid and active=true and role in ('barber','manager')) then raise exception 'Colaborador inválido'; end if;
 insert into public.bx108_commissions(user_id,month_key,avulsos,extras,produtos,clube,premios,released_by) values(uid,m,(p->>'avulsos')::numeric,(p->>'extras')::numeric,(p->>'produtos')::numeric,(p->>'clube')::numeric,(p->>'premios')::numeric,auth.uid());
 exception when unique_violation then raise exception 'Competência já liberada. Não foi alterada.';
end; $$;
revoke all on function public.bx108_my_commissions() from public,anon;
revoke all on function public.bx108_release_commission(jsonb) from public,anon;
grant execute on function public.bx108_my_commissions() to authenticated;
grant execute on function public.bx108_release_commission(jsonb) to authenticated;
commit;
