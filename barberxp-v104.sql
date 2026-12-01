begin;
-- Preserva regras antigas e histÃ³rico; desativa somente categorias substituÃ­das.
update public.incident100_rules set active=false where lower(name) in ('atraso','sem vestimenta padrÃ£o','nÃ£o realizou o pop','falta');
insert into public.incident100_rules(id,name,severity,points,xp) values
('v104_uniforme','Uniforme inadequado','leve',5,20),
('v104_bancada','Bancada desorganizada','leve',5,20),
('v104_limpeza','Descumprimento da limpeza','leve',8,30),
('v104_celular','Uso inadequado do celular','leve',8,30),
('v104_atraso10','Atraso atÃ© 10 minutos','leve',10,40),
('v104_pop','Descumprimento do POP','leve',15,60),
('v104_atrasomais','Atraso superior a 10 minutos','moderada',20,80),
('v104_higiene','Falta de higienizaÃ§Ã£o dos equipamentos','grave',25,100),
('v104_falta','Falta injustificada','grave',40,150),
('v104_desrespeito','Desrespeito ou conduta grave','grave',50,200)
on conflict(id) do nothing;
create or replace function public.incident100_api(op text,p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare
 me uuid:=auth.uid(); r text; home bigint; who uuid; target_unit bigint; target_name text;
 s jsonb; item jsonb; rule incident100_rules%rowtype; legacy jsonb; stamp timestamptz;
 cutoff constant timestamptz:='2026-12-01 00:00:00 America/Sao_Paulo';
 iid text; note text; repeat_count int; effective_severity text; multiplier numeric; lp int; lx int; actual_p int; actual_x int; old_p int; old_x int;
begin
 select x.role,m.unit_id into r,home from profiles x left join barberxp_member_units m on m.user_id=x.id where x.id=me and x.active;
 if r is null or r not in ('leader','manager','barber') then raise exception 'Sem acesso';end if;
 if op='read' then
  return jsonb_build_object(
   'rules',case when r='barber' then '[]'::jsonb else (select coalesce(jsonb_agg(to_jsonb(t) order by t.name),'[]') from incident100_rules t) end,
   'units',(select coalesce(jsonb_agg(jsonb_build_object('id',u.id,'name',u.name)),'[]') from barberxp_units u where r='leader' or (r='manager' and u.id=home)),
   'people',case when r='barber' then '[]'::jsonb else (select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.full_name,'unit',m.unit_id) order by x.full_name),'[]') from profiles x left join barberxp_member_units m on m.user_id=x.id where x.active and (r='leader' or m.unit_id=home)) end,
   'history',(select coalesce(jsonb_agg(i || jsonb_build_object('userId',b.user_id,'person',coalesce(x.full_name,i->>'person'),'unit',case when i ? 'v100' then i->'unit' else to_jsonb(m.unit_id) end) order by i->>'createdAt' desc nulls last),'[]')
     from barber_states b join profiles x on x.id=b.user_id left join barberxp_member_units m on m.user_id=b.user_id
     cross join lateral jsonb_array_elements(coalesce(b.state->'incidents','[]')) i
     where b.user_id=me or (coalesce(p->>'self','false')<>'true' and (r='leader' or (r='manager' and home=case when i ? 'v100' then (i->>'unit')::bigint else m.unit_id end))))
  );
 end if;
 if r not in ('leader','manager') then raise exception 'Acesso reservado Ã  gestÃ£o';end if;
 if op='rule' then
  iid:=coalesce(nullif(p->>'id',''),gen_random_uuid()::text);
  insert into incident100_rules values(iid,btrim(p->>'name'),p->>'severity',(p->>'points')::int,(p->>'xp')::int,(p->>'extra_points')::int,(p->>'extra_xp')::int,coalesce((p->>'active')::boolean,true))
  on conflict(id) do update set name=excluded.name,severity=excluded.severity,points=excluded.points,xp=excluded.xp,extra_points=excluded.extra_points,extra_xp=excluded.extra_xp,active=excluded.active;
  return jsonb_build_object('id',iid);
 end if;
 who:=(p->>'person')::uuid;
 select x.full_name,m.unit_id into target_name,target_unit from profiles x left join barberxp_member_units m on m.user_id=x.id where x.id=who and (x.active or op='undo');
 if not found then raise exception 'Colaborador nÃ£o encontrado';end if;
 select state into s from barber_states where user_id=who for update;
 if not found then raise exception 'Estado do colaborador nÃ£o encontrado';end if;
 old_p:=greatest(0,coalesce((s->>'points')::int,0));old_x:=greatest(0,coalesce((s->>'xp')::int,0));
 if op='apply' then
  if r='manager' and (home is null or home is distinct from target_unit) then raise exception 'Colaborador fora da sua unidade';end if;
  if r<>'leader' and nullif(p->>'stamp','') is not null then raise exception 'Somente o dono pode alterar a data';end if;
  stamp:=coalesce(nullif(p->>'stamp','')::timestamptz,now());
  if stamp>now() then raise exception 'A data nÃ£o pode estar no futuro';end if;
  select * into rule from incident100_rules where id=p->>'rule' and (active or stamp<cutoff);
  if not found then raise exception 'Selecione um tipo de ocorrÃªncia ativo';end if;
  note:=btrim(coalesce(p->>'note',''));
  if length(note) not between 1 and 600 then raise exception 'Informe o motivo (atÃ© 600 caracteres)';end if;
  if stamp<cutoff then
   select jsonb_build_object('name',t.name,'xpLoss',t.xp,'pointLoss',t.points) into legacy from incident100_legacy t where t.id=rule.id;
   if legacy is null then raise exception 'Para uma data anterior a 01/12/2026, selecione um tipo que jÃ¡ existia nas regras antigas';end if;
   lp:=greatest(0,(legacy->>'pointLoss')::int);lx:=greatest(0,(legacy->>'xpLoss')::int);repeat_count:=0;
  else
   select count(*) into repeat_count from jsonb_array_elements(coalesce(s->'incidents','[]')) a
   where a->>'ruleId'=rule.id and a->>'undoneAt' is null
    and (a->>'createdAt')::timestamptz between greatest(cutoff,stamp-interval '7 days') and stamp;
   multiplier:=case when repeat_count>=2 then 2 when repeat_count=1 then 1.5 else 1 end;
   effective_severity:=case when rule.severity='grave' or repeat_count>=2 then 'grave' when rule.severity='moderada' or repeat_count=1 then 'moderada' else 'leve' end;
   lp:=ceil(rule.points*multiplier)::int;
   lx:=ceil(rule.xp*multiplier)::int;
  end if;
  actual_p:=least(old_p,lp);actual_x:=least(old_x,lx);
  iid:=gen_random_uuid()::text;
  item:=jsonb_build_object('v100',true,'id',iid,'ruleId',case when stamp>=cutoff then rule.id end,'type',case when stamp<cutoff then legacy->>'name' else rule.name end,
   'severity',case when stamp>=cutoff then effective_severity end,'unit',target_unit,'person',target_name,'note',note,'createdAt',stamp,'registeredAt',now(),'registeredBy',me,
   'repeatCount',repeat_count,'pointLoss',-actual_p,'loss',-actual_x,'scheduledPoints',lp,'scheduledXp',lx);
  s:=s||jsonb_build_object('points',old_p-actual_p,'xp',old_x-actual_x,'incidents',jsonb_build_array(item)||coalesce(s->'incidents','[]'),
   'history',jsonb_build_array(jsonb_build_array('incident',item->>'type',actual_x,to_char(stamp at time zone 'America/Sao_Paulo','DD/MM/YYYY HH24:MI')||' â€¢ Motivo: '||note,'minus',-actual_p,iid))||coalesce(s->'history','[]'));
  insert into app_notifications(user_id,type,title,message,metadata,created_by) values(who,'incident','OcorrÃªncia registrada',format('%s. Motivo: %s. Desconto aplicado: %s pontos e %s XP.',item->>'type',note,actual_p,actual_x),jsonb_build_object('view','profile','incident_id',iid),me);
 elsif op='undo' then
  iid:=p->>'id';
  select a into item from jsonb_array_elements(coalesce(s->'incidents','[]')) a where coalesce(a->>'id',a->>'createdAt')=iid;
  if item is null or item->>'undoneAt' is not null then raise exception 'OcorrÃªncia nÃ£o encontrada ou jÃ¡ desfeita';end if;
  if r='manager' and (home is null or home is distinct from (case when item ? 'v100' then (item->>'unit')::bigint else target_unit end)) then raise exception 'OcorrÃªncia fora da sua unidade';end if;
  actual_p:=abs(coalesce((item->>'pointLoss')::int,0));actual_x:=abs(coalesce((item->>'loss')::int,0));
  s:=s||jsonb_build_object('points',old_p+actual_p,'xp',old_x+actual_x,'incidents',
   (select jsonb_agg(case when coalesce(a->>'id',a->>'createdAt')=iid then a||jsonb_build_object('undoneAt',now(),'undoneBy',me) else a end order by ord) from jsonb_array_elements(s->'incidents') with ordinality t(a,ord)),
   'history',(select coalesce(jsonb_agg(a order by ord),'[]') from jsonb_array_elements(coalesce(s->'history','[]')) with ordinality t(a,ord) where (a->>6) is distinct from iid));
  insert into app_notifications(user_id,type,title,message,metadata,created_by) values(who,'undo','OcorrÃªncia desfeita',format('Foram devolvidos %s pontos e %s XP.',actual_p,actual_x),jsonb_build_object('view','profile','incident_id',iid),me);
 else raise exception 'OperaÃ§Ã£o invÃ¡lida';end if;
 update barber_states set state=s,updated_at=now() where user_id=who;
 return jsonb_build_object('ok',true,'incident',item);
