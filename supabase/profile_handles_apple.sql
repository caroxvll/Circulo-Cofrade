-- @ de quien entra con Apple + @ editable.
--
-- Problema: si alguien entra con Apple y elige «Ocultar mi email», Apple da un
-- correo inventado (hebnejfidjkis@privaterelay.appleid.com) y el @ salía de
-- ahí: @hebnejfidjkis. Además, al cambiar el @ las publicaciones antiguas
-- seguían mostrando el viejo.
--
-- Este SQL:
--   1) Unifica handle_new_user (había 3 versiones): con email oculto de Apple
--      ya no usa el código; deja un @ temporal user_… y la app pide elegirlo.
--   2) Arregla los perfiles que ya tienen el @ raro: les propone uno a partir
--      de su nombre y les vuelve a pedir «Completa tu perfil» al abrir la app.
--   3) Cuando alguien cambia su @, se actualiza en lo que ya publicó.
-- Requiere schema.sql. SQL Editor · PRE y PROD. Se puede ejecutar más de una vez.

-- ── Utilidades ──────────────────────────────────────────────────────────────

-- «José Mª Pérez» → «josemperez» (a-z, 0-9 y _).
create or replace function public.profile_handle_slug(p_text text)
returns text
language sql
immutable
as $$
  select lower(regexp_replace(
    translate(
      lower(coalesce(p_text, '')),
      'áàäâãéèëêíìïîóòöôõúùüûñçªº',
      'aaaaaeeeeiiiiooooouuuuncao'
    ),
    '[^a-z0-9_]', '', 'g'
  ));
$$;

create or replace function public.is_apple_private_email(p_email text)
returns boolean
language sql
immutable
as $$
  select coalesce(p_email, '') ilike '%@privaterelay.appleid.com';
$$;

-- @ libre a partir de una base (3–20 caracteres). Si está cogido, añade cifras.
create or replace function public.unique_profile_handle(p_base text, p_user uuid)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_base text := left(public.profile_handle_slug(p_base), 16);
  v_try text;
  v_n int := 0;
begin
  if char_length(v_base) < 3 then
    v_base := 'user_' || substr(replace(p_user::text, '-', ''), 1, 8);
  end if;
  v_try := left(v_base, 20);
  while exists (
    select 1 from public.profiles
    where lower(handle) = lower(v_try) and id <> p_user
  ) loop
    v_n := v_n + 1;
    v_try := left(v_base, 16) || (10 + floor(random() * 89))::int::text;
    if v_n > 30 then
      v_try := 'user_' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
    end if;
  end loop;
  return v_try;
end;
$$;

-- ── 1) Alta de perfil ───────────────────────────────────────────────────────
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_meta jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  v_private boolean := public.is_apple_private_email(new.email);
  v_email_local text := case when v_private then null else split_part(new.email, '@', 1) end;
  v_name text;
  v_display text;
  v_base text;
  v_avatar text;
  v_account_type text;
  v_verified boolean;
begin
  v_name := coalesce(
    nullif(trim(v_meta ->> 'display_name'), ''),
    nullif(trim(v_meta ->> 'full_name'), ''),
    nullif(trim(v_meta ->> 'name'), '')
  );

  v_display := left(coalesce(v_name, nullif(v_email_local, ''), 'Cofrade'), 40);
  if char_length(v_display) < 2 then
    v_display := 'Cofrade';
  end if;

  -- @: el elegido al registrarse; si no, el email (salvo email oculto de Apple:
  -- entonces el nombre, y si no hay, uno temporal que la app pide cambiar).
  v_base := coalesce(
    nullif(trim(v_meta ->> 'handle'), ''),
    case when v_private then v_name else v_email_local end
  );
  if v_base is null or char_length(public.profile_handle_slug(v_base)) < 3 then
    v_base := 'user_' || substr(replace(new.id::text, '-', ''), 1, 8);
  end if;

  v_avatar := coalesce(
    nullif(trim(v_meta ->> 'avatar_url'), ''),
    nullif(trim(v_meta ->> 'picture'), '')
  );

  v_account_type := coalesce(v_meta ->> 'account_type', 'cofrade');
  if v_account_type not in ('cofrade', 'brotherhood') then
    v_account_type := 'cofrade';
  end if;
  v_verified := coalesce((v_meta ->> 'verified')::boolean, false);

  insert into public.profiles (id, handle, display_name, avatar_url, account_type, verified)
  values (
    new.id,
    public.unique_profile_handle(v_base, new.id),
    v_display,
    v_avatar,
    v_account_type,
    v_verified
  )
  on conflict (id) do nothing;

  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ── 3) Al cambiar el @, se actualiza en lo ya publicado ─────────────────────
