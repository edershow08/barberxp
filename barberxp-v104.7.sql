begin;
-- Preserve original state before migration; private, no client access.
create table if not exists public.bx1047_state_backup(user_id uuid primary key, state jsonb not null, saved_at timestamptz default now());
alter table public.bx1047_state_backup enable row level security;
revoke all on public.bx1047_state_backup from public,anon,authenticated;
insert into public.bx1047_state_backup(user_id,state) select user_id,state from public.barber_states on conflict do nothing;
-- Calculate only the current month's spendable balance when a season is stale.
create or replace function public.bx1047_rollover(uid uuid,s jsonb) returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare m text:=to_char(now() at time zone 'America/Sao_Paulo','YYYY-MM'); f timestamptz:=(m||'-01 00:00:00 America/Sao_Paulo')::timestamptz; t timestamptz:=((m||'-01')::date+interval '1 month') at time zone 'America/Sao_Paulo'; earned bigint; lost bigint; spent bigint; nick bigint;
begin
 if s->>'pointsMonth'=m then return s; end if;
 select coalesce(sum(a.points+coalesce((s->'approvalBonuses'->a.id::text->>'points')::int,0)),0) into earned from barber_actions a where a.user_id=uid and a.status='approved' and a.created_at>=f and a.created_at<t;
 select coalesce(sum(abs(coalesce((i->>'pointLoss')::int,0))),0) into lost from jsonb_array_elements(coalesce(s->'incidents','[]')) i where i->>'undoneAt' is null and i->>'createdAt' is not null and (i->>'createdAt')::timestamptz>=f and (i->>'createdAt')::timestamptz<t;
 select coalesce(sum(price),0) into spent from reward_redemptions where user_id=uid and season_key=m;
 select coalesce(sum(price),0) into nick from barberxp_nickname_purchases where user_id=uid and season_key=m;
 return s||jsonb_build_object('pointsMonth',m,'points',greatest(0,earned-lost-spent-nick),'rewards','[]'::jsonb);
end $$;
revoke all on function public.bx1047_rollover(uuid,jsonb) from public,anon,authenticated;
-- Server-side sync before own read; management may sync a target before legacy approvals.
create or replace function public.bx1047_sync(p_user uuid default null) returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare uid uuid:=coalesce(p_user,auth.uid()); s jsonb; n jsonb;
begin
 if not exists(select 1 from profiles where id=auth.uid() and active=true and (id=uid or role in ('leader','manager'))) then raise exception 'Acesso negado'; end if;
 select state into s from barber_states where user_id=uid for update;
 if not found then return; end if;
 n:=bx1047_rollover(uid,s);
 if n is distinct from s then update barber_states set state=n,updated_at=now() where user_id=uid; end if;
end $$;
revoke all on function public.bx1047_sync(uuid) from public,anon;
grant execute on function public.bx1047_sync(uuid) to authenticated;
-- Patch installed RPC in place, retaining all pricing, unit and approval rules.
do $$ declare f text; old text; new text; begin
 select pg_get_functiondef('public.bx103(text,jsonb)'::regprocedure) into f;
 old:='decision:=case when p_op='; new:='s:=public.bx1047_rollover(a.user_id,s); decision:=case when p_op=';
 if position('public.bx1047_rollover(a.user_id,s)' in f)=0 then
 if position(old in f)=0 then raise exception 'bx103 incompatível: nenhuma alteração aplicada'; end if;
 f:=replace(f,old,new);
 end if;
 old:='+score*(a.points+bonus_p)'; new:='+case when left(day,7)=left(today,7) then score*(a.points+bonus_p) else 0 end';
 if position(new in f)=0 then if position(old in f)=0 then raise exception 'bx103: fórmula incompatível'; end if; f:=replace(f,old,new); end if;
 execute f;
end $$;
-- Normalize before occurrence deductions and store purchases, even at midnight.
do $$ declare f text; a text; b text; begin
 select pg_get_functiondef('public.incident100_api(text,jsonb)'::regprocedure) into f;
 a:='old_p:=greatest('; b:='s:=public.bx1047_rollover(who,s); old_p:=greatest(';
 if position('public.bx1047_rollover(who,s)' in f)=0 then if position(a in f)=0 then raise exception 'Ocorrências incompatíveis'; end if; execute replace(f,a,b); end if;
 select pg_get_functiondef('public.redeem_team_reward(text,text,text,integer,text)'::regprocedure) into f;
 a:='current_points:=coalesce('; b:='current_state:=public.bx1047_rollover(auth.uid(),current_state); current_points:=coalesce(';
 if position('public.bx1047_rollover(auth.uid(),current_state)' in f)=0 then
 if position(a in f)=0 then raise exception 'Loja incompatível'; end if; execute replace(f,a,b); end if;
