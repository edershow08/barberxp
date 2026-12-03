begin;
do $patch$
declare f text; a text; b text;
begin
 select pg_get_functiondef('public.bx103(text,jsonb)'::regprocedure) into f;
 a:=$s$and (actor.role='leader' or x.barberxp_unit_id=home)$s$;
 b:=$s$and (actor.role='leader' or (actor.role='manager' and p_op='pending') or x.barberxp_unit_id=home)$s$;
 if strpos(f,a)>0 then f:=replace(f,a,b); elsif strpos(f,b)=0 then raise exception 'Filtro de pendências incompatível'; end if;
 a:=$s$(home is null or home is distinct from a.barberxp_unit_id or a.user_id=me)$s$;
 b:=$s$(a.user_id=me)$s$;
 if strpos(f,a)>0 then f:=replace(f,a,b); elsif strpos(f,'actor.role=''manager'' and (a.user_id=me)')=0 then raise exception 'Regra de revisão incompatível'; end if;
 execute f;
end $patch$;
notify pgrst,'reload schema';
commit;
