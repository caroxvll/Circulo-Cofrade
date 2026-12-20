-- Para ti · posts de hermandades traídos de X: solo reacciones, sin comentarios.
-- La app nueva ya oculta la caja de respuesta; esto lo garantiza también para
-- versiones antiguas de la app o llamadas directas a la API.
-- Requiere: x_ingest_source.sql (forum_topics.source_kind).
-- SQL Editor · PRE y PROD. Se puede ejecutar más de una vez.

create or replace function public.forum_replies_block_x_source()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if exists (
    select 1
    from public.forum_topics t
    where t.id = new.topic_id
      and t.source_kind = 'x'
  ) then
    raise exception 'Las publicaciones de hermandades traídas de X no admiten comentarios, solo reacciones.'
      using errcode = 'P0001';
  end if;
  return new;
end;
$$;

drop trigger if exists forum_replies_block_x_source on public.forum_replies;
create trigger forum_replies_block_x_source
  before insert on public.forum_replies
  for each row
  execute function public.forum_replies_block_x_source();
