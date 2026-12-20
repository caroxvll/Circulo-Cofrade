-- Consumo · «Liberar espacio».
--   1) Archivos huérfanos: imágenes de Storage que ninguna fila usa ya.
--   2) Quitar las imágenes de lo antiguo (eventos, noticias, Para ti).
--   3) Borrar contenido antiguo entero (con vista previa y confirmación).
--   4) Cerrar temas de foro sin actividad (no borra nada).
-- Estas funciones solo las llama la Edge Function «storage-cleanup» (service
-- role), que comprueba antes que quien pide es admin. Los archivos de Storage
-- se borran desde la función con la API de Storage, nunca aquí.
-- SQL Editor · PRE y PROD. Se puede ejecutar más de una vez.

-- ── Referencias: qué archivos de Storage se usan ────────────────────────────
-- Recorre TODAS las columnas de texto / json / text[] de las tablas de public
-- y saca las URL de Storage (…/storage/v1/object/public/<bucket>/<ruta>).
-- También cuenta como usado un archivo cuya ruta aparece tal cual en una
-- columna de texto (por si algo guardara la ruta en vez de la URL).
create or replace function public.storage_cleanup_refs()
returns table (bucket text, path text)
language plpgsql
security definer
set search_path = public, storage, pg_temp
as $$
declare
  r record;
  v_expr text;
  v_pattern constant text :=
    '/storage/v1/object/(?:public|sign|authenticated)/([^/\s"''?#]+)/([^\s"''?#)<>\]\\]+)';
