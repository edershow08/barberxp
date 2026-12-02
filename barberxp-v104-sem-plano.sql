begin;
do $patch$
declare f text; old text; new text;
begin
 select pg_get_functiondef('public.bx103(text,jsonb)'::regprocedure) into f;
 old:=$a$if customer='subscriber' then
   select * into pl$a$; new:=$b$if customer='subscriber' and nullif(p->>'plan','') is not null then
   select * into pl$b$;
 if strpos(f,old)=0 then raise exception 'Versão bx103 incompatível; nenhuma alteração aplicada'; end if;
 f:=replace(f,old,new);
 old:=$a$covered:=customer='subscriber' and idv=any(pl.coverage);$a$; new:=$b$covered:=customer='subscriber' and coalesce(idv=any(pl.coverage),false);$b$;
 if strpos(f,old)=0 then raise exception 'Versão bx103 incompatível; nenhuma alteração aplicada'; end if;
 f:=replace(f,old,new);
 old:=$a$then pl.discount else 0 end$a$; new:=$b$then coalesce(pl.discount,10) else 0 end$b$;
 if strpos(f,old)=0 then raise exception 'Versão bx103 incompatível; nenhuma alteração aplicada'; end if;
 f:=replace(f,old,new);
 old:=$a$'plan',pl.label,'reception_sale',actor.role='manager')$a$; new:=$b$'plan',pl.label,'reception_sale',actor.role='manager','coverage_pending',customer='subscriber' and pl.id is null and actor.role<>'manager')$b$;
 if strpos(f,old)=0 then raise exception 'Versão bx103 incompatível; nenhuma alteração aplicada'; end if;
 f:=replace(f,old,new);
 old:=$a$   if (a.metadata->>'variable')::boolean then$a$; new:=$b$   if coalesce((a.metadata->>'coverage_pending')::boolean,false) then
    if coalesce(p->'coverage'->>a.id::text,'') not in ('included','charged') then raise exception 'Confirme a cobertura de %',a.action_label;end if;
    if p->'coverage'->>a.id::text='included' then
     update bx103_bills set covered=true,gross=0,total=0 where action_id=a.id;
     a.metadata:=a.metadata||jsonb_build_object('covered',true,'variable',false);
    end if;
    a.metadata:=a.metadata||jsonb_build_object('coverage_pending',false);
    update barber_actions set metadata=a.metadata where id=a.id;
   end if;
   if (a.metadata->>'variable')::boolean then$b$;
 if strpos(f,old)=0 then raise exception 'Versão bx103 incompatível; nenhuma alteração aplicada'; end if;
 f:=replace(f,old,new);
 execute f;
end $patch$;
notify pgrst,'reload schema';
commit;
