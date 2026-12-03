begin;
-- Requer as migrações anteriores de aprovação, campanha e cofre.
do $patch$
declare f text; old text; new text; n text;
begin
 select pg_get_functiondef('public.bx103(text,jsonb)'::regprocedure) into f;
 if strpos(f,'Confirme incluso ou 50%% para %')=0 or strpos(f,'campaign_confirmed_by')=0 then
  raise exception 'Execute primeiro as migrações V104 duas opções e primeiro corte';
 end if;
 old:=$a$customer='subscriber' and sv.eligible then coalesce(pl.discount,10)$a$;
 new:=$a$customer='subscriber' and sv.category='extras' and sv.eligible then coalesce(pl.discount,10)$a$;
 if strpos(f,old)>0 then f:=replace(f,old,new); elsif strpos(f,new)=0 then raise exception 'Regra de desconto incompatível'; end if;
 execute f;
 select pg_get_functiondef('public.natal98(text,jsonb)'::regprocedure) into n;
 if strpos(n,'bx104_club_receipts')=0 or strpos(n,'bx103_bills')=0 then raise exception 'Migração do cofre ainda não instalada'; end if;
 old:=$a$sum(case when b.action_id is not null then$a$;
 new:=$a$sum(case when coalesce(a.metadata->>'reception_sale','false')='true' then 0 when b.action_id is not null then$a$;
 if strpos(n,new)=0 then
  if strpos(n,old)=0 then raise exception 'Regra do cofre incompatível'; end if;
  execute replace(n,old,new);
 end if;
end $patch$;
update public.bx103_services set eder_price=40 where id='degrade';
update public.bx103_prices bp set price=40 from public.profiles p where p.id=bp.professional and lower(p.email)='edershow08@gmail.com' and bp.service='degrade';
-- Somente registros pendentes; preserva preços históricos e aprovações concluídas.
update public.bx103_bills b set gross=40,total=40,covered=false
from public.barber_actions a join public.profiles p on p.id=a.user_id
where b.action_id=a.id and a.status='pending' and b.service='degrade' and lower(p.email)='edershow08@gmail.com';
update public.bx103_bills b set gross=coalesce(nullif(b.gross,0),bp.price,case when lower(p.email)='edershow08@gmail.com' then s.eder_price end,s.price),covered=false
from public.barber_actions a join public.profiles p on p.id=a.user_id join public.bx103_services s on s.id=a.metadata->>'service' left join public.bx103_prices bp on bp.professional=a.user_id and bp.service=s.id
where b.action_id=a.id and a.status='pending' and a.metadata->>'customer'='subscriber' and s.category in ('cortes','barbas');
notify pgrst,'reload schema';
commit;
-- Diagnóstico sem alterar dados: pendências antigas sem vínculo financeiro.
select a.id,a.action_key,a.action_label,a.created_at from public.barber_actions a left join public.bx103_bills b on b.action_id=a.id where a.status='pending' and a.action_key in ('cortes','barbas','extras') and b.action_id is null order by a.created_at;
