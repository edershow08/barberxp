begin;
create table if not exists public.bx103_services(
 id text primary key, label text not null, category text not null check(category in ('cortes','barbas','extras')),
 price numeric(10,2), eder_price numeric(10,2), variable boolean not null default false, eligible boolean not null default true,
 check(price>=0 and price::text<>'NaN'),check(eder_price>=0 and eder_price::text<>'NaN')
);
insert into public.bx103_services(id,label,category,price,eder_price,variable) values
 ('degrade','Corte degradê','cortes',35,40,false),('social','Corte social','cortes',25,35,false),('maquina','Corte máquina','cortes',20,25,false),
 ('maquina_sem_contorno','Máquina sem contorno','cortes',10,10,false),('contorno','Contorno','cortes',10,10,false),
 ('barba','Barba','barbas',25,30,false),('barba_simples','Barba simples','barbas',10,10,false),
 ('sobrancelha','Sobrancelha','extras',12,12,false),('sobrancelha_cera','Sobrancelha com cera','extras',null,null,true),
 ('bigode','Bigode','extras',7.50,7.50,false),('cavanhaque','Cavanhaque','extras',7.50,7.50,false),
 ('nasal','Depilação nasal','extras',15,15,false),('orelha','Depilação orelha','extras',15,15,false),
 ('pele','Limpeza de pele','extras',20,20,false),('pigmentacao','Pigmentação','extras',null,null,true),('luzes','Luzes','extras',null,null,true),
 ('relaxamento','Relaxamento','extras',null,null,false),('hidratacao','Hidratação','extras',null,null,true),('platinado','Platinado','extras',null,null,true),
 ('selagem','Selagem','extras',null,null,true),('cone_hindu','Cone Hindu','extras',null,null,true)
on conflict(id) do nothing;
create table if not exists public.bx103_prices(service text references public.bx103_services, professional uuid references public.profiles, price numeric(10,2) not null check(price>=0 and price::text<>'NaN'), primary key(service,professional));
create table if not exists public.bx103_plans(id uuid primary key default gen_random_uuid(), label text unique not null, coverage text[] not null default '{}', discount numeric(5,2) not null default 10 check(discount between 0 and 100));
create table if not exists public.bx103_promos(service text primary key references public.bx103_services, starts date not null, ends date not null, discount numeric(5,2) not null check(discount between 0 and 100),check(ends>=starts));
create table if not exists public.bx103_bills(action_id bigint primary key references public.barber_actions, group_id uuid not null, service text references public.bx103_services, covered boolean not null, gross numeric(10,2), total numeric(10,2), check(gross>=0),check(total>=0));
create index if not exists bx103_bills_group on public.bx103_bills(group_id,action_id);
do $$ declare t text; begin foreach t in array array['bx103_services','bx103_prices','bx103_plans','bx103_promos','bx103_bills'] loop execute format('alter table public.%I enable row level security',t);execute format('revoke all on public.%I from public,anon,authenticated',t);end loop;end $$;

create or replace function public.bx103_guard() returns trigger language plpgsql set search_path=public,pg_temp as $$
begin
 if current_user in ('authenticated','anon','authenticator') then
  if tg_op<>'INSERT' then
   if old.metadata ? 'bx103_group' then raise exception 'Use a aprovação do atendimento no BarberXP V103';end if;
  end if;
  if tg_op<>'DELETE' then
   if new.metadata ? 'bx103_group' then raise exception 'Use o registro de atendimento do BarberXP V103';end if;
  end if;
 end if;
 if tg_op='DELETE' then return old;end if;
 return new;
end $$;
drop trigger if exists bx103_guard on public.barber_actions;
create trigger bx103_guard before insert or update or delete on public.barber_actions for each row execute function public.bx103_guard();

create or replace function public.bx103(p_op text,p jsonb default '{}'::jsonb) returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare me uuid:=auth.uid(); actor profiles%rowtype; target profiles%rowtype; home bigint; gid uuid; pid uuid; pl bx103_plans%rowtype;
 sv bx103_services%rowtype; a barber_actions%rowtype; bill bx103_bills%rowtype;
 ids text[]; idv text; customer text; base numeric; total_value numeric; promo numeric; covered boolean; aid bigint;
 rules jsonb; overrides jsonb; rule jsonb; missions jsonb; mission jsonb; s jsonb; daily jsonb; day text; today text;
 decision text; before_n integer; step_n integer; score integer; xp integer; bonus_p integer; bonus_x integer; stamp timestamptz:=now();
