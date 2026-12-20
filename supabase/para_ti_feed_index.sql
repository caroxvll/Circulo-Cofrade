-- Para ti · scroll infinito.
-- La app pide las publicaciones por tandas de 20, de la más nueva a la más
-- antigua («las anteriores a la última que tengo»). Este índice parcial cubre
-- justo esa consulta para que siga siendo rápida con miles de publicaciones.
-- SQL Editor · PRE y PROD. Se puede ejecutar más de una vez.

create index if not exists forum_topics_para_ti_feed_idx
  on public.forum_topics (created_at desc, id desc)
  where is_editorial = true and status = 'published';

analyze public.forum_topics;
