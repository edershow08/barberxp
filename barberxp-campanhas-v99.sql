begin;
create table if not exists public.commercial99 (
 id uuid primary key default gen_random_uuid(), name text not null unique check(length(btrim(name)) between 1 and 120),
 starts date, ends date, check(starts<=ends)
);
create table if not exists public.commercial99_units (
 campaign uuid references public.commercial99, unit bigint references public.barberxp_units,
 expense numeric(12,2) not null default 0 check(expense>=0), active boolean not null default true, primary key(campaign,unit)
);
alter table public.commercial99 add column if not exists shared_expense numeric(12,2) not null default 0 check(shared_expense>=0);
alter table public.commercial99 add column if not exists flyers integer not null default 0 check(flyers>=0);
create table if not exists public.commercial99_week (
 campaign uuid references public.commercial99, unit bigint references public.barberxp_units,
 week date check(extract(isodow from week)=1), quantity int not null check(quantity>=0),
 primary key(campaign,unit,week), foreign key(campaign,unit) references public.commercial99_units
);
create table if not exists public.commercial99_results (
 action_id bigint primary key references public.barber_actions,
 revenue numeric(12,2) check(revenue>=0), subscription boolean
);
insert into public.commercial99(name,shared_expense,flyers)
 values ('Primeiro corte R$ 24,99',100,1000) on conflict(name) do nothing;
insert into public.commercial99_units(campaign,unit,expense)
 select c.id,u.id,65 from public.commercial99 c cross join (values ('castelo','unidade 1'),('belize','unidade 2')) t(name,fallback)
 cross join lateral (select b.id from public.barberxp_units b where lower(btrim(b.name)) in (t.name,t.fallback) order by (lower(btrim(b.name))=t.name) desc,b.id limit 1) u
 where c.name='Primeiro corte R$ 24,99'
 on conflict do nothing;
alter table public.commercial99 enable row level security;
alter table public.commercial99_units enable row level security;
alter table public.commercial99_week enable row level security;
alter table public.commercial99_results enable row level security;
revoke all on public.commercial99,public.commercial99_units,public.commercial99_week,public.commercial99_results from public,anon,authenticated;
create unique index if not exists commercial99_unique_customer on public.barber_actions ((metadata->>'capture99_code'))
 where metadata ? 'capture99_code' and status in ('pending','approved');
create or replace function public.commercial99_capture_guard() returns trigger
language plpgsql set search_path=public,pg_temp as $$
begin
 if tg_op='INSERT' and current_user in ('authenticated','anon') and new.metadata ? 'capture99_code' then raise exception 'Use o formulário de captação';end if;
 if tg_op='UPDATE' then
  if old.metadata ? 'capture99_code' or new.metadata ? 'capture99_code' then
   if (old.metadata->'capture99_code',old.metadata->'capture99_origin',old.metadata->'capture99_campaign',old.metadata->'capture99_channel',old.metadata->'capture99_unit')
    is distinct from (new.metadata->'capture99_code',new.metadata->'capture99_origin',new.metadata->'capture99_campaign',new.metadata->'capture99_channel',new.metadata->'capture99_unit') then raise exception 'A identificação da captação não pode ser alterada';end if;
  end if;
 end if;
 if new.metadata ? 'capture99_code' then
  if new.metadata->>'capture99_channel'='marketing' then new.points:=0;new.xp:=0;
  else new.points:=7;new.xp:=20;end if;
 end if;
 return new;
