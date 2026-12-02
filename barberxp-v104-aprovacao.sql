begin;
do $patch$
declare f text; old text; new text;
begin
 select pg_get_functiondef('public.bx103(text,jsonb)'::regprocedure) into f;
 old:=$a$customer='subscriber' and sv.eligible then coalesce(pl.discount,10)$a$;
 new:=$b$customer='subscriber' and sv.category='extras' and sv.eligible then coalesce(pl.discount,10)$b$;
 if strpos(f,old)=0 then raise exception 'Versão bx103 incompatível: desconto'; end if;
 f:=replace(f,old,new);
 old:=$a$   if coalesce((a.metadata->>'coverage_pending')::boolean,false) then
    if coalesce(p->'coverage'->>a.id::text,'') not in ('included','charged') then raise exception 'Confirme a cobertura de %',a.action_label;end if;
    if p->'coverage'->>a.id::text='included' then
     update bx103_bills set covered=true,gross=0,total=0 where action_id=a.id;
     a.metadata:=a.metadata||jsonb_build_object('covered',true,'variable',false);
    end if;
    a.metadata:=a.metadata||jsonb_build_object('coverage_pending',false);
    update barber_actions set metadata=a.metadata where id=a.id;
   end if;$a$;
 new:=$b$   if coalesce((a.metadata->>'coverage_pending')::boolean,false) then
    select * into sv from bx103_services where id=bill.service;
    if coalesce(p->'coverage'->>a.id::text,'') not in ('included','charged','half') then raise exception 'Confirme a cobertura de %',a.action_label;end if;
    if p->'coverage'->>a.id::text='half' and sv.category not in ('cortes','barbas') then raise exception '50%% somente para corte ou barba';end if;
    if p->'coverage'->>a.id::text='included' then
     update bx103_bills set covered=true,gross=0,total=0 where action_id=a.id;
     a.metadata:=a.metadata||jsonb_build_object('covered',true,'variable',false);
    elsif sv.category in ('cortes','barbas') then
     base:=bill.gross;
     if base is null then raise exception 'Preço base indisponível para %',a.action_label;end if;
     total_value:=case when p->'coverage'->>a.id::text='half' then 0.5 else 1 end;
     update bx103_bills set covered=false,total=round(base*total_value,2) where action_id=a.id;
     a.metadata:=a.metadata||jsonb_build_object('covered',false);
    end if;
    a.metadata:=a.metadata||jsonb_build_object('coverage_pending',false,'coverage_decision',p->'coverage'->>a.id::text);
    update barber_actions set metadata=a.metadata where id=a.id;
   end if;$b$;
 if strpos(f,old)=0 then raise exception 'Versão bx103 incompatível: aprovação'; end if;
 execute replace(f,old,new);
end $patch$;
update public.bx103_services set eder_price=40 where id='degrade';
update public.bx103_prices bp set price=40 from public.profiles p where p.id=bp.professional and lower(p.email)='edershow08@gmail.com' and bp.service='degrade';
notify pgrst,'reload schema';
commit;
