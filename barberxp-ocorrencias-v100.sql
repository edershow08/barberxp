begin;
create table if not exists public.incident100_rules (
 id text primary key, name text not null check(length(btrim(name)) between 1 and 100),
 severity text not null default 'leve' check(severity in ('leve','moderada','grave')),
 points int not null check(points between 0 and 100000), xp int not null check(xp between 0 and 100000),
 extra_points int not null default 0 check(extra_points between 0 and 100000),
 extra_xp int not null default 0 check(extra_xp between 0 and 100000),
 active boolean not null default true
);
alter table public.incident100_rules enable row level security;
revoke all on public.incident100_rules from public,anon,authenticated;
insert into public.incident100_rules(id,name,points,xp)
select a->>'id',left(btrim(a->>'name'),100),least(100000,greatest(0,(a->>'pointLoss')::int)),least(100000,greatest(0,(a->>'xpLoss')::int))
from public.app_configs c cross join lateral jsonb_array_elements(case when jsonb_typeof(c.config_value)='array' then c.config_value else '[]'::jsonb end) a
where c.config_key='incident_rules' and nullif(a->>'id','') is not null and nullif(btrim(a->>'name'),'') is not null
on conflict do nothing;

insert into public.incident100_rules(id,name,severity,points,xp)
select v.* from (values ('atraso','Atraso','leve',1,10),('falta','Falta','grave',3,30),('horario','Horário não cumprido','moderada',2,15),('atendimento','Atendimento ruim','moderada',2,20),('reclamacao','Reclamação','moderada',3,25)) v
where not exists(select 1 from public.app_configs c where c.config_key='incident_rules' and jsonb_typeof(c.config_value)='array' and c.config_value<>'[]'::jsonb)
on conflict do nothing;
create table if not exists public.incident100_legacy(id text primary key,name text not null,points int not null,xp int not null);
alter table public.incident100_legacy enable row level security;
revoke all on public.incident100_legacy from public,anon,authenticated;
insert into public.incident100_legacy select id,name,points,xp from public.incident100_rules
 where not exists(select 1 from public.incident100_legacy) on conflict do nothing;