begin
 select * into actor from profiles x where x.id=me and x.active;
 if not found or actor.role not in ('barber','manager','leader') then raise exception 'Sem acesso';end if;
 select u.unit_id into home from barberxp_member_units u where u.user_id=me;
 if p_op='catalog' then
  return jsonb_build_object('services',(select jsonb_agg(jsonb_build_object('id',v.id,'label',v.label,'category',v.category) order by array_position(array['degrade','social','maquina','maquina_sem_contorno','contorno','barba','barba_simples','sobrancelha','sobrancelha_cera','bigode','cavanhaque','nasal','orelha','pele','pigmentacao','luzes','relaxamento','hidratacao','platinado','selagem','cone_hindu'],v.id)) from bx103_services v),
   'plans',(select coalesce(jsonb_agg(jsonb_build_object('id',v.id,'label',v.label) order by v.label),'[]') from bx103_plans v),'unit',home);
 end if;
 if p_op='register' then
  if home is null then raise exception 'Vincule sua conta a uma unidade antes de registrar';end if;
  if actor.role='manager' then raise exception 'Atendimentos são registrados pelo profissional';end if;
  gid:=(p->>'group')::uuid;
  if gid is null then raise exception 'Identificador de atendimento ausente';end if;
  perform pg_advisory_xact_lock(hashtextextended(gid::text,0));
  if exists(select 1 from bx103_bills b join barber_actions x on x.id=b.action_id where b.group_id=gid and x.user_id=me) then return jsonb_build_object('group',gid);end if;
  if exists(select 1 from bx103_bills b where b.group_id=gid) then raise exception 'Identificador indisponível';end if;
  customer:=p->>'customer';
  if customer is null or customer not in ('regular','subscriber') then raise exception 'Selecione avulso ou assinante';end if;
  if customer='subscriber' then
   select * into pl from bx103_plans v where v.id=nullif(p->>'plan','')::uuid;
   if not found then raise exception 'Selecione um plano cadastrado pela gestão';end if;
  end if;
  select array_agg(distinct value) into ids from jsonb_array_elements_text(p->'items');
  if coalesce(cardinality(ids),0) not between 1 and 21 then raise exception 'Selecione os serviços';end if;
  select config_value into rules from app_configs where config_key='service_rules';
  select config_value into overrides from app_configs where config_key='sales_points';
  foreach idv in array ids loop
   select * into sv from bx103_services v where v.id=idv;
   if not found then raise exception 'Serviço desconhecido';end if;
   select value into rule from jsonb_array_elements(case when jsonb_typeof(rules)='array' then rules else '[]' end) where value->>'key'=sv.category limit 1;
   score:=greatest(0,coalesce((overrides->'barber'->>sv.category)::int,(rule->>'points')::int,case sv.category when 'extras' then 2 else 1 end));
   xp:=greatest(0,coalesce((rule->>'xp')::int,case sv.category when 'cortes' then 10 when 'barbas' then 10 else 15 end));
   covered:=customer='subscriber' and idv=any(pl.coverage);
   select x.price into base from bx103_prices x where x.service=idv and x.professional=me;
   base:=coalesce(base,case when lower(actor.email)='edershow08@gmail.com' then sv.eder_price end,sv.price);
   if not covered and not sv.variable and base is null then raise exception 'A gestão precisa configurar o preço de %',sv.label;end if;
   select v.discount into promo from bx103_promos v where v.service=idv and (stamp at time zone 'America/Sao_Paulo')::date between v.starts and v.ends;
   total_value:=round((1-coalesce(promo,0)/100)*(1-case when customer='subscriber' and sv.eligible then pl.discount else 0 end/100),6);
   insert into barber_actions(user_id,action_key,action_label,xp,points,status,created_at,metadata)
   values(me,sv.category,sv.label,xp,score,'pending',stamp,jsonb_build_object('bx103_group',gid,'service',idv,'customer',customer,'covered',covered,'variable',sv.variable and not covered,'plan',pl.label))
   returning id into aid;
   insert into bx103_bills(action_id,group_id,service,covered,gross,total) values(aid,gid,idv,covered,case when covered then 0 when not sv.variable then base end,case when covered then 0 when not sv.variable then round(base*total_value,2) end);
   if sv.variable and not covered then
    update barber_actions x set metadata=x.metadata||jsonb_build_object('bx103_factor',total_value) where x.id=aid;
   end if;
  end loop;
  return jsonb_build_object('group',gid);
 end if;
 if actor.role not in ('leader','manager') then raise exception 'Disponível para gestão';end if;
 if p_op='rules' then
  return jsonb_build_object('services',(select jsonb_agg(to_jsonb(v) order by v.label) from bx103_services v),'plans',(select coalesce(jsonb_agg(to_jsonb(v) order by v.label),'[]') from bx103_plans v),
   'prices',(select coalesce(jsonb_agg(to_jsonb(v)),'[]') from bx103_prices v),'promos',(select coalesce(jsonb_agg(to_jsonb(v)),'[]') from bx103_promos v),
   'people',(select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.full_name) order by x.full_name),'[]') from profiles x where x.active and x.role in ('leader','barber')));
 end if;
 if p_op='report' and ((p->>'from')::date is null or (p->>'to')::date is null or (p->>'to')::date-(p->>'from')::date not between 0 and 93) then raise exception 'Selecione um período de até 94 dias';end if;
 if p_op='service' then
  update bx103_services set price=nullif(p->>'price','')::numeric,eder_price=nullif(p->>'eder','')::numeric,eligible=(p->>'eligible')::boolean where id=p->>'service';return '{}'::jsonb;
 elsif p_op='price' then
  insert into bx103_prices(service,professional,price) values(p->>'service',(p->>'professional')::uuid,(p->>'price')::numeric) on conflict(service,professional) do update set price=excluded.price;return '{}'::jsonb;
 elsif p_op='plan' then
  select coalesce(array_agg(v.id),'{}') into ids from bx103_services v where v.id in (select value from jsonb_array_elements_text(coalesce(p->'coverage','[]')));
  if nullif(btrim(p->>'label'),'') is null then raise exception 'Informe o nome do plano';end if;
  insert into bx103_plans(id,label,coverage,discount) values(coalesce(nullif(p->>'id','')::uuid,gen_random_uuid()),btrim(p->>'label'),ids,(p->>'discount')::numeric)
  on conflict(id) do update set label=excluded.label,coverage=excluded.coverage,discount=excluded.discount;return '{}'::jsonb;
 elsif p_op='promo' then
  insert into bx103_promos(service,starts,ends,discount) values(p->>'service',(p->>'starts')::date,(p->>'ends')::date,(p->>'discount')::numeric)
  on conflict(service) do update set starts=excluded.starts,ends=excluded.ends,discount=excluded.discount;return '{}'::jsonb;
 elsif p_op in ('pending','report') then
  return (select coalesce(jsonb_agg(to_jsonb(z) order by z.created_at desc,z.id),'[]') from (
   select x.id,b.group_id,x.action_label,x.xp,x.points,x.created_at,x.barberxp_unit_id,x.user_id,x.metadata,b.covered,b.gross,b.total,y.full_name,u.name as unit
   from bx103_bills b join barber_actions x on x.id=b.action_id left join profiles y on y.id=x.user_id left join barberxp_units u on u.id=x.barberxp_unit_id
   where x.status=case when p_op='pending' then 'pending' else 'approved' end
   and (actor.role='leader' or x.barberxp_unit_id=home)
   and (p_op='pending' or ((x.created_at at time zone 'America/Sao_Paulo')::date between (p->>'from')::date and (p->>'to')::date))
  ) z);
 elsif p_op not in ('review','undo') then raise exception 'Operação inválida';end if;
 if p_op='undo' and actor.role<>'leader' then raise exception 'Estorno reservado ao dono';end if;
 gid:=(p->>'group')::uuid;
 perform pg_advisory_xact_lock(hashtextextended(gid::text,0));
 select x.* into a from barber_actions x join bx103_bills b on b.action_id=x.id where b.group_id=gid order by x.id limit 1;
 if not found or (actor.role='manager' and (home is null or home is distinct from a.barberxp_unit_id or a.user_id=me)) then raise exception 'Atendimento indisponível para revisão';end if;
 select state into s from barber_states where user_id=a.user_id for update;
 if not found then raise exception 'Saldo do colaborador não encontrado';end if;
 decision:=case when p_op='undo' then 'rejected' else p->>'decision' end;
 if decision is null or decision not in ('approved','rejected') then raise exception 'Decisão inválida';end if;
 select config_value into missions from app_configs where config_key='missions';
 if missions is null then missions:='[{"key":"cortes","goal":8,"bonusXp":25,"bonusPoints":5,"name":"Produção afiada"},{"key":"barbas","goal":4,"bonusXp":25,"bonusPoints":5,"name":"Barba em dia"},{"key":"extras","goal":2,"bonusXp":25,"bonusPoints":5,"name":"Experiência completa"}]'::jsonb;end if;
 today:=to_char(stamp at time zone 'America/Sao_Paulo','YYYY-MM-DD');
 step_n:=0;
 for a in select x.* from barber_actions x join bx103_bills b on b.action_id=x.id where b.group_id=gid and x.status=case when p_op='undo' then 'approved' else 'pending' end order by x.id for update of x loop
  step_n:=step_n+1;
  select * into bill from bx103_bills where action_id=a.id;
  day:=to_char(a.created_at at time zone 'America/Sao_Paulo','YYYY-MM-DD');
  daily:=coalesce(s->'dailyBreakdown'->day,'{}');before_n:=coalesce((daily->>a.action_key)::int,0);
  bonus_p:=0;bonus_x:=0;
  if decision='approved' then
   if (a.metadata->>'variable')::boolean then
    base:=nullif(p->'prices'->>a.id::text,'')::numeric;
    if base is null or base<0 or base>1000000 or base::text='NaN' then raise exception 'Informe um valor válido para %',a.action_label;end if;
    update bx103_bills set gross=base,total=round(base*(a.metadata->>'bx103_factor')::numeric,2) where action_id=a.id;
   end if;
   daily:=daily||jsonb_build_object(a.action_key,before_n+1);
   s:=s||jsonb_build_object('history',jsonb_build_array(jsonb_build_array(a.action_key,a.action_label,a.xp,'Aprovado por '||coalesce(actor.full_name,'Gestão'),'plus',a.points,'action:'||a.id))||coalesce(s->'history','[]'));
   for mission in select value from jsonb_array_elements(case when jsonb_typeof(missions)='array' then missions else '[]' end) where value->>'key'=a.action_key and (value->>'goal')::int=before_n+1 loop
    bonus_p:=bonus_p+coalesce((mission->>'bonusPoints')::int,0);bonus_x:=bonus_x+coalesce((mission->>'bonusXp')::int,0);
    s:=s||jsonb_build_object('history',jsonb_build_array(jsonb_build_array('mission','Missão concluída: '||(mission->>'name'),coalesce((mission->>'bonusXp')::int,0),'Bônus do dia '||day,'plus',coalesce((mission->>'bonusPoints')::int,0),'bonus:'||a.id))||coalesce(s->'history','[]'));
   end loop;
   s:=s||jsonb_build_object('approvalBonuses',coalesce(s->'approvalBonuses','{}')||jsonb_build_object(a.id::text,jsonb_build_object('xp',bonus_x,'points',bonus_p,'dayKey',day)));
  elsif p_op='undo' then
   bonus_p:=coalesce((s->'approvalBonuses'->(a.id::text)->>'points')::int,0);bonus_x:=coalesce((s->'approvalBonuses'->(a.id::text)->>'xp')::int,0);
   daily:=daily||jsonb_build_object(a.action_key,greatest(0,before_n-1));
   s:=s||jsonb_build_object('history',(select coalesce(jsonb_agg(h order by n),'[]') from jsonb_array_elements(coalesce(s->'history','[]')) with ordinality t(h,n) where coalesce(h->>6,'') not in ('action:'||a.id,'bonus:'||a.id)),
    'approvalBonuses',coalesce(s->'approvalBonuses','{}')-a.id::text);
  end if;
  if decision='approved' or p_op='undo' then
   score:=case when p_op='undo' then -1 else 1 end;
   s:=s||jsonb_build_object('xp',greatest(0,coalesce((s->>'xp')::int,0)+score*(a.xp+bonus_x)),
    'points',greatest(0,coalesce((s->>'points')::int,0)+score*(a.points+bonus_p)),
    'counts',coalesce(s->'counts','{}')||jsonb_build_object(a.action_key,greatest(0,coalesce((s->'counts'->>a.action_key)::int,0)+score)),
    'dailyBreakdown',coalesce(s->'dailyBreakdown','{}')||jsonb_build_object(day,daily),
    'dailyStats',coalesce(s->'dailyStats','{}')||jsonb_build_object(day,(select coalesce(sum(value::int),0) from jsonb_each_text(daily))),
    'dayKey',today,'dailyCounts',case when day=today then daily else coalesce(s->'dailyBreakdown'->today,'{}') end);
  end if;
  update barber_actions x set status=decision,reviewed_by=me,reviewed_at=stamp,reviewed_by_name=actor.full_name where x.id=a.id;
  target.id:=a.user_id;
 end loop;
 if step_n=0 then raise exception 'Atendimento já processado';end if;
 if decision='approved' or p_op='undo' then update barber_states set state=s,updated_at=stamp where user_id=target.id;end if;
 insert into app_notifications(user_id,type,title,message,metadata,created_by) values(target.id,case when decision='approved' then 'approval' else 'rejection' end,
  case when decision='approved' then 'Atendimento aprovado' when p_op='undo' then 'Atendimento desfeito' else 'Atendimento recusado' end,
  case when decision='approved' then 'Os pontos e XP foram liberados.' when p_op='undo' then 'O atendimento foi estornado.' else 'O atendimento não foi aprovado.' end,jsonb_build_object('view','profile'),me);
 return jsonb_build_object('items',step_n);
end $$;
revoke all on function public.bx103(text,jsonb) from public,anon;
grant execute on function public.bx103(text,jsonb) to authenticated;
notify pgrst,'reload schema';
commit;