end $$;
-- Restore only stale monthly balances; XP and all historical counters stay intact.
update public.barber_states set state=public.bx1047_rollover(user_id,state),updated_at=now() where state->>'pointsMonth' is distinct from to_char(now() at time zone 'America/Sao_Paulo','YYYY-MM');
-- Persist career achievements without resetting or inventing past unlock dates.
create or replace function public.bx1047_achievements() returns trigger language plpgsql set search_path=public,pg_temp as $$
declare b jsonb:=coalesce(new.state->'careerBadges','{}'); k text; threshold int; v int; c jsonb:=coalesce(new.state->'counts','{}'); peak int;
begin
 if tg_op='UPDATE' then b:=coalesce(old.state->'careerBadges','{}')||b; end if;
 peak:=greatest(coalesce((new.state->>'careerPeakLevel')::int,1),floor(greatest(0,coalesce((new.state->>'xp')::int,0))/500.0)::int+1);
 if tg_op='UPDATE' then peak:=greatest(peak,coalesce((old.state->>'careerPeakLevel')::int,1)); end if;
 for k,threshold in select * from (values ('aprendiz',0),('talento',1000),('fade',5000),('tesoura',15000),('elite',30000),('lenda',60000)) q loop
 if coalesce((new.state->>'xp')::int,0)>=threshold and not (b ? k) then b:=b||jsonb_build_object(k,now()); end if; end loop;
 for k,threshold in select * from (values ('cortes',1000),('barbas',500),('extras',500),('produtos',100),('assinaturas',50)) q loop
 if coalesce((c->>k)::int,0)>=threshold and not (b ? k) then b:=b||jsonb_build_object(k,now()); end if; end loop;
 new.state:=new.state||jsonb_build_object('careerBadges',b,'careerPeakLevel',peak); return new;
end $$;
drop trigger if exists bx1047_achievements on public.barber_states;
create trigger bx1047_achievements before insert or update of state on public.barber_states for each row execute function public.bx1047_achievements();
update public.barber_states set state=state;

-- BarberXP v81 — ranking mensal igual para todos os colaboradores

create or replace function public.get_barber_month_ranking(p_month text default null)
returns jsonb
language plpgsql
security definer
set search_path=public,pg_temp
as $$
declare
  v_month text := coalesce(nullif(p_month,''),to_char(now() at time zone 'America/Sao_Paulo','YYYY-MM'));
  v_from timestamptz;
  v_to timestamptz;
  v_rows jsonb;
begin
  if not exists (
    select 1 from public.profiles
    where id=auth.uid() and active=true
  ) then
    raise exception 'Acesso permitido somente para colaborador ativo';
  end if;

  if v_month !~ '^\d{4}-(0[1-9]|1[0-2])$' then
    raise exception 'Mês inválido';
  end if;

  v_from := (v_month||'-01 00:00:00 America/Sao_Paulo')::timestamptz;
  v_to := ((v_month||'-01')::date+interval '1 month') at time zone 'America/Sao_Paulo';

  with ranking as (
    select
      p.id,
      p.full_name,
      p.email,
      p.role,
      greatest(0,coalesce(sum(a.xp + case when v_month>='2026-12' then coalesce((bs.state->'approvalBonuses'->a.id::text->>'xp')::int,0) else 0 end),0) - case when v_month>='2026-12' then (select coalesce(sum(abs(coalesce((i->>'loss')::int,0))),0) from jsonb_array_elements(coalesce(bs.state->'incidents','[]')) i where i->>'undoneAt' is null and i->>'createdAt' is not null and (i->>'createdAt')::timestamptz>=v_from and (i->>'createdAt')::timestamptz<v_to) else 0 end)::integer as xp,
      coalesce(sum(a.points),0)::integer as generated_points,
      count(a.id)::integer as actions,
      count(a.id) filter (where a.action_key='cortes')::integer as cortes,
      count(a.id) filter (where a.action_key='barbas')::integer as barbas,
      count(a.id) filter (where a.action_key='extras')::integer as extras,
      count(a.id) filter (where a.action_key='produtos')::integer as produtos,
      count(a.id) filter (where a.action_key='assinaturas')::integer as assinaturas,
      count(a.id) filter (where a.action_key='reativacoes')::integer as reativacoes,
      case
        when coalesce(bs.state->>'pointsMonth','')=v_month
          then coalesce(nullif(bs.state->>'points','')::numeric,0)::integer
        else 0
      end as available_points
    from public.profiles p
    left join public.barber_actions a
      on a.user_id=p.id
      and a.status='approved'
      and a.created_at>=v_from
      and a.created_at<v_to
    left join public.barber_states bs on bs.user_id=p.id
    where (p.active=true or (v_month<to_char(now() at time zone 'America/Sao_Paulo','YYYY-MM') and exists(
      select 1 from public.barber_actions past where past.user_id=p.id and past.status='approved' and past.created_at>=v_from and past.created_at<v_to
    ))) and p.role in ('leader','barber')
    group by p.id,p.full_name,p.email,p.role,bs.state
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',id,
    'full_name',full_name,
    'email',email,
    'role',role,
    'xp',xp,
    'generated_points',generated_points,
    'available_points',available_points,
    'actions',actions,
    'cortes',cortes,
    'barbas',barbas,
    'extras',extras,
    'produtos',produtos,
    'assinaturas',assinaturas,
    'reativacoes',reativacoes
  ) order by xp desc,generated_points desc,full_name),'[]'::jsonb)
  into v_rows
  from ranking;

  return jsonb_build_object(
    'month',v_month,
    'rows',v_rows,
    'updated_at',now()
  );
end $$;

revoke all on function public.get_barber_month_ranking(text) from public;
grant execute on function public.get_barber_month_ranking(text) to authenticated;

notify pgrst, 'reload schema';

commit;
