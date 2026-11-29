begin;
create table if not exists public.natal98_cases(
 id uuid primary key default gen_random_uuid(), unit bigint not null references public.barberxp_units,
 code text not null check(length(code) between 1 and 100), name text not null check(length(name) between 1 and 120),
 kind text not null check(kind in ('assinante','avulso')), last_visit date not null,
 unique(unit,code));
create table if not exists public.natal98_log(
 id uuid primary key default gen_random_uuid(), case_id uuid not null references public.natal98_cases,
 actor uuid not null references public.profiles, at timestamptz not null default now(),
 status text not null check(status in ('contatado','sem resposta','agendado','recuperado')));
create unique index if not exists natal98_once on public.natal98_log(case_id) where status='recuperado';
create table if not exists public.natal98_events(
 id uuid primary key default gen_random_uuid(), unit bigint not null references public.barberxp_units,
 actor uuid not null references public.profiles, day date not null, kind text not null check(kind in ('assinaturas','produtos','extras','recuperacao')),
 reference text not null check(length(reference) between 1 and 100), amount numeric(12,2) not null check(amount>=0),
 case_id uuid references public.natal98_cases,
 state text not null default 'pendente' check(state in ('pendente','aprovado','recusado')),
 reviewer uuid references public.profiles, unique(unit,kind,reference),
 check((kind='recuperacao')=(case_id is not null)));
create unique index if not exists natal98_case_event on public.natal98_events(case_id) where case_id is not null and state<>'recusado';
create table if not exists public.natal98_goals(
 actor uuid not null references public.profiles, unit bigint not null references public.barberxp_units,
 kind text not null check(kind in ('assinaturas','produtos','extras','recuperacao')),
 tier int not null check(tier between 1 and 3), target numeric(12,2) not null check(target>0),
 reward numeric(12,2) not null check(reward>=0), primary key(actor,unit,kind,tier));
create table if not exists public.natal98_pool(tier int primary key check(tier between 1 and 3),target numeric(12,2) not null check(target>0),reward numeric(12,2) not null check(reward>=0));
insert into public.natal98_pool values (1,35000,500),(2,40000,1000),(3,45000,1500) on conflict do nothing;
create table if not exists public.natal98_finance(day date not null, unit bigint not null references public.barberxp_units,
 revenue numeric(12,2) not null check(revenue>=0), baseline numeric(12,2) not null check(baseline>=0), margin numeric(5,2) not null check(margin between 0 and 100), primary key(day,unit));
alter table public.natal98_cases enable row level security;
alter table public.natal98_log enable row level security;
alter table public.natal98_events enable row level security;
alter table public.natal98_goals enable row level security;
alter table public.natal98_pool enable row level security;
alter table public.natal98_finance enable row level security;
revoke all on public.natal98_cases,public.natal98_log,public.natal98_events,public.natal98_goals,public.natal98_pool,public.natal98_finance from public,anon,authenticated;

