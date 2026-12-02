begin;
do $patch$
declare f text; anchor text := $a$   if (a.metadata->>'variable')::boolean then$a$;
 addition text := $b$   if coalesce(p->'first_cut'->>a.id::text,'false')='true' then
    if a.metadata->>'customer' is distinct from 'regular' or coalesce((a.metadata->>'reception_sale')::boolean,false) or bill.service not in ('degrade','social','maquina') or bill.total is null or bill.total<24.99 then
     raise exception 'Campanha indisponível para este serviço';
    end if;
    update bx103_bills set covered=false,total=24.99 where action_id=a.id;
    a.metadata:=a.metadata||jsonb_build_object('campaign','primeiro_corte_2499','campaign_price',24.99,'campaign_confirmed_by',me);
    update barber_actions set metadata=a.metadata where id=a.id;
   end if;
$b$;
begin
 select pg_get_functiondef('public.bx103(text,jsonb)'::regprocedure) into f;
 if strpos(f,'Confirme incluso ou 50%% para %')=0 then raise exception 'Execute primeiro o SQL V104 duas opções'; end if;
 if strpos(f,'campaign_confirmed_by')=0 then
  if strpos(f,anchor)=0 then raise exception 'Versão incompatível; nenhuma alteração aplicada'; end if;
  execute replace(f,anchor,addition||anchor);
 end if;
end $patch$;
update public.bx103_services set eder_price=40 where id='degrade';
update public.bx103_prices bp set price=40 from public.profiles p where p.id=bp.professional and lower(p.email)='edershow08@gmail.com' and bp.service='degrade';
update public.bx103_bills b set gross=40,total=40,covered=false
from public.barber_actions a join public.profiles p on p.id=a.user_id
where b.action_id=a.id and a.status='pending' and b.service='degrade' and lower(p.email)='edershow08@gmail.com';
notify pgrst,'reload schema';
commit;
