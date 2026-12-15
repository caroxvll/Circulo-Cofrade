-- Cofradeo · eventos sin aviso push (importación masiva desde ChatGPT)
-- Idempotente. Ejecutar en el SQL Editor (PRE/PROD) después de scale_hardening_v2.sql.
--
-- notify_on_publish = false → al crear o publicar el evento no se manda el aviso
-- «Nuevo aviso del calendario» a los usuarios ni el aviso «Evento pendiente» a
-- los admins. Por defecto es true: lo creado a mano sigue avisando como siempre.
--
-- Se filtra con WHEN en los triggers, sin tocar las funciones de notificación.
-- OJO: si vuelves a ejecutar scale_hardening_v2.sql, calendar_notify.sql o
-- roles_v2.sql, recrean estos triggers sin el WHEN: vuelve a ejecutar este archivo.

alter table public.calendar_events
  add column if not exists notify_on_publish boolean not null default true;

comment on column public.calendar_events.notify_on_publish is
  'false = no avisar por push al crear/publicar (importación masiva). Por defecto true.';

-- Aviso a todos los usuarios al publicar.
drop trigger if exists on_calendar_published_notify_users on public.calendar_events;
create trigger on_calendar_published_notify_users
  after insert or update of status on public.calendar_events
  for each row
  when (new.notify_on_publish)
  execute function public.notify_users_on_calendar_published();

-- Aviso a los admins cuando un evento queda pendiente de revisión.
drop trigger if exists on_calendar_pending_notify on public.calendar_events;
create trigger on_calendar_pending_notify
  after insert on public.calendar_events
  for each row
  when (new.notify_on_publish)
  execute function public.notify_admins_calendar_pending();

notify pgrst, 'reload schema';