end $$;
revoke all on function public.incident100_api(text,jsonb) from public,anon;
grant execute on function public.incident100_api(text,jsonb) to authenticated;
revoke execute on function public.apply_team_incident(uuid,text,integer,integer,text,timestamptz) from public,anon,authenticated;

notify pgrst,'reload schema';

update public.bx103_services set variable=true where id in ('relaxamento','pigmentacao','luzes');
update public.app_configs c set config_value=(select jsonb_agg(case when lower(v->>'name') like '%fini%' then jsonb_set(v,'{price}','150') when lower(v->>'name') like '%bolacha%' then jsonb_set(v,'{price}','250') when lower(v->>'name') like '%pringles%' then jsonb_set(v,'{price}','350') else v end order by ord) from jsonb_array_elements(c.config_value) with ordinality t(v,ord)) where config_key='rewards' and jsonb_typeof(config_value)='array' and jsonb_array_length(config_value)>0;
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
  if d1>=d2 or d2-d1>366 then raise exception 'Escolha um perÃ­odo vÃ¡lido de atÃ© 366 dias'; end if;
  return (
   with units as (select id from barberxp_units where u is null or id=u),
   crew as (select x.id,x.full_name as name,m.unit_id as unit,x.role from profiles x left join barberxp_member_units m on m.user_id=x.id
     where x.active and (role_now in ('leader','manager') or x.id=me) and (u is null or m.unit_id=u or (role_now='leader' and x.id=me))),
   approved as (
     select a.user_id as actor,a.barberxp_unit_id as unit,(a.created_at at time zone 'America/Sao_Paulo')::date as day,
       a.action_key as kind,case when a.action_key='extras' then coalesce(b.total,0) when jsonb_typeof(a.metadata->'sale_price')='number' and a.action_key='produtos' then (a.metadata->>'sale_price')::numeric else 0 end as amount
     from barber_actions a left join bx103_bills b on b.action_id=a.id where a.status='approved' and a.action_key in ('assinaturas','produtos','extras')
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
     left join lateral (select case when g.kind in ('produtos','extras') then sum(a.amount) else count(*)::numeric end as progress
       from approved a where a.actor=g.actor and a.unit=g.unit and a.kind=g.kind and a.day>=dec1 and a.day<jan1) s on true
     where (u is null or g.unit=u) and (role_now in ('leader','manager') or g.actor=me)
   ), earned as (
     select distinct on(actor,unit,kind) actor,unit,kind,tier,reward from goals where progress>=target and exists(select 1 from profiles x where x.id=goals.actor and x.role<>'leader') order by actor,unit,kind,tier desc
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
       where x.role<>'leader' and g.target<= (select case when g.kind in ('produtos','extras') then coalesce(sum(q.amount),0) else count(*)::numeric end from (
         select (case when g.kind='extras' then coalesce(b.total,0) when g.kind='produtos' and jsonb_typeof(a.metadata->'sale_price')='number' then (a.metadata->>'sale_price')::numeric else 0 end) amount
         from barber_actions a left join bx103_bills b on b.action_id=a.id where a.user_id=g.actor and a.barberxp_unit_id=g.unit and a.action_key=g.kind and a.status='approved' and a.created_at >= (dec1::timestamp at time zone 'America/Sao_Paulo') and a.created_at < (jan1::timestamp at time zone 'America/Sao_Paulo') and g.kind<>'recuperacao'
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
 if role_now not in ('leader','manager') then raise exception 'AÃ§Ã£o disponÃ­vel Ã  recepÃ§Ã£o e Ã  gestÃ£o'; end if;
 c:=nullif(p->>'case_id','')::uuid;
 if p_op='history' then
  return (select coalesce(jsonb_agg(to_jsonb(t)),'[]') from (select l.status,l.at,x.full_name as name from natal98_log l join natal98_cases b on b.id=l.case_id join profiles x on x.id=l.actor where b.id=c and b.unit=u order by l.at desc,l.id desc) t);
 elsif p_op='import' then
  if jsonb_typeof(p->'rows') is distinct from 'array' or jsonb_array_length(p->'rows') not between 1 and 2000 then raise exception 'Envie de 1 a 2000 clientes por arquivo'; end if;
  for j in select value from jsonb_array_elements(p->'rows') loop
    if not isfinite((j->>'last_visit')::date) or (j->>'last_visit')::date>today then raise exception 'O arquivo contÃ©m visita futura'; end if;
    insert into natal98_cases(unit,code,name,kind,last_visit) values(u,lower(btrim(j->>'code')),btrim(j->>'name'),j->>'kind',(j->>'last_visit')::date)
    on conflict(unit,code) do update set last_visit=greatest(natal98_cases.last_visit,excluded.last_visit),name=excluded.name,kind=excluded.kind
    where excluded.last_visit>=natal98_cases.last_visit;
  end loop;
 elsif p_op='contact' then
  st:=p->>'status'; if st is null or st not in ('contatado','sem resposta','agendado') then raise exception 'Status invÃ¡lido'; end if;
  select * into case_row from natal98_cases where id=c and unit=u for update;
  if not found then raise exception 'Cliente nÃ£o encontrado'; end if;
  if exists(select 1 from natal98_log where case_id=c and status='recuperado') then raise exception 'Cliente jÃ¡ recuperado'; end if;
  perform pg_advisory_xact_lock(hashtextextended(case_row.code,98));
  if st='contatado' and exists(select 1 from natal98_log l join natal98_cases b on b.id=l.case_id where b.code=case_row.code and l.status in ('contatado','sem resposta','agendado')
    and date_trunc('week',l.at at time zone 'America/Sao_Paulo')=date_trunc('week',today::timestamp)) then raise exception 'JÃ¡ contatado nesta semana'; end if;
  insert into natal98_log(case_id,actor,status) values(c,me,st);
 elsif p_op='event' then
  k:=p->>'kind';ref:=lower(btrim(p->>'reference'));v:=coalesce((p->>'amount')::numeric,0);
  d1:=coalesce(nullif(p->>'day','')::date,today);
  if d1>today or not isfinite(d1) then raise exception 'Data invÃ¡lida'; end if;
  if k='recuperacao' then
   select * into case_row from natal98_cases where id=c and unit=u for update;
   if not found then raise exception 'Selecione um cliente da unidade'; end if;
   if not exists(select 1 from natal98_log where case_id=c and status in ('contatado','sem resposta','agendado') and (at at time zone 'America/Sao_Paulo')::date<=d1) then raise exception 'Registre o contato antes de solicitar confirmaÃ§Ã£o'; end if;
  elsif c is not null then raise exception 'Cliente somente em recuperaÃ§Ã£o'; end if;
  if exists(select 1 from barber_actions a where a.action_key=k and a.status in ('pending','approved') and (a.barberxp_unit_id=u or a.barberxp_unit_id is null) and (('bx:'||a.id::text)=ref or lower(btrim(coalesce(a.metadata->>'reference','')))=ref)) then raise exception 'JÃ¡ registrado no BarberXP. Use o lanÃ§amento existente'; end if;
  insert into natal98_events(unit,actor,day,kind,reference,amount,case_id) values(u,me,d1,k,ref,v,c);
 elsif p_op='review' then
  select * into evt from natal98_events where id=(p->>'id')::uuid and unit=u and state='pendente' for update;
  if not found then raise exception 'Resultado jÃ¡ analisado ou inexistente'; end if;
  if evt.actor=me then raise exception 'Outro gestor precisa aprovar seu lanÃ§amento'; end if;
  st:=p->>'state';if st is null or st not in ('aprovado','recusado') then raise exception 'Resultado invÃ¡lido'; end if;
  if st='aprovado' and exists(select 1 from barber_actions a where a.action_key=evt.kind and a.status in ('pending','approved') and (a.barberxp_unit_id=u or a.barberxp_unit_id is null) and (('bx:'||a.id::text)=evt.reference or lower(btrim(coalesce(a.metadata->>'reference','')))=evt.reference)) then raise exception 'Resultado jÃ¡ lanÃ§ado no BarberXP'; end if;
  if st='aprovado' and evt.case_id is not null then
   if p->>'confirmed' is distinct from 'true' then raise exception 'Confirme que o atendimento aconteceu'; end if;
   insert into natal98_log(case_id,actor,status) values(evt.case_id,me,'recuperado');
  end if;
  update natal98_events set state=st,reviewer=me where id=evt.id;
 elsif p_op='goal' then
  person:=(p->>'person')::uuid;
  if not exists(select 1 from profiles x join barberxp_member_units m on m.user_id=x.id where x.id=person and x.active and m.unit_id=u) then raise exception 'Profissional nÃ£o vinculado Ã  unidade'; end if;
  if p->>'kind' not in ('produtos','extras') and (p->>'target')::numeric<>trunc((p->>'target')::numeric) then raise exception 'Informe uma quantidade inteira'; end if;
  insert into natal98_goals values(person,u,p->>'kind',(p->>'tier')::int,(p->>'target')::numeric,(p->>'reward')::numeric)
   on conflict(actor,unit,kind,tier) do update set target=excluded.target,reward=excluded.reward;
  if exists(select 1 from natal98_goals a join natal98_goals b on a.actor=b.actor and a.unit=b.unit and a.kind=b.kind and a.tier<b.tier where a.actor=person and a.unit=u and (a.target>=b.target or a.reward>b.reward)) then raise exception 'Metas e premiaÃ§Ãµes devem crescer por faixa'; end if;
 elsif p_op='finance' then
  if role_now<>'leader' then raise exception 'Somente o dono lanÃ§a faturamento'; end if;
  d1:=(p->>'day')::date;if d1>today or not isfinite(d1) then raise exception 'Data invÃ¡lida'; end if;
  insert into natal98_finance values(d1,u,(p->>'revenue')::numeric,(p->>'baseline')::numeric,(p->>'margin')::numeric)
   on conflict(day,unit) do update set revenue=excluded.revenue,baseline=excluded.baseline,margin=excluded.margin;
 else raise exception 'OperaÃ§Ã£o invÃ¡lida';
 end if;
 return '{"ok":true}';
end $$;
revoke all on function public.natal98(text,jsonb) from public,anon;
grant execute on function public.natal98(text,jsonb) to authenticated;
notify pgrst,'reload schema';


-- Apenas perfis com correspondÃªncia Ãºnica; conferir avisos antes de publicar.
with desired(person,unit_name,role_name,kind,tier,target,reward) as (values
('lucas','castelo','barber','extras',1,1300,50),
('lucas','castelo','barber','extras',2,1600,100),
('lucas','castelo','barber','extras',3,2000,200),
('lucas','castelo','barber','produtos',1,650,25),
('lucas','castelo','barber','produtos',2,850,50),
('lucas','castelo','barber','produtos',3,1100,100),
('lucas','castelo','barber','assinaturas',1,7,50),
('lucas','castelo','barber','assinaturas',2,9,100),
('lucas','castelo','barber','assinaturas',3,12,150),
('adryan','castelo','barber','extras',1,600,50),
('adryan','castelo','barber','extras',2,800,100),
('adryan','castelo','barber','extras',3,1000,200),
('adryan','castelo','barber','produtos',1,250,25),
('adryan','castelo','barber','produtos',2,400,50),
('adryan','castelo','barber','produtos',3,600,100),
('adryan','castelo','barber','assinaturas',1,6,50),
('adryan','castelo','barber','assinaturas',2,8,100),
('adryan','castelo','barber','assinaturas',3,10,150),
('vitor','castelo','barber','extras',1,400,50),
('vitor','castelo','barber','extras',2,550,100),
('vitor','castelo','barber','extras',3,750,200),
('vitor','castelo','barber','produtos',1,200,25),
('vitor','castelo','barber','produtos',2,300,50),
('vitor','castelo','barber','produtos',3,450,100),
('vitor','castelo','barber','assinaturas',1,4,50),
('vitor','castelo','barber','assinaturas',2,6,100),
('vitor','castelo','barber','assinaturas',3,8,150),
('ryan','belize','barber','extras',1,1250,50),
('ryan','belize','barber','extras',2,1500,100),
('ryan','belize','barber','extras',3,1900,200),
('ryan','belize','barber','produtos',1,500,25),
('ryan','belize','barber','produtos',2,700,50),
('ryan','belize','barber','produtos',3,1000,100),
('ryan','belize','barber','assinaturas',1,7,50),
('ryan','belize','barber','assinaturas',2,9,100),
('ryan','belize','barber','assinaturas',3,12,150),
('felipe','belize','barber','extras',1,650,50),
('felipe','belize','barber','extras',2,850,100),
('felipe','belize','barber','extras',3,1100,200),
('felipe','belize','barber','produtos',1,250,25),
('felipe','belize','barber','produtos',2,400,50),
('felipe','belize','barber','produtos',3,600,100),
('felipe','belize','barber','assinaturas',1,6,50),
('felipe','belize','barber','assinaturas',2,8,100),
('felipe','belize','barber','assinaturas',3,10,150),
('','castelo','manager','assinaturas',1,6,50),
('','castelo','manager','assinaturas',2,8,100),
('','castelo','manager','assinaturas',3,12,150),
('','castelo','manager','recuperacao',1,50,50),
('','castelo','manager','recuperacao',2,65,100),
('','castelo','manager','recuperacao',3,80,150),
('','castelo','manager','produtos',1,450,50),
('','castelo','manager','produtos',2,650,100),
('','castelo','manager','produtos',3,900,150),
('','belize','manager','assinaturas',1,6,50),
('','belize','manager','assinaturas',2,8,100),
('','belize','manager','assinaturas',3,12,150),
('','belize','manager','recuperacao',1,35,50),
('','belize','manager','recuperacao',2,45,100),
('','belize','manager','recuperacao',3,60,150),
('','belize','manager','produtos',1,300,50),
('','belize','manager','produtos',2,450,100),
('','belize','manager','produtos',3,650,150)), matched as (
 select d.*,x.id actor,u.id unit,count(*) over(partition by d.person,d.unit_name,d.kind,d.tier) matches
 from desired d join barberxp_units u on lower(u.name) like '%'||d.unit_name||'%'
 join barberxp_member_units m on m.unit_id=u.id join profiles x on x.id=m.user_id and x.active and x.role=d.role_name
 where d.person='' or lower(split_part(trim(x.full_name),' ',1))=d.person
) insert into natal98_goals(actor,unit,kind,tier,target,reward)
 select actor,unit,kind,tier,target,reward from matched where matches=1
 on conflict(actor,unit,kind,tier) do update set target=excluded.target,reward=excluded.reward;
commit;

