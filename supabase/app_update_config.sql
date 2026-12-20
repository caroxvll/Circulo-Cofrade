-- Aviso de actualización de la app (iOS y Android; la web siempre va al día).
-- Claves en app_config. Vacías = sin aviso. Formato «1.0.2» o «1.0.2+48».
--
--   app_latest_version  → si la instalada es más antigua: aviso abajo que se
--                         puede cerrar (sale una vez por cada versión nueva).
--   app_min_version     → si la instalada es más antigua: pantalla
--                         «Actualiza para seguir», no se puede usar la app.
--   app_store_url_ios   → enlace de la ficha en la App Store
--                         (App Store Connect → Información de la app → «Ver en App Store»).
--   app_store_url_android → ficha de Google Play (ya viene puesta).
--
-- Requiere: forum_pillar_covers.sql (tabla app_config). SQL Editor · PRE y PROD.
-- Se puede ejecutar más de una vez: no pisa valores que ya hayas cambiado.

insert into public.app_config (key, value)
values
  ('app_latest_version', ''),
  ('app_min_version', ''),
  ('app_store_url_ios', ''),
  ('app_store_url_android', 'https://play.google.com/store/apps/details?id=com.cofradeo.cofradeo')
on conflict (key) do nothing;

-- Ejemplos (cuando la 1.0.2 esté aprobada en las dos tiendas):
--
--   update public.app_config set value = '1.0.2', updated_at = now()
--   where key = 'app_latest_version';
--
--   -- Solo si un cambio rompe algo en las versiones anteriores:
--   update public.app_config set value = '1.0.2', updated_at = now()
--   where key = 'app_min_version';
--
--   update public.app_config
--   set value = 'https://apps.apple.com/es/app/idXXXXXXXXXX', updated_at = now()
--   where key = 'app_store_url_ios';
