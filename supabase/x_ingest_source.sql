-- Redes X → Para ti, con origen visible.
-- Las publicaciones que vienen de X guardan de qué hermandad salen (escudo,
-- nombre, @handle y enlace al tweet) para que la app las pinte con el escudo
-- de la hermandad y la marca «vía X», distintas de las de Círculo Cofrade.
-- Y si el tweet trae vídeo, se guarda la URL del MP4 de X (sin subirlo).
-- Requiere: x_ingest_para_ti.sql, editorial_video_hls.sql.
-- SQL Editor · PRE y PROD. Se puede ejecutar más de una vez.

-- 1) Origen en forum_topics -------------------------------------------------
alter table public.forum_topics
  add column if not exists source_kind text,
  add column if not exists source_topic_id text,
  add column if not exists source_forum_id text,
  add column if not exists source_name text,
  add column if not exists source_avatar_url text,
  add column if not exists source_handle text,
  add column if not exists source_url text;

alter table public.forum_topics
  drop constraint if exists forum_topics_source_kind_check;
alter table public.forum_topics
  add constraint forum_topics_source_kind_check
  check (source_kind is null or source_kind in ('x'));

comment on column public.forum_topics.source_kind is
  'Origen externo de una publicación de Para ti. x = post de una hermandad en X.';
comment on column public.forum_topics.source_topic_id is
  'Tablón de la hermandad de la que sale (escudo y enlace).';
comment on column public.forum_topics.source_name is
  'Título del tablón en el momento de publicar (p. ej. «Domingo de Ramos · Hdad. de la Hiniesta»).';
comment on column public.forum_topics.source_avatar_url is
  'Escudo remoto del tablón (icon_image_url) si lo tiene.';

-- 2) Vídeo de X: proveedor «x» (MP4 en video.twimg.com, nada que borrar) ----
alter table public.forum_topics
  drop constraint if exists forum_topics_video_provider_check;
alter table public.forum_topics
  add constraint forum_topics_video_provider_check
  check (video_provider is null or video_provider in ('r2', 'stream', 'x'));

alter table public.x_ingest_drafts
  add column if not exists video_url text,
  add column if not exists video_poster_url text;

-- 3) Publicar en Para ti (con origen y vídeo) --------------------------------
drop function if exists public.x_ingest_publish_para_ti(uuid, text, text, text, text);
drop function if exists public.x_ingest_publish_para_ti(uuid, text, text, text, text, text[]);

create or replace function public.x_ingest_publish_para_ti(
  p_draft_id uuid,
  p_title text,
  p_body text,
  p_cover_image_url text default null,
  p_cover_image_credit text default null,
  p_gallery_image_urls text[] default '{}',
  p_video_url text default null,
  p_video_poster_url text default null
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_draft public.x_ingest_drafts%rowtype;
  v_topic public.forum_topics;
  v_board public.forum_topics%rowtype;
  v_credit text := nullif(trim(coalesce(p_cover_image_credit, '')), '');
  v_cover text := nullif(trim(coalesce(p_cover_image_url, '')), '');
  v_video text := nullif(trim(coalesce(p_video_url, '')), '');
  v_poster text := nullif(trim(coalesce(p_video_poster_url, '')), '');
  v_gallery text[];
begin
  if not public.is_admin_user(auth.uid()) then
    raise exception 'Solo un admin puede publicar borradores de X';
  end if;

  select * into v_draft
  from public.x_ingest_drafts
  where id = p_draft_id
  for update;

  if not found then
    raise exception 'Borrador no encontrado';
  end if;
  if v_draft.status <> 'pending' then
    raise exception 'Este borrador ya no está pendiente';
  end if;

  if v_video is not null and v_video !~* '^https://video\.twimg\.com/' then
    raise exception 'El vídeo debe venir de video.twimg.com';
  end if;

  -- Con vídeo, el póster hace de portada si no se eligió otra.
  if v_video is not null then
    v_poster := coalesce(v_poster, v_cover);
    v_cover := coalesce(v_cover, v_poster);
  end if;

  v_topic := public.create_editorial_post(p_title, p_body, null, v_cover, null);

  if v_cover is not null and v_credit is not null then
    update public.forum_topics
    set cover_image_credit = left(v_credit, 160)
    where id = v_topic.id;
  end if;

  -- Montón de fotos detrás de la portada (máx. 3). Con vídeo, sin montón.
  select coalesce(array_agg(u order by ord), '{}')
  into v_gallery
  from (
    select nullif(trim(item), '') as u, ord
    from unnest(coalesce(p_gallery_image_urls, '{}')) with ordinality as t(item, ord)
  ) cleaned
  where u is not null
    and u is distinct from v_cover;
  v_gallery := case when v_video is null then coalesce(v_gallery[1:3], '{}') else '{}' end;

  if v_cover is not null
     and coalesce(array_length(v_gallery, 1), 0) > 0
     and exists (
       select 1 from information_schema.columns
       where table_schema = 'public'
         and table_name = 'forum_topics'
         and column_name = 'gallery_image_urls'
     ) then
    execute 'update public.forum_topics set gallery_image_urls = $1 where id = $2'
      using v_gallery, v_topic.id;
  end if;

  if v_video is not null then
    update public.forum_topics
    set video_url = v_video,
        video_poster_url = v_poster,
        video_status = 'ready',
        video_provider = 'x',
        video_external_id = null
    where id = v_topic.id;
  end if;

  -- Origen: la hermandad del tablón unido a la cuenta de X.
  select * into v_board from public.forum_topics where id = v_draft.topic_id;

  update public.forum_topics
  set source_kind = 'x',
      source_topic_id = v_draft.topic_id,
      source_forum_id = v_board.forum_id,
      source_name = v_board.title,
      source_avatar_url = nullif(trim(coalesce(v_board.icon_image_url, '')), ''),
      source_handle = v_draft.handle,
      source_url = v_draft.source_url
  where id = v_topic.id;

  update public.x_ingest_drafts
  set
    status = 'published',
    destination = 'para_ti',
    title = trim(p_title),
    body = trim(coalesce(p_body, '')),
    cover_image_url = v_cover,
    cover_image_credit = v_credit,
    gallery_image_urls = coalesce(v_gallery, '{}'),
    video_url = v_video,
    video_poster_url = v_poster,
    published_topic_id = v_topic.id,
    reviewed_by = auth.uid(),
    reviewed_at = now()
  where id = p_draft_id;

  return v_topic.id;
end;
$$;

revoke all on function public.x_ingest_publish_para_ti(uuid, text, text, text, text, text[], text, text) from public;
grant execute on function public.x_ingest_publish_para_ti(uuid, text, text, text, text, text[], text, text) to authenticated;

-- 4) Lo ya publicado desde X recibe su origen ---------------------------------
update public.forum_topics t
set source_kind = 'x',
    source_topic_id = d.topic_id,
    source_forum_id = b.forum_id,
    source_name = b.title,
    source_avatar_url = nullif(trim(coalesce(b.icon_image_url, '')), ''),
    source_handle = d.handle,
    source_url = d.source_url
from public.x_ingest_drafts d
left join public.forum_topics b on b.id = d.topic_id
where d.published_topic_id = t.id
  and d.destination = 'para_ti'
  and t.source_kind is null;

notify pgrst, 'reload schema';