-- Solo las copias que tenían el @ antiguo de esa persona. Las publicaciones de
-- Para ti (firmadas «@cofradeo») no se tocan.
create or replace function public.profiles_sync_author_handle()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_old text := lower(old.handle);
  v_new text := new.handle;
begin
  if new.handle is not distinct from old.handle then
    return new;
  end if;

  update public.forum_topics
  set author_handle = case when left(author_handle, 1) = '@' then '@' || v_new else v_new end
  where author_id = new.id
    and coalesce(is_editorial, false) = false
    and lower(ltrim(author_handle, '@')) = v_old;

  update public.forum_replies
  set author_handle = case when left(author_handle, 1) = '@' then '@' || v_new else v_new end
  where author_id = new.id
    and lower(ltrim(author_handle, '@')) = v_old;

  if to_regclass('public.ss_live_updates') is not null then
    execute 'update public.ss_live_updates set author_handle = $1
             where user_id = $2 and lower(ltrim(author_handle, ''@'')) = $3'
      using v_new, new.id, v_old;
  end if;
  if to_regclass('public.event_live_updates') is not null then
    execute 'update public.event_live_updates set author_handle = $1
             where user_id = $2 and lower(ltrim(author_handle, ''@'')) = $3'
      using v_new, new.id, v_old;
  end if;
  if to_regclass('public.hermandad_scheduled_posts') is not null then
    execute 'update public.hermandad_scheduled_posts set author_handle = $1
             where author_id = $2 and lower(ltrim(author_handle, ''@'')) = $3'
      using v_new, new.id, v_old;
  end if;
  if to_regclass('public.noticias_scheduled') is not null then
    execute 'update public.noticias_scheduled set author_handle = $1
             where author_id = $2 and lower(ltrim(author_handle, ''@'')) = $3'
      using v_new, new.id, v_old;
  end if;

  return new;
end;
$$;

drop trigger if exists trg_profiles_sync_author_handle on public.profiles;
create trigger trg_profiles_sync_author_handle
  after update of handle on public.profiles
  for each row
  execute function public.profiles_sync_author_handle();

-- ── 2) Arreglar los @ raros que ya existen ──────────────────────────────────
-- Perfiles de Apple con email oculto cuyo @ es el código del email. Se les pone
-- uno a partir de su nombre (o uno temporal user_…) y se les quita la marca de
-- «perfil completado» para que la app les pida confirmarlo al entrar.
drop table if exists _apple_handle_fix;
create temporary table _apple_handle_fix (
  id uuid primary key,
  old_handle text,
  new_handle text,
  display_name text
);

insert into _apple_handle_fix (id, old_handle, display_name)
select p.id, p.handle, p.display_name
from public.profiles p
join auth.users u on u.id = p.id
where public.is_apple_private_email(u.email)
  and lower(p.handle) = public.profile_handle_slug(split_part(u.email, '@', 1))
on conflict (id) do nothing;

-- Nombre «de verdad» si no es también el código del email.
update _apple_handle_fix f
set new_handle = public.unique_profile_handle(
  case
    when public.profile_handle_slug(f.display_name) <> lower(f.old_handle)
     and char_length(public.profile_handle_slug(f.display_name)) >= 3
      then f.display_name
    else 'user_' || substr(replace(f.id::text, '-', ''), 1, 8)
  end,
  f.id
);

update public.profiles p
set handle = f.new_handle,
    display_name = case
      when public.profile_handle_slug(p.display_name) = lower(f.old_handle) then 'Cofrade'
      else p.display_name
    end
from _apple_handle_fix f
where p.id = f.id;

update auth.users u
set raw_user_meta_data = coalesce(u.raw_user_meta_data, '{}'::jsonb) - 'onboarding_completed'
from _apple_handle_fix f
where u.id = f.id;

-- Resultado: a quién se ha cambiado y cómo.
select old_handle as "@ anterior", new_handle as "@ nuevo", display_name as "nombre"
from _apple_handle_fix
order by new_handle;