create or replace function public.natal98(p_op text,p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare
 me uuid:=auth.uid(); role_now text; home bigint; u bigint; person uuid;
 d1 date; d2 date; k text; st text; ref text; c uuid; v numeric;
 j jsonb; evt public.natal98_events%rowtype; case_row public.natal98_cases%rowtype;
 today date:=(now() at time zone 'America/Sao_Paulo')::date;
 dec1 constant date:=date '2026-12-01'; jan1 constant date:=date '2027-01-01';
begin
 select x.role,m.unit_id into role_now,home from profiles x left join barberxp_member_units m on m.user_id=x.id where x.id=me and x.active;
 if role_now is null or role_now not in ('leader','manager','barber') then raise exception 'Conta sem acesso'; end if;
 u:=nullif(p->>'unit','')::bigint;
 if role_now<>'leader' and (home is null or (u is not null and u<>home)) then raise exception 'Selecione sua unidade vinculada'; end if;
 if role_now<>'leader' then u:=home; end if;
 if p_op='units' then
  return (select coalesce(jsonb_agg(to_jsonb(t)),'[]') from (select id,name from barberxp_units where role_now='leader' or id=home order by id) t);
 end if;
 if p_op='read' then
  d1:=coalesce(nullif(p->>'from','')::date,dec1); d2:=coalesce(nullif(p->>'to','')::date,jan1);
  person:=nullif(p->>'person','')::uuid;
  if d1>=d2 or d2-d1>366 then raise exception 'Escolha um período válido de até 366 dias'; end if;
  return (
   with units as (select id from barberxp_units where u is null or id=u),
   crew as (select x.id,x.full_name as name,m.unit_id as unit,x.role from profiles x left join barberxp_member_units m on m.user_id=x.id
     where x.active and (role_now in ('leader','manager') or x.id=me) and (u is null or m.unit_id=u or (role_now='leader' and x.id=me))),
   approved as (
     select a.user_id as actor,a.barberxp_unit_id as unit,(a.created_at at time zone 'America/Sao_Paulo')::date as day,
       a.action_key as kind,case when jsonb_typeof(a.metadata->'sale_price')='number' and a.action_key='produtos' then (a.metadata->>'sale_price')::numeric else 0 end as amount
     from barber_actions a where a.status='approved' and a.action_key in ('assinaturas','produtos','extras')
       and a.created_at >= (least(d1,dec1)::timestamp at time zone 'America/Sao_Paulo') and a.created_at < (greatest(d2,jan1)::timestamp at time zone 'America/Sao_Paulo')
       and (u is null or a.barberxp_unit_id=u) and (role_now in ('leader','manager') or a.user_id=me)
     union all
     select e.actor,e.unit,e.day,e.kind,e.amount from natal98_events e where e.state='aprovado'
       and (u is null or e.unit=u) and (role_now in ('leader','manager') or e.actor=me)
       and not exists (
         select 1 from barber_actions a where a.status='approved' and a.action_key=e.kind
         and (lower(btrim(coalesce(a.metadata->>'reference','')))=e.reference or ('bx:'||a.id::text)=e.reference)
         and (a.barberxp_unit_id=e.unit or a.barberxp_unit_id is null)
       )
   ), totals as (
     select actor,unit,kind,count(*) as qty,sum(amount) as amount from approved
     where day>=d1 and day<d2 and (person is null or actor=person) group by actor,unit,kind
   ), goals as (
     select g.*,coalesce(s.progress,0) as progress from natal98_goals g
     left join lateral (select case when g.kind='produtos' then sum(a.amount) else count(*)::numeric end as progress
       from approved a where a.actor=g.actor and a.unit=g.unit and a.kind=g.kind and a.day>=dec1 and a.day<jan1) s on true
     where (u is null or g.unit=u) and (role_now in ('leader','manager') or g.actor=me)
   ), earned as (
     select distinct on(actor,unit,kind) actor,unit,kind,tier,reward from goals where progress>=target order by actor,unit,kind,tier desc
   ), cases as (
     select b.*,coalesce(h.status,'pendente') as status,(select max(l.at) from natal98_log l where l.case_id=b.id and l.status in ('contatado','sem resposta','agendado')) as last_contact
     from natal98_cases b left join lateral (select l.status from natal98_log l where l.case_id=b.id order by l.at desc,l.id desc limit 1) h on true
     where role_now in ('leader','manager') and (u is null or b.unit=u)
   )
   select jsonb_build_object('role',role_now,'me',me,
     'crew',coalesce((select jsonb_agg(to_jsonb(t)) from crew t),'[]'),
     'totals',coalesce((select jsonb_agg(to_jsonb(t)) from totals t),'[]'),
     'goals',coalesce((select jsonb_agg(to_jsonb(g) order by g.kind,g.tier) from goals g),'[]'),
     'earned',coalesce((select jsonb_agg(to_jsonb(e)) from earned e),'[]'),
     'events',coalesce((select jsonb_agg(to_jsonb(t)) from (select * from natal98_events e where (u is null or e.unit=u) and (role_now in ('leader','manager') or e.actor=me) and (person is null or e.actor=person) and (e.state='pendente' or (e.day>=d1 and e.day<d2)) order by e.day desc,e.id limit 200) t),'[]'),
     'cases',coalesce((select jsonb_agg(to_jsonb(b) order by b.last_visit) from cases b),'[]'),
     'contacted',(select count(distinct l.case_id) from natal98_log l join cases b on b.id=l.case_id where l.status in ('contatado','sem resposta','agendado') and (l.at at time zone 'America/Sao_Paulo')::date>=d1 and (l.at at time zone 'America/Sao_Paulo')::date<d2 and (person is null or l.actor=person)),
     'converted',(select count(distinct l.case_id) from natal98_log l join cases b on b.id=l.case_id where l.status='agendado' and (l.at at time zone 'America/Sao_Paulo')::date>=d1 and (l.at at time zone 'America/Sao_Paulo')::date<d2 and (person is null or l.actor=person) and exists(select 1 from natal98_log c where c.case_id=l.case_id and c.status in ('contatado','sem resposta','agendado') and (c.at at time zone 'America/Sao_Paulo')::date>=d1 and (c.at at time zone 'America/Sao_Paulo')::date<d2 and (person is null or c.actor=person))),
     'returned_contacted',(select count(distinct e.case_id) from natal98_events e join cases b on b.id=e.case_id where e.state='aprovado' and e.day>=d1 and e.day<d2 and (person is null or e.actor=person) and exists(select 1 from natal98_log l where l.case_id=e.case_id and l.status in ('contatado','sem resposta','agendado') and (l.at at time zone 'America/Sao_Paulo')::date>=d1 and (l.at at time zone 'America/Sao_Paulo')::date<d2 and (person is null or l.actor=person))),
     'pool',coalesce((select jsonb_agg(to_jsonb(t) order by tier) from natal98_pool t),'[]'),
     'pool_revenue',coalesce((select sum(revenue) from natal98_finance where day>=dec1 and day<jan1),0),
     'pool_eligible',(select count(distinct g.actor) from natal98_goals g join profiles x on x.id=g.actor and x.active
       where g.target<= (select case when g.kind='produtos' then coalesce(sum(q.amount),0) else count(*)::numeric end from (
         select (case when g.kind='produtos' and jsonb_typeof(a.metadata->'sale_price')='number' then (a.metadata->>'sale_price')::numeric else 0 end) amount
         from barber_actions a where a.user_id=g.actor and a.barberxp_unit_id=g.unit and a.action_key=g.kind and a.status='approved' and a.created_at >= (dec1::timestamp at time zone 'America/Sao_Paulo') and a.created_at < (jan1::timestamp at time zone 'America/Sao_Paulo') and g.kind<>'recuperacao'
         union all select e.amount from natal98_events e where e.actor=g.actor and e.unit=g.unit and e.kind=g.kind and e.state='aprovado' and e.day>=dec1 and e.day<jan1
         and not exists(select 1 from barber_actions a where a.action_key=e.kind and a.status='approved' and (a.barberxp_unit_id=e.unit or a.barberxp_unit_id is null) and (('bx:'||a.id::text)=e.reference or lower(btrim(coalesce(a.metadata->>'reference','')))=e.reference))
       ) q)),
     'finance',case when role_now='barber' then null else (select jsonb_build_object('rows',count(*),'revenue',sum(revenue),'baseline',sum(baseline),'contribution',sum((revenue-baseline)*margin/100)) from natal98_finance where day>=d1 and day<d2 and (u is null or unit=u)) end
   ));
 end if;
 if p_op='pool' then
  if role_now<>'leader' then raise exception 'Somente o dono configura o cofre'; end if;
  insert into natal98_pool values ((p->>'tier')::int,(p->>'target')::numeric,(p->>'reward')::numeric)
  on conflict(tier) do update set target=excluded.target,reward=excluded.reward;
  if exists(select 1 from natal98_pool a join natal98_pool b on a.tier<b.tier where a.target>=b.target or a.reward>b.reward) then raise exception 'As faixas do cofre devem crescer em ordem'; end if;
  return '{"ok":true}';
 end if;
 if u is null or not exists(select 1 from barberxp_units where id=u) then raise exception 'Escolha a unidade'; end if;
 if role_now not in ('leader','manager') then raise exception 'Ação disponível à recepção e à gestão'; end if;
 c:=nullif(p->>'case_id','')::uuid;
 if p_op='history' then
  return (select coalesce(jsonb_agg(to_jsonb(t)),'[]') from (select l.status,l.at,x.full_name as name from natal98_log l join natal98_cases b on b.id=l.case_id join profiles x on x.id=l.actor where b.id=c and b.unit=u order by l.at desc,l.id desc) t);
 elsif p_op='import' then
  if jsonb_typeof(p->'rows') is distinct from 'array' or jsonb_array_length(p->'rows') not between 1 and 2000 then raise exception 'Envie de 1 a 2000 clientes por arquivo'; end if;
  for j in select value from jsonb_array_elements(p->'rows') loop
    if not isfinite((j->>'last_visit')::date) or (j->>'last_visit')::date>today then raise exception 'O arquivo contém visita futura'; end if;
    insert into natal98_cases(unit,code,name,kind,last_visit) values(u,lower(btrim(j->>'code')),btrim(j->>'name'),j->>'kind',(j->>'last_visit')::date)
    on conflict(unit,code) do update set last_visit=greatest(natal98_cases.last_visit,excluded.last_visit),name=excluded.name,kind=excluded.kind
    where excluded.last_visit>=natal98_cases.last_visit;
  end loop;
 elsif p_op='contact' then
  st:=p->>'status'; if st is null or st not in ('contatado','sem resposta','agendado') then raise exception 'Status inválido'; end if;
  select * into case_row from natal98_cases where id=c and unit=u for update;
  if not found then raise exception 'Cliente não encontrado'; end if;
  if exists(select 1 from natal98_log where case_id=c and status='recuperado') then raise exception 'Cliente já recuperado'; end if;
  perform pg_advisory_xact_lock(hashtextextended(case_row.code,98));
  if st='contatado' and exists(select 1 from natal98_log l join natal98_cases b on b.id=l.case_id where b.code=case_row.code and l.status in ('contatado','sem resposta','agendado')
    and date_trunc('week',l.at at time zone 'America/Sao_Paulo')=date_trunc('week',today::timestamp)) then raise exception 'Já contatado nesta semana'; end if;
  insert into natal98_log(case_id,actor,status) values(c,me,st);
 elsif p_op='event' then
  k:=p->>'kind';ref:=lower(btrim(p->>'reference'));v:=coalesce((p->>'amount')::numeric,0);
  d1:=coalesce(nullif(p->>'day','')::date,today);
  if d1>today or not isfinite(d1) then raise exception 'Data inválida'; end if;
  if k='recuperacao' then
   select * into case_row from natal98_cases where id=c and unit=u for update;
   if not found then raise exception 'Selecione um cliente da unidade'; end if;
   if not exists(select 1 from natal98_log where case_id=c and status in ('contatado','sem resposta','agendado') and (at at time zone 'America/Sao_Paulo')::date<=d1) then raise exception 'Registre o contato antes de solicitar confirmação'; end if;
  elsif c is not null then raise exception 'Cliente somente em recuperação'; end if;
  if exists(select 1 from barber_actions a where a.action_key=k and a.status in ('pending','approved') and (a.barberxp_unit_id=u or a.barberxp_unit_id is null) and (('bx:'||a.id::text)=ref or lower(btrim(coalesce(a.metadata->>'reference','')))=ref)) then raise exception 'Já registrado no BarberXP. Use o lançamento existente'; end if;
  insert into natal98_events(unit,actor,day,kind,reference,amount,case_id) values(u,me,d1,k,ref,v,c);
 elsif p_op='review' then
  select * into evt from natal98_events where id=(p->>'id')::uuid and unit=u and state='pendente' for update;
  if not found then raise exception 'Resultado já analisado ou inexistente'; end if;
  if evt.actor=me then raise exception 'Outro gestor precisa aprovar seu lançamento'; end if;
  st:=p->>'state';if st is null or st not in ('aprovado','recusado') then raise exception 'Resultado inválido'; end if;
  if st='aprovado' and exists(select 1 from barber_actions a where a.action_key=evt.kind and a.status in ('pending','approved') and (a.barberxp_unit_id=u or a.barberxp_unit_id is null) and (('bx:'||a.id::text)=evt.reference or lower(btrim(coalesce(a.metadata->>'reference','')))=evt.reference)) then raise exception 'Resultado já lançado no BarberXP'; end if;
  if st='aprovado' and evt.case_id is not null then
   if p->>'confirmed' is distinct from 'true' then raise exception 'Confirme que o atendimento aconteceu'; end if;
   insert into natal98_log(case_id,actor,status) values(evt.case_id,me,'recuperado');
  end if;
  update natal98_events set state=st,reviewer=me where id=evt.id;
 elsif p_op='goal' then
  person:=(p->>'person')::uuid;
  if not exists(select 1 from profiles x join barberxp_member_units m on m.user_id=x.id where x.id=person and x.active and m.unit_id=u) then raise exception 'Profissional não vinculado à unidade'; end if;
  if p->>'kind'<>'produtos' and (p->>'target')::numeric<>trunc((p->>'target')::numeric) then raise exception 'Informe uma quantidade inteira'; end if;
  insert into natal98_goals values(person,u,p->>'kind',(p->>'tier')::int,(p->>'target')::numeric,(p->>'reward')::numeric)
   on conflict(actor,unit,kind,tier) do update set target=excluded.target,reward=excluded.reward;
  if exists(select 1 from natal98_goals a join natal98_goals b on a.actor=b.actor and a.unit=b.unit and a.kind=b.kind and a.tier<b.tier where a.actor=person and a.unit=u and (a.target>=b.target or a.reward>b.reward)) then raise exception 'Metas e premiações devem crescer por faixa'; end if;
 elsif p_op='finance' then
  if role_now<>'leader' then raise exception 'Somente o dono lança faturamento'; end if;
  d1:=(p->>'day')::date;if d1>today or not isfinite(d1) then raise exception 'Data inválida'; end if;
  insert into natal98_finance values(d1,u,(p->>'revenue')::numeric,(p->>'baseline')::numeric,(p->>'margin')::numeric)
   on conflict(day,unit) do update set revenue=excluded.revenue,baseline=excluded.baseline,margin=excluded.margin;
 else raise exception 'Operação inválida';
 end if;
 return '{"ok":true}';
end $$;
revoke all on function public.natal98(text,jsonb) from public,anon;
grant execute on function public.natal98(text,jsonb) to authenticated;
notify pgrst,'reload schema';
commit;