end $$;
drop trigger if exists commercial99_capture_guard on public.barber_actions;
create trigger commercial99_capture_guard before insert or update on public.barber_actions for each row execute function public.commercial99_capture_guard();
create or replace function public.commercial99_api(op text,p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare saved_id uuid; me uuid:=auth.uid(); r text; home bigint; u bigint; cid uuid; aid bigint; k text; code text; channel text; o text; j jsonb; campaign_row public.commercial99%rowtype;
begin
 select x.role,m.unit_id into r,home from profiles x left join barberxp_member_units m on m.user_id=x.id where x.id=me and x.active;
 if r is null or r not in ('leader','manager','barber') then raise exception 'Conta sem acesso';end if;
 u:=nullif(p->>'unit','')::bigint;cid:=nullif(p->>'campaign','')::uuid;
 if op='read' and r='leader' and p->>'self'='true' then r:='barber';end if;
 if r<>'leader' then
  if u is not null and u is distinct from home then raise exception 'Unidade sem acesso';end if;
  u:=home;
 end if;
 if op='read' then
  return (with matches as (
   select a.id,a.user_id,coalesce(nullif(a.metadata->>'capture99_unit','')::bigint,a.barberxp_unit_id) as unit,
   a.action_label,a.status,a.created_at,a.metadata->>'capture99_origin' as origin,a.metadata->>'capture99_code' as code,
   a.metadata->>'capture99_campaign' as campaign,a.metadata->>'capture99_channel' as channel,
   case when r<>'barber' then f.revenue end as revenue,case when r<>'barber' then f.subscription end as subscription,x.full_name
   from barber_actions a left join commercial99_results f on f.action_id=a.id left join profiles x on x.id=a.user_id
   where (a.metadata ? 'capture99_code' or a.action_key ~* '^capta' or a.action_label ilike '%capta%' or a.action_label ilike '%novo cliente%')
    and (r='leader' or (r='manager' and home is not null and coalesce(nullif(a.metadata->>'capture99_unit','')::bigint,a.barberxp_unit_id)=home) or a.user_id=me)
  )
  select jsonb_build_object(
   'units',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from barberxp_units t where r='leader' or t.id=home),
   'campaigns',(select coalesce(jsonb_agg(case when r in ('leader','manager') then to_jsonb(t) else to_jsonb(t)-'shared_expense'-'flyers' end order by t.name),'[]') from commercial99 t where r='leader' or exists(select 1 from commercial99_units a where a.campaign=t.id and a.unit=home and (r='manager' or a.active))),
   'allocations',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from commercial99_units t where r='leader' or (r='manager' and t.unit=home)),
   'weeks',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from commercial99_week t where r='leader' or (r='manager' and t.unit=home)),
   'captures',(select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc),'[]') from matches t),
   'people',(select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.full_name)),'[]') from profiles x left join barberxp_member_units m on m.user_id=x.id where r='leader' or m.unit_id=home or x.id=me)
  ));
 elsif op='capture' then
  code:=lower(btrim(p->>'code'));o:=p->>'origin';channel:=p->>'channel';k:=p->>'key';
  if u is null or not exists(select 1 from barberxp_units b where b.id=u) or code is null or length(code) not between 1 and 80 or o is null or o not in ('indicacao','fachada','panfleto','instagram','google','outro') or channel is null or channel not in ('marketing','colaborador') then raise exception 'Confira a unidade, código e origem';end if;
  if channel='marketing' and r='barber' then raise exception 'Registro de marketing reservado à recepção e à gestão';end if;
  if cid is not null and not exists(select 1 from commercial99 t join commercial99_units cu on cu.campaign=t.id where t.id=cid and cu.unit=u and cu.active and (t.starts is null or t.starts<=(now() at time zone 'America/Sao_Paulo')::date) and (t.ends is null or t.ends>=(now() at time zone 'America/Sao_Paulo')::date)) then raise exception 'Campanha indisponível para esta unidade ou data';end if;
  if k is null or length(k) not between 1 and 80 then raise exception 'Ação inválida';end if;
  if k !~* '^(capta|novo.?cliente)' and not exists(select 1 from barber_actions a where a.action_key=k and (a.action_label ilike '%capta%' or a.action_label ilike '%novo cliente%')) then k:='captacao';end if;
  if channel='marketing' then k:='captacao_marketing';end if;
  insert into barber_actions(user_id,action_key,action_label,status,points,xp,metadata)
   values(me,k,case when channel='marketing' then 'Captação pelo marketing' else 'Captação de cliente' end,'pending',0,0,
     jsonb_build_object('capture99_code',code,'capture99_origin',o,'capture99_channel',channel,'capture99_unit',u,'capture99_campaign',cid))
   returning id into aid;
  return jsonb_build_object('id',aid);
 end if;
 if r not in ('leader','manager') then raise exception 'Ação reservada à gestão';end if;
 if op='result' then
  select id into aid from barber_actions a where a.id=(p->>'id')::bigint and a.status='approved' and a.metadata ? 'capture99_code' and (r='leader' or (a.metadata->>'capture99_unit')::bigint=home);
  if aid is null then raise exception 'Captação aprovada não localizada';end if;
  insert into commercial99_results values(aid,nullif(p->>'revenue','')::numeric,nullif(p->>'subscription','')::boolean)
   on conflict(action_id) do update set revenue=coalesce(excluded.revenue,commercial99_results.revenue),subscription=coalesce(excluded.subscription,commercial99_results.subscription);
 elsif op='csv' then
  if u is null or jsonb_typeof(p->'rows') is distinct from 'array' or jsonb_array_length(p->'rows')>1000 then raise exception 'Selecione uma unidade e importe até 1.000 linhas';end if;
  saved_id:=cid;
  declare matched int:=0; ignored int:=0;
  begin
   for j in select value from jsonb_array_elements(p->'rows') loop
    select a.id into aid from barber_actions a where a.status='approved' and a.metadata->>'capture99_code'=lower(btrim(j->>'code')) and (a.metadata->>'capture99_unit')::bigint=u
     and (a.created_at at time zone 'America/Sao_Paulo')::date <= (j->>'day')::date
     and (saved_id is null or a.metadata->>'capture99_campaign'=saved_id::text);
    if aid is null then ignored:=ignored+1;continue;end if;
    insert into commercial99_results values(aid,nullif(j->>'revenue','')::numeric,nullif(j->>'subscription','')::boolean)
     on conflict(action_id) do update set revenue=coalesce(excluded.revenue,commercial99_results.revenue),subscription=coalesce(excluded.subscription,commercial99_results.subscription);
    matched:=matched+1;
   end loop;
   return jsonb_build_object('matched',matched,'ignored',ignored);
  end;
 elsif op='campaign' then
  if r<>'leader' then raise exception 'Somente o dono configura campanhas';end if;
  if cid is null then
   insert into commercial99(name,starts,ends,shared_expense,flyers) values (btrim(p->>'name'),nullif(p->>'starts','')::date,nullif(p->>'ends','')::date,(p->>'shared_expense')::numeric,(p->>'flyers')::int) returning * into campaign_row;
  else
   update commercial99 set name=btrim(p->>'name'),starts=nullif(p->>'starts','')::date,ends=nullif(p->>'ends','')::date,shared_expense=(p->>'shared_expense')::numeric,flyers=(p->>'flyers')::int where id=cid returning * into campaign_row;
   if not found then raise exception 'Campanha não encontrada';end if;
  end if;
  saved_id:=campaign_row.id;
  if (select coalesce(sum(quantity),0) from commercial99_week w where w.campaign=saved_id)>campaign_row.flyers then raise exception 'Panfletos adquiridos não podem ser menores que os já distribuídos';end if;
  if jsonb_array_length(coalesce(p->'units','[]'))=0 then raise exception 'Selecione pelo menos uma unidade';end if;
  update commercial99_units a set active=false where a.campaign=saved_id;
  for j in select value from jsonb_array_elements(p->'units') loop
   insert into commercial99_units(campaign,unit,expense,active) values(campaign_row.id,(j->>'unit')::bigint,(j->>'expense')::numeric,true) on conflict(campaign,unit) do update set expense=excluded.expense,active=true;
  end loop;
 elsif op='week' then
  if not exists(select 1 from commercial99_units where campaign=cid and unit=u and active) then raise exception 'Selecione uma unidade vinculada à campanha';end if;
  select * into campaign_row from commercial99 where id=cid for update;
  insert into commercial99_week values(cid,u,(p->>'week')::date,(p->>'quantity')::int) on conflict(campaign,unit,week) do update set quantity=excluded.quantity;
  if (select coalesce(sum(quantity),0) from commercial99_week where campaign=cid)>campaign_row.flyers then raise exception 'Distribuição ultrapassa o estoque de panfletos';end if;
 else raise exception 'Operação inválida';end if;
 return '{"ok":true}';
end $$;
revoke all on function public.commercial99_api(text,jsonb) from public,anon;
grant execute on function public.commercial99_api(text,jsonb) to authenticated;
notify pgrst,'reload schema';
commit;