begin
  for r in
    select c.table_name, c.column_name, c.data_type, c.udt_name
    from information_schema.columns c
    join information_schema.tables t
      on t.table_schema = c.table_schema
     and t.table_name = c.table_name
     and t.table_type = 'BASE TABLE'
    where c.table_schema = 'public'
      and (
        c.data_type in ('text', 'character varying', 'json', 'jsonb')
        or (c.data_type = 'ARRAY' and c.udt_name in ('_text', '_varchar'))
      )
  loop
    v_expr := case
      when r.data_type in ('json', 'jsonb') then format('%I::text', r.column_name)
      when r.data_type = 'ARRAY' then format('array_to_string(%I, '' '')', r.column_name)
      else format('%I', r.column_name)
    end;

    -- URL de Storage dentro del valor (texto, markdown, json…).
    return query execute format(
      'select m[1]::text, m[2]::text
         from (select %s as v from public.%I) s,
              lateral regexp_matches(s.v, %L, ''g'') m
        where s.v like ''%%/storage/v1/object/%%''',
      v_expr, r.table_name, v_pattern
    );

    -- Ruta suelta igual al nombre del archivo (solo columnas de texto simple).
    if r.data_type in ('text', 'character varying') then
      return query execute format(
        'select o.bucket_id::text, o.name::text
           from storage.objects o
           join (select distinct %I as v from public.%I
                  where %I like ''%%/%%'' and length(%I) < 500) s
             on s.v = o.name',
        r.column_name, r.table_name, r.column_name, r.column_name
      );
    end if;
  end loop;
end;
$$;

-- ── 1) Huérfanos ────────────────────────────────────────────────────────────
-- Archivos de buckets públicos que nadie usa y con más de p_min_age_days días
-- (lo recién subido puede ser un borrador a medias).
create or replace function public.admin_storage_orphans(p_min_age_days int default 7)
returns table (bucket_id text, name text, bytes bigint, created_at timestamptz)
language sql
security definer
set search_path = public, storage, pg_temp
as $$
  with refs as (
    select distinct bucket, path from public.storage_cleanup_refs()
  )
  select
    o.bucket_id::text,
    o.name::text,
    coalesce((o.metadata ->> 'size')::bigint, 0) as bytes,
    o.created_at
  from storage.objects o
  join storage.buckets b on b.id = o.bucket_id and b.public
  where o.created_at < now() - make_interval(days => greatest(coalesce(p_min_age_days, 7), 1))
    and o.name not like '%.emptyFolderPlaceholder'
    and not exists (
      select 1 from refs r
      where r.bucket = o.bucket_id
        and (r.path = o.name or replace(r.path, '%20', ' ') = o.name)
    )
  order by 3 desc, 4;
$$;

-- Bytes de los archivos de Storage a los que apuntan unas URL.
create or replace function public.storage_cleanup_bytes(p_urls text[])
returns bigint
language sql
stable
security definer
set search_path = public, storage, pg_temp
as $$
  select coalesce(sum((o.metadata ->> 'size')::bigint), 0)
  from storage.objects o
  join (
    select m[1] as bucket, m[2] as path
    from unnest(coalesce(p_urls, '{}')) u,
         lateral regexp_matches(
           u,
           '/storage/v1/object/(?:public|sign|authenticated)/([^/\s"''?#]+)/([^\s"''?#)<>\]\\]+)'
         ) m
  ) r on r.bucket = o.bucket_id and r.path = o.name;
$$;

-- ── 2 y 3) Contenido antiguo: candidatos ────────────────────────────────────
-- p_kind: events (terminados) · news (Noticias) · para_ti (publicaciones de
-- Para ti) · topics (temas de foro sin actividad, para cerrarlos).
create or replace function public.admin_cleanup_candidates(
  p_kind text,
  p_months int default 12
)
returns table (
  id text,
  title text,
  happened_at timestamptz,
  detail text,
  image_bytes bigint,
  image_count int,
  blocked_reason text
)
language plpgsql
security definer
set search_path = public, storage, pg_temp
as $$
declare
  v_cutoff timestamptz := now() - make_interval(months => greatest(coalesce(p_months, 12), 1));
begin
  if p_kind = 'events' then
    return query
    select
      e.id::text,
      e.title::text,
      coalesce(e.ends_at, e.span_until::timestamptz, e.starts_at) as happened_at,
      concat_ws(' · ', e.event_type, nullif(e.organizer_label, ''))::text,
      public.storage_cleanup_bytes(array[e.cover_image_url, e.custom_icon_url]),
      (case when coalesce(e.cover_image_url, '') <> '' then 1 else 0 end
       + case when coalesce(e.custom_icon_url, '') <> '' then 1 else 0 end)::int,
      null::text
    from public.calendar_events e
    where coalesce(e.ends_at, e.span_until::timestamptz, e.starts_at) < v_cutoff
    order by 3;

  elsif p_kind in ('news', 'para_ti') then
    return query
    select
      t.id::text,
      t.title::text,
      t.created_at,
      concat_ws(' · ',
        case when t.source_kind = 'x' then 'desde X' end,
        case when t.comment_count > 0 then t.comment_count || ' comentarios' end,
        t.view_count || ' vistas'
      )::text,
      public.storage_cleanup_bytes(
        array[t.cover_image_url, t.video_poster_url] || coalesce(t.gallery_image_urls, '{}')
      ),
      (case when coalesce(t.cover_image_url, '') <> '' then 1 else 0 end
       + coalesce(array_length(t.gallery_image_urls, 1), 0))::int,
      case
        when t.video_provider in ('r2', 'stream')
          then 'Tiene un vídeo subido: bórrala desde Noticias para que se borre también el vídeo.'
      end::text
    from public.forum_topics t
    where t.created_at < v_cutoff
      and (
        (p_kind = 'news' and t.forum_id = 'noticias' and coalesce(t.is_editorial, false) = false)
        or (p_kind = 'para_ti' and t.is_editorial = true)
      )
    order by 3;

  elsif p_kind = 'topics' then
    return query
    with activity as (
      select t.id, greatest(t.created_at, max(r.created_at)) as last_at
      from public.forum_topics t
      left join public.forum_replies r on r.topic_id = t.id
      where t.status = 'published'
        and coalesce(t.is_closed, false) = false
        and coalesce(t.is_system, false) = false
        and coalesce(t.is_editorial, false) = false
        and coalesce(t.is_pinned, false) = false
        and t.forum_id not in ('hermandades', 'noticias')
      group by t.id, t.created_at
    )
    select
      t.id::text,
      t.title::text,
      a.last_at,
      concat_ws(' · ', t.forum_id, t.comment_count || ' respuestas')::text,
      0::bigint,
      0,
      null::text
    from activity a
    join public.forum_topics t on t.id = a.id
    where a.last_at < v_cutoff
    order by 3;

  else
    raise exception 'Tipo desconocido: %', p_kind;
  end if;
end;
$$;

-- ── 2, 3 y 4) Aplicar ───────────────────────────────────────────────────────
-- p_mode: strip (quitar imágenes) · delete (borrar entero) · close (cerrar temas).
-- Devuelve las URL de imágenes que dejaron de usarse en esas filas: la Edge
-- Function borra de Storage solo las que hayan quedado huérfanas de verdad.
create or replace function public.admin_cleanup_apply(
  p_kind text,
  p_mode text,
  p_ids text[]
)
returns table (affected int, released_urls text[])
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_urls text[] := '{}';
  v_count int := 0;
begin
  if coalesce(array_length(p_ids, 1), 0) = 0 then
    return query select 0, '{}'::text[];
    return;
  end if;
  if array_length(p_ids, 1) > 500 then
    raise exception 'Como mucho 500 elementos por vez';
  end if;

  if p_kind = 'events' then
    select coalesce(array_agg(u), '{}') into v_urls
    from (
      select unnest(array[e.cover_image_url, case when p_mode = 'delete' then e.custom_icon_url end]) as u
      from public.calendar_events e
      where e.id::text = any (p_ids)
    ) s
    where coalesce(u, '') <> '';

    if p_mode = 'strip' then
      update public.calendar_events
      set cover_image_url = '', updated_at = now()
      where id::text = any (p_ids) and cover_image_url <> '';
      get diagnostics v_count = row_count;
    elsif p_mode = 'delete' then
      -- Las noticias ligadas al evento se quedan, sin el enlace.
      if exists (
        select 1 from information_schema.columns
        where table_schema = 'public' and table_name = 'forum_topics'
          and column_name = 'calendar_event_id'
      ) then
        execute 'update public.forum_topics set calendar_event_id = null
                 where calendar_event_id::text = any ($1)'
          using p_ids;
      end if;
      delete from public.calendar_events where id::text = any (p_ids);
      get diagnostics v_count = row_count;
    else
      raise exception 'Modo no válido para eventos: %', p_mode;
    end if;

  elsif p_kind in ('news', 'para_ti') then
    select coalesce(array_agg(u), '{}') into v_urls
    from (
      select unnest(
        array[t.cover_image_url, t.video_poster_url] || coalesce(t.gallery_image_urls, '{}')
      ) as u
      from public.forum_topics t
      where t.id = any (p_ids)
        and coalesce(t.video_provider, '') not in ('r2', 'stream')
        and (
          (p_kind = 'news' and t.forum_id = 'noticias' and coalesce(t.is_editorial, false) = false)
          or (p_kind = 'para_ti' and t.is_editorial = true)
        )
    ) s
    where coalesce(u, '') <> '';

    if p_mode = 'strip' then
      update public.forum_topics t
      set cover_image_url = null,
          gallery_image_urls = '{}',
          cover_image_credit = null
      where t.id = any (p_ids)
        and coalesce(t.video_provider, '') not in ('r2', 'stream')
        and (
          (p_kind = 'news' and t.forum_id = 'noticias' and coalesce(t.is_editorial, false) = false)
          or (p_kind = 'para_ti' and t.is_editorial = true)
        )
        and (t.cover_image_url is not null or coalesce(array_length(t.gallery_image_urls, 1), 0) > 0);
      get diagnostics v_count = row_count;
    elsif p_mode = 'delete' then
      delete from public.forum_topics t
      where t.id = any (p_ids)
        and coalesce(t.video_provider, '') not in ('r2', 'stream')
        and (
          (p_kind = 'news' and t.forum_id = 'noticias' and coalesce(t.is_editorial, false) = false)
          or (p_kind = 'para_ti' and t.is_editorial = true)
        );
      get diagnostics v_count = row_count;
    else
      raise exception 'Modo no válido: %', p_mode;
    end if;

  elsif p_kind = 'topics' then
    if p_mode <> 'close' then
      raise exception 'Los temas de foro solo se cierran, no se borran desde aquí';
    end if;
    update public.forum_topics t
    set is_closed = true,
        close_status = 'closed'
    where t.id = any (p_ids)
      and coalesce(t.is_system, false) = false
      and coalesce(t.is_editorial, false) = false
      and t.forum_id not in ('hermandades', 'noticias');
    get diagnostics v_count = row_count;

  else
    raise exception 'Tipo desconocido: %', p_kind;
  end if;

  return query select v_count, v_urls;
end;
$$;

-- Solo la Edge Function (service role) puede llamarlas.
revoke all on function public.storage_cleanup_refs() from public, anon, authenticated;
revoke all on function public.admin_storage_orphans(int) from public, anon, authenticated;
revoke all on function public.storage_cleanup_bytes(text[]) from public, anon, authenticated;
revoke all on function public.admin_cleanup_candidates(text, int) from public, anon, authenticated;
revoke all on function public.admin_cleanup_apply(text, text, text[]) from public, anon, authenticated;
grant execute on function public.storage_cleanup_refs() to service_role;
grant execute on function public.admin_storage_orphans(int) to service_role;
grant execute on function public.storage_cleanup_bytes(text[]) to service_role;
grant execute on function public.admin_cleanup_candidates(text, int) to service_role;
grant execute on function public.admin_cleanup_apply(text, text, text[]) to service_role;

notify pgrst, 'reload schema';
