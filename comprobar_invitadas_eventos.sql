-- COMPROBACIÓN · ¿Las personas invitadas a un evento ven lo mismo que el entrenador?
-- Entra "como si fuera" cada invitada en cada evento (últimos 30 días y futuros) y compara lo que
-- la base de datos le deja leer con lo que hay de verdad. SOLO LEE: no cambia ningún dato.
-- Ejecutar en Supabase > SQL Editor siempre que se toquen permisos o la ficha del evento.
-- Resultado: una línea "TODO BIEN", o una línea por cada cosa que alguien no ve.
-- No cuentan: eventos con respuestas "solo organizadores" (en Respuestas) ni personas excluidas.

create or replace function pg_temp.comprobar_invitadas()
returns table(resultado text, evento text, fecha date, persona text, no_ve text, ve bigint, hay bigint)
language plpgsql as $$
declare
  casos jsonb; c record; ve_n bigint; yo text := current_user; fallos int := 0; total int := 0;
begin
  with ev as (
    select 'training_session_id' as col, 'training_sessions' as tabla, id, session_date::date as f,
           coalesce(nullif(event_name,''), 'Entrenamiento '||session_type) as nombre, team_code as equipo,
           invitee_ids::text[] as inv, coalesce(excluded_ids::text[],'{}') as exc,
           responses_visibility::text as vis, null::jsonb as eq
      from public.training_sessions where is_event and target_user_ids is null
    union all
    select 'competition_id','competitions',id,competition_date::date,name,null,
           invitee_ids::text[],coalesce(excluded_ids::text[],'{}'),responses_visibility::text,to_jsonb(invitee_teams)
      from public.competitions
    union all
    select 'club_event_id','club_events',id,event_date::date,title,null,
           invitee_ids::text[],coalesce(excluded_ids::text[],'{}'),responses_visibility::text,null
      from public.club_events
  ), gente as (
    select ev.*, u.uid, coalesce(ev.eq->>u.uid, ev.equipo) as su_equipo
    from ev cross join lateral unnest(ev.inv) as u(uid)
    where ev.f >= current_date - 30 and not (u.uid = any(ev.exc))
  ), pruebas as (
    select g.*, 'El evento' as que, format('select count(*) from public.%I where id=%L', g.tabla, g.id) as q from gente g
    union all
    select g.*, 'Respuestas', format('select count(*) from public.session_rsvp where %I=%L', g.col, g.id)
           || case when g.su_equipo is null then '' else format(' and team_code=%L', g.su_equipo) end
      from gente g where coalesce(g.vis,'') <> 'organizers'
    union all
    select g.*, 'Chat', format('select count(*) from public.event_chat_messages where %I=%L', g.col, g.id) from gente g
    union all
    select g.*, 'Organizadores', format('select count(*) from public.event_organizers where %I=%L', g.col, g.id) from gente g
    union all
    select g.*, 'Tripulación', format('select count(*) from public.mar_crew where training_session_id=%L', g.id)
      from gente g where g.tabla = 'training_sessions'
  )
  select jsonb_agg(jsonb_build_object('nombre',p.nombre,'f',p.f,'uid',p.uid,'que',p.que,'q',p.q,
           'persona',coalesce(pr.full_name,p.uid)))
    into casos from pruebas p left join public.profiles pr on pr.user_id::text = p.uid;

  for c in select * from jsonb_to_recordset(coalesce(casos,'[]'))
             as x(nombre text, f date, uid text, que text, q text, persona text) order by f, nombre, persona
  loop
    total := total + 1;
    execute c.q into hay;
    perform set_config('request.jwt.claims', json_build_object('sub',c.uid,'role','authenticated')::text, true),
            set_config('request.jwt.claim.sub', c.uid, true),
            set_config('role', 'authenticated', true);
    begin
      execute c.q into ve_n;
    exception when insufficient_privilege then ve_n := 0;
    end;
    perform set_config('role', yo, true);
    if ve_n < hay then
      fallos := fallos + 1;
      resultado := 'FALLO'; evento := c.nombre; fecha := c.f; persona := c.persona; no_ve := c.que; ve := ve_n;
      return next;
    end if;
  end loop;
  perform set_config('request.jwt.claims','',true), set_config('request.jwt.claim.sub','',true);
  if fallos = 0 then
    resultado := case when total = 0 then 'No hay eventos con invitadas que comprobar'
                      else 'TODO BIEN · '||total||' comprobaciones' end;
    evento := null; fecha := null; persona := null; no_ve := null; ve := null; hay := null;
    return next;
  end if;
end $$;

select * from pg_temp.comprobar_invitadas();
