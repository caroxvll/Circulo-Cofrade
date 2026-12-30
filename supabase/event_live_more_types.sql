-- ⚠️ SUSTITUIDO por event_live_engagement.sql (directo / opiniones / informativo).
-- Si ejecutas este, ejecuta después aquel.
--
-- Directo para procesiones, glorias, triduos, quinarios, besamanos y besapiés
-- (además de ensayos, traslados, mudas…), también en los actos de VARIOS DÍAS.
--
-- Antes, un triduo de tres tardes o un besamanos de dos días solo tenía
-- directo el primer día a la hora de inicio. Ahora cada día del acto
-- (de starts_at a span_until) abre su ventana a la misma hora, o en sus
-- franjas (time_slots), igual que calcula la app (calendar_event_utils.dart).
--
-- Ventana por defecto si no hay hora de fin ni franjas (la misma que la app):
--   procesión 6 h · gloria 4 h · ensayo / igualá 4 h · besamanos / besapiés 8 h
--   · el resto 2 h. La Junta puede forzar «abierto» o «cerrado» desde el directo.
--
-- Requiere calendar_event_type_besapies.sql (columnas time_slots, span_until,
-- live_force_state). SQL Editor · PRE y PROD. Se puede ejecutar más de una vez.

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
      case e.event_type
        when 'procesion' then interval '6 hours'
        when 'gloria' then interval '4 hours'
        when 'ensayo' then interval '4 hours'
        when 'iguala' then interval '4 hours'
        when 'besamanos' then interval '8 hours'
        when 'besapies' then interval '8 hours'
        else interval '2 hours'
      end as fallback
    from public.calendar_events e
    where e.id = p_event_id
      and e.status = 'published'
      and e.event_type in (
        'ensayo', 'iguala', 'procesion', 'concierto', 'gloria', 'evento',
        'culto', 'besamanos', 'besapies', 'quinario', 'triduo', 'pregon',
        'traslado', 'muda', 'desarma', 'retranqueo', 'via_crucis',
        'via_crucis_consejo'
      )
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
      when d.live_force_state = 'open' then true
      when d.live_force_state = 'closed' then false
      -- Hoy no es ninguno de los días del acto.
      when d.today < d.first_day or d.today > d.last_day then false
      -- Con franjas: abierto dentro de alguna franja de HOY.
      when d.has_slots then exists (
        select 1
        from jsonb_array_elements(d.time_slots) as slot
        where jsonb_typeof(slot) = 'object'
          and (slot->>'start') ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
          and d.today + (slot->>'start')::time <= d.local_now
          -- Fecha + hora (+ intervalo) para no dar la vuelta a medianoche.
          and d.local_now < case
            when (slot->>'end') ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
              and (slot->>'end') > (slot->>'start')
            then d.today + (slot->>'end')::time
            else d.today + (slot->>'start')::time + d.fallback
          end
      )
      -- Sin franjas: desde la hora de inicio de HOY hasta la hora de fin
      -- (solo en actos de un día) o la ventana por defecto.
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
