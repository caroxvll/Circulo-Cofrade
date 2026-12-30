-- Hilos de los actos según su tipo (sustituye a event_live_more_types.sql):
--
--   · DIRECTO (avisos «¿por dónde va?»): ensayo, traslado, vía crucis,
--     vía crucis del Consejo, procesión, gloria. Abierto en su horario de
--     cada día del acto (franjas o hora de inicio + ventana por defecto).
--   · OPINIONES: concierto, pregón, triduo, quinario, besamanos, besapiés. Abierto desde que empieza hasta 2 días después del último día.
--   · INFORMATIVO (sin hilo): culto, igualá, muda, retranqueo, desarmá, evento.
--
-- La Junta puede forzar abierto/cerrado (salvo en los informativos, que no
-- tienen hilo). Igual que la app (calendar_event_utils.dart · EventType.engagement).
-- Requiere calendar_event_type_besapies.sql. SQL Editor · PRE y PROD.
-- Se puede ejecutar más de una vez.

create or replace function public.can_post_event_live_update(p_event_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  with ev as (
    select
      e.*,
      timezone('Europe/Madrid', e.starts_at) as local_start,
      timezone('Europe/Madrid', now()) as local_now,
      case
        when e.event_type in ('ensayo', 'traslado', 'via_crucis', 'via_crucis_consejo',
                              'procesion', 'gloria') then 'live'
        when e.event_type in ('concierto', 'pregon', 'triduo', 'quinario',
                              'besamanos', 'besapies') then 'opinions'
        else 'info'
      end as mode,
      case e.event_type
        when 'procesion' then interval '6 hours'
        when 'gloria' then interval '4 hours'
        when 'ensayo' then interval '4 hours'
        else interval '2 hours'
      end as fallback
    from public.calendar_events e
    where e.id = p_event_id
      and e.status = 'published'
  ),
  d as (
    select
      ev.*,
      ev.local_start::date as first_day,
      case
        when ev.span_until is not null and ev.span_until > ev.local_start::date
          then ev.span_until
        else ev.local_start::date
      end as last_day,
      ev.local_now::date as today,
      exists (
        select 1
        from jsonb_array_elements(
          case when jsonb_typeof(ev.time_slots) = 'array' then ev.time_slots else '[]'::jsonb end
        ) as slot
        where jsonb_typeof(slot) = 'object'
          and (slot->>'start') ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
      ) as has_slots
    from ev
  )
  select coalesce((
    select case
      when d.mode = 'info' then false
      when d.live_force_state = 'open' then true
      when d.live_force_state = 'closed' then false

      -- Opiniones: desde que empieza hasta el fin del 2.º día tras el último.
      when d.mode = 'opinions' then
        d.local_start <= d.local_now
        and d.local_now < (d.last_day + 3)::timestamp

      -- Directo: hoy tiene que ser uno de los días del acto…
      when d.today < d.first_day or d.today > d.last_day then false
      -- …con franjas: dentro de alguna franja de hoy.
      when d.has_slots then exists (
        select 1
        from jsonb_array_elements(d.time_slots) as slot
        where jsonb_typeof(slot) = 'object'
          and (slot->>'start') ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
          and d.today + (slot->>'start')::time <= d.local_now
          and d.local_now < case
            when (slot->>'end') ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
              and (slot->>'end') > (slot->>'start')
            then d.today + (slot->>'end')::time
            else d.today + (slot->>'start')::time + d.fallback
          end
      )
      -- …sin franjas: de la hora de inicio de hoy a la de fin (actos de un
      -- día) o a la ventana por defecto.
      else
        d.today + d.local_start::time <= d.local_now
        and d.local_now < case
          when d.last_day = d.first_day and d.ends_at is not null
            then timezone('Europe/Madrid', d.ends_at)
          else d.today + d.local_start::time + d.fallback
        end
    end
    from d
  ), false);
$$;

grant execute on function public.can_post_event_live_update(uuid) to authenticated;

notify pgrst, 'reload schema';
