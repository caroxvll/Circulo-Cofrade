-- Redes X → Para ti.
-- Los borradores de X se pueden retocar (título, texto, portada, crédito) y
-- publicarse como publicación de «Para ti» además de en el tablón de la hermandad.
-- Requiere: x_ingest.sql, editorial_event_link.sql (create_editorial_post) e
-- image_credits.sql (forum_topics.cover_image_credit). Para varias fotos:
-- editorial_gallery.sql (forum_topics.gallery_image_urls); si falta, solo portada.
-- Las fotos de X NO se suben a Storage: se guarda su URL (pbs.twimg.com).
-- SQL Editor · PRE y PROD.

alter table public.x_ingest_drafts
  add column if not exists title text,
  add column if not exists raw_body text,
  add column if not exists cover_image_url text,
  add column if not exists cover_image_credit text,
  add column if not exists gallery_image_urls text[] not null default '{}',
  add column if not exists destination text not null default 'board',
  add column if not exists published_topic_id text,
  add column if not exists edited_at timestamptz;

alter table public.x_ingest_drafts
  drop constraint if exists x_ingest_drafts_destination_check;
alter table public.x_ingest_drafts
  add constraint x_ingest_drafts_destination_check
  check (destination in ('board', 'para_ti'));

comment on column public.x_ingest_drafts.raw_body is
  'Texto original tal cual lo devolvió X (con enlaces t.co). body es la versión limpia/editada.';
comment on column public.x_ingest_drafts.title is
  'Título para Para ti (sugerido al importar, editable).';
comment on column public.x_ingest_drafts.destination is
  'board = respuesta oficial en el tablón de la hermandad · para_ti = publicación editorial.';

-- Los borradores antiguos conservan su texto original.
update public.x_ingest_drafts
set raw_body = body
where raw_body is null;

drop function if exists public.x_ingest_publish_para_ti(uuid, text, text, text, text);

create or replace function public.x_ingest_publish_para_ti(
  p_draft_id uuid,
  p_title text,
  p_body text,
  p_cover_image_url text default null,
  p_cover_image_credit text default null,
  p_gallery_image_urls text[] default '{}'
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_draft public.x_ingest_drafts%rowtype;
  v_topic public.forum_topics;
  v_credit text := nullif(trim(coalesce(p_cover_image_credit, '')), '');
  v_cover text := nullif(trim(coalesce(p_cover_image_url, '')), '');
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

  -- Misma ruta que «Publicar en Para ti» de Noticias (valida título/cuerpo).
  v_topic := public.create_editorial_post(p_title, p_body, null, v_cover, null);

  if v_cover is not null and v_credit is not null then
    update public.forum_topics
    set cover_image_credit = left(v_credit, 160)
    where id = v_topic.id;
  end if;

  -- Montón de fotos detrás de la portada (máx. 3, sin repetir la portada).
  select coalesce(array_agg(u order by ord), '{}')
  into v_gallery
  from (
    select nullif(trim(item), '') as u, ord
    from unnest(coalesce(p_gallery_image_urls, '{}')) with ordinality as t(item, ord)
  ) cleaned
  where u is not null
    and u is distinct from v_cover;
  v_gallery := coalesce(v_gallery[1:3], '{}');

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

  update public.x_ingest_drafts
  set
    status = 'published',
    destination = 'para_ti',
    title = trim(p_title),
    body = trim(coalesce(p_body, '')),
    cover_image_url = v_cover,
    cover_image_credit = v_credit,
    gallery_image_urls = coalesce(v_gallery, '{}'),
    published_topic_id = v_topic.id,
    reviewed_by = auth.uid(),
    reviewed_at = now()
  where id = p_draft_id;

  return v_topic.id;
end;
$$;

revoke all on function public.x_ingest_publish_para_ti(uuid, text, text, text, text, text[]) from public;
grant execute on function public.x_ingest_publish_para_ti(uuid, text, text, text, text, text[]) to authenticated;

notify pgrst, 'reload schema';