create or replace function public.incident100_api(op text,p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare
 me uuid:=auth.uid(); r text; home bigint; who uuid; target_unit bigint; target_name text;
 s jsonb; item jsonb; rule incident100_rules%rowtype; legacy jsonb; stamp timestamptz;
 cutoff constant timestamptz:='2026-12-01 00:00:00 America/Sao_Paulo';
 iid text; note text; repeat_count int; lp int; lx int; actual_p int; actual_x int; old_p int; old_x int;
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
 if r not in ('leader','manager') then raise exception 'Acesso reservado à gestão';end if;
 if op='rule' then
  iid:=coalesce(nullif(p->>'id',''),gen_random_uuid()::text);
  insert into incident100_rules values(iid,btrim(p->>'name'),p->>'severity',(p->>'points')::int,(p->>'xp')::int,(p->>'extra_points')::int,(p->>'extra_xp')::int,coalesce((p->>'active')::boolean,true))
  on conflict(id) do update set name=excluded.name,severity=excluded.severity,points=excluded.points,xp=excluded.xp,extra_points=excluded.extra_points,extra_xp=excluded.extra_xp,active=excluded.active;
  return jsonb_build_object('id',iid);
 end if;
 who:=(p->>'person')::uuid;
 select x.full_name,m.unit_id into target_name,target_unit from profiles x left join barberxp_member_units m on m.user_id=x.id where x.id=who and (x.active or op='undo');
 if not found then raise exception 'Colaborador não encontrado';end if;
 select state into s from barber_states where user_id=who for update;
 if not found then raise exception 'Estado do colaborador não encontrado';end if;
 old_p:=greatest(0,coalesce((s->>'points')::int,0));old_x:=greatest(0,coalesce((s->>'xp')::int,0));
 if op='apply' then
  if r='manager' and (home is null or home is distinct from target_unit) then raise exception 'Colaborador fora da sua unidade';end if;
  if r<>'leader' and nullif(p->>'stamp','') is not null then raise exception 'Somente o dono pode alterar a data';end if;
  stamp:=coalesce(nullif(p->>'stamp','')::timestamptz,now());
  if stamp>now() then raise exception 'A data não pode estar no futuro';end if;
  select * into rule from incident100_rules where id=p->>'rule' and active;
  if not found then raise exception 'Selecione um tipo de ocorrência ativo';end if;
  note:=btrim(coalesce(p->>'note',''));
  if length(note) not between 1 and 600 then raise exception 'Informe o motivo (até 600 caracteres)';end if;
  if stamp<cutoff then
   select jsonb_build_object('name',t.name,'xpLoss',t.xp,'pointLoss',t.points) into legacy from incident100_legacy t where t.id=rule.id;
   if legacy is null then raise exception 'Para uma data anterior a 01/12/2026, selecione um tipo que já existia nas regras antigas';end if;
   lp:=greatest(0,(legacy->>'pointLoss')::int);lx:=greatest(0,(legacy->>'xpLoss')::int);repeat_count:=0;
  else
   select count(*) into repeat_count from jsonb_array_elements(coalesce(s->'incidents','[]')) a
   where a->>'ruleId'=rule.id and a->>'undoneAt' is null
    and (a->>'createdAt')::timestamptz between greatest(cutoff,stamp-interval '90 days') and stamp;
   lp:=least(2147483647,rule.points::bigint+rule.extra_points::bigint*repeat_count)::int;
   lx:=least(2147483647,rule.xp::bigint+rule.extra_xp::bigint*repeat_count)::int;
  end if;
  actual_p:=least(old_p,lp);actual_x:=least(old_x,lx);
  iid:=gen_random_uuid()::text;
  item:=jsonb_build_object('v100',true,'id',iid,'ruleId',case when stamp>=cutoff then rule.id end,'type',case when stamp<cutoff then legacy->>'name' else rule.name end,
   'severity',case when stamp>=cutoff then rule.severity end,'unit',target_unit,'person',target_name,'note',note,'createdAt',stamp,'registeredAt',now(),'registeredBy',me,
   'repeatCount',repeat_count,'pointLoss',-actual_p,'loss',-actual_x,'scheduledPoints',lp,'scheduledXp',lx);
  s:=s||jsonb_build_object('points',old_p-actual_p,'xp',old_x-actual_x,'incidents',jsonb_build_array(item)||coalesce(s->'incidents','[]'),
   'history',jsonb_build_array(jsonb_build_array('incident',item->>'type',actual_x,to_char(stamp at time zone 'America/Sao_Paulo','DD/MM/YYYY HH24:MI')||' • Motivo: '||note,'minus',-actual_p,iid))||coalesce(s->'history','[]'));
  insert into app_notifications(user_id,type,title,message,metadata,created_by) values(who,'incident','Ocorrência registrada',format('%s. Motivo: %s. Desconto aplicado: %s pontos e %s XP.',item->>'type',note,actual_p,actual_x),jsonb_build_object('view','profile','incident_id',iid),me);
 elsif op='undo' then
  iid:=p->>'id';
  select a into item from jsonb_array_elements(coalesce(s->'incidents','[]')) a where coalesce(a->>'id',a->>'createdAt')=iid;
  if item is null or item->>'undoneAt' is not null then raise exception 'Ocorrência não encontrada ou já desfeita';end if;
  if r='manager' and (home is null or home is distinct from (case when item ? 'v100' then (item->>'unit')::bigint else target_unit end)) then raise exception 'Ocorrência fora da sua unidade';end if;
  actual_p:=abs(coalesce((item->>'pointLoss')::int,0));actual_x:=abs(coalesce((item->>'loss')::int,0));
  s:=s||jsonb_build_object('points',old_p+actual_p,'xp',old_x+actual_x,'incidents',
   (select jsonb_agg(case when coalesce(a->>'id',a->>'createdAt')=iid then a||jsonb_build_object('undoneAt',now(),'undoneBy',me) else a end order by ord) from jsonb_array_elements(s->'incidents') with ordinality t(a,ord)),
   'history',(select coalesce(jsonb_agg(a order by ord),'[]') from jsonb_array_elements(coalesce(s->'history','[]')) with ordinality t(a,ord) where (a->>6) is distinct from iid));
  insert into app_notifications(user_id,type,title,message,metadata,created_by) values(who,'undo','Ocorrência desfeita',format('Foram devolvidos %s pontos e %s XP.',actual_p,actual_x),jsonb_build_object('view','profile','incident_id',iid),me);
 else raise exception 'Operação inválida';end if;
 update barber_states set state=s,updated_at=now() where user_id=who;
 return jsonb_build_object('ok',true,'incident',item);
end $$;
revoke all on function public.incident100_api(text,jsonb) from public,anon;
grant execute on function public.incident100_api(text,jsonb) to authenticated;
revoke execute on function public.apply_team_incident(uuid,text,integer,integer,text,timestamptz) from public,anon,authenticated;
create or replace function public.incident100_guard() returns trigger
language plpgsql set search_path=public,pg_temp as $$
begin
 if current_user in ('authenticated','anon') then
  if tg_op='INSERT' then
   if jsonb_array_length(coalesce(new.state->'incidents','[]'::jsonb))>0 then raise exception 'Use a área de ocorrências da versão atual';end if;
  elsif coalesce(old.state->'incidents','[]'::jsonb) is distinct from coalesce(new.state->'incidents','[]'::jsonb) then
   raise exception 'Atualize a página: a lista de ocorrências mudou';
  end if;
 end if;
 return new;
end $$;
drop trigger if exists incident100_guard on public.barber_states;
create trigger incident100_guard before insert or update of state on public.barber_states
for each row execute function public.incident100_guard();
notify pgrst,'reload schema';
commit;
