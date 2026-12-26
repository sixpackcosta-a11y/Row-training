-- V1034 · Las personas invitadas desde OTRO grupo ven las respuestas de todos en ese evento.
-- Antes solo podían leer su propia fila de session_rsvp, y la app les mostraba "Asistiré 1".
-- Solo AÑADE un permiso de lectura: no cambia respuestas, ni eventos, ni los permisos que ya existen.
-- Se respeta "Quién ve las respuestas: solo organizadores" y a quien se ha excluido del evento.
-- Se puede ejecutar más de una vez sin problema.

begin;

create or replace function public.v1034_invited_can_read_rsvp(
  p_session bigint, p_competition bigint, p_club_event bigint, p_team text)
returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and (
    exists (
      select 1 from public.training_sessions e
      where e.id = p_session
        and auth.uid()::text = any(e.invitee_ids::text[])
        and not (auth.uid()::text = any(coalesce(e.excluded_ids::text[], '{}')))
        and coalesce(e.responses_visibility::text, '') <> 'organizers')
    or exists (
      -- en una competición, cada invitada ve las respuestas del equipo con el que va
      select 1 from public.competitions e
      where e.id = p_competition
        and auth.uid()::text = any(e.invitee_ids::text[])
        and not (auth.uid()::text = any(coalesce(e.excluded_ids::text[], '{}')))
        and coalesce(e.responses_visibility::text, '') <> 'organizers'
        and coalesce(to_jsonb(e.invitee_teams) ->> auth.uid()::text, p_team) = p_team)
    or exists (
      select 1 from public.club_events e
      where e.id = p_club_event
        and auth.uid()::text = any(e.invitee_ids::text[])
        and not (auth.uid()::text = any(coalesce(e.excluded_ids::text[], '{}')))
        and coalesce(e.responses_visibility::text, '') <> 'organizers')
  );
$$;

revoke all on function public.v1034_invited_can_read_rsvp(bigint, bigint, bigint, text) from public, anon;
grant execute on function public.v1034_invited_can_read_rsvp(bigint, bigint, bigint, text) to authenticated;

drop policy if exists session_rsvp_invited_read_v1034 on public.session_rsvp;
create policy session_rsvp_invited_read_v1034 on public.session_rsvp
  for select to authenticated
  using (public.v1034_invited_can_read_rsvp(training_session_id, competition_id, club_event_id, team_code));

commit;

-- Comprobación: debe salir session_rsvp_invited_read_v1034 junto a los permisos de antes.
select policyname, cmd from pg_policies
where schemaname = 'public' and tablename = 'session_rsvp' order by policyname;
