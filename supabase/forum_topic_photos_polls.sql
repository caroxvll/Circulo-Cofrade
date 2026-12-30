-- Foros: varias fotos por tema, encuestas de hasta 12 opciones y encuesta editable.
--
--   · Fotos: la primera es la portada (cover_image_url) y el resto va en
--     gallery_image_urls (hasta 5 más = 6 en total). El autor ya puede editar
--     su tema; esto solo asegura la columna.
--   · Encuestas: de 2 a 12 opciones (antes 6).
--   · update_topic_poll: el autor (o la Junta) cambia la pregunta, corrige o
--     quita opciones SIN votos y añade nuevas. Las opciones ya votadas no se
--     cambian ni se quitan, para no falsear el resultado. Encuesta cerrada:
--     solo la Junta.
-- Requiere topic_polls.sql. SQL Editor · PRE y PROD. Se puede ejecutar más de una vez.

alter table public.forum_topics
  add column if not exists gallery_image_urls text[] not null default '{}';

-- ── Crear encuesta: hasta 12 opciones ───────────────────────────────────────
create or replace function public.create_topic_poll(
  p_topic_id text,
  p_question text,
  p_options text[]
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_poll_id uuid;
  v_q text := trim(coalesce(p_question, ''));
  v_opt text;
  v_i int := 0;
  v_n int;
begin
  if v_uid is null then
    raise exception 'Debes iniciar sesión';
  end if;

  if char_length(v_q) < 5 or char_length(v_q) > 200 then
    raise exception 'La pregunta debe tener entre 5 y 200 caracteres';
  end if;

  v_n := coalesce(array_length(p_options, 1), 0);
  if v_n < 2 or v_n > 12 then
    raise exception 'La encuesta necesita entre 2 y 12 opciones';
  end if;

  if not exists (
    select 1 from public.forum_topics
    where id = p_topic_id and author_id = v_uid
  ) then
    raise exception 'Solo el autor del tema puede crear la encuesta';
  end if;

  if exists (select 1 from public.topic_polls where topic_id = p_topic_id) then
    raise exception 'Este tema ya tiene una encuesta';
  end if;

  insert into public.topic_polls (topic_id, question, created_by)
  values (p_topic_id, v_q, v_uid)
  returning id into v_poll_id;

  foreach v_opt in array p_options loop
    v_opt := trim(coalesce(v_opt, ''));
    if char_length(v_opt) < 1 or char_length(v_opt) > 80 then
      raise exception 'Cada opción debe tener entre 1 y 80 caracteres';
    end if;
    insert into public.topic_poll_options (poll_id, label, sort_order)
    values (v_poll_id, v_opt, v_i);
    v_i := v_i + 1;
  end loop;

  return v_poll_id;
end;
$$;

grant execute on function public.create_topic_poll(text, text, text[]) to authenticated;

-- ── Editar encuesta ─────────────────────────────────────────────────────────
-- p_options: [{"id": "<uuid opcional>", "label": "texto"}, …] en el orden final.
-- Sin id = opción nueva. Las existentes que no vengan se quitan (solo si no
-- tienen votos).
create or replace function public.update_topic_poll(
  p_poll_id uuid,
  p_question text,
  p_options jsonb
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_poll public.topic_polls%rowtype;
  v_is_owner boolean;
  v_is_staff boolean;
  v_q text := trim(coalesce(p_question, ''));
  v_item jsonb;
  v_id uuid;
  v_label text;
  v_old text;
  v_votes int;
  v_keep uuid[] := '{}';
  v_i int := 0;
  v_n int;
begin
  if v_uid is null then
    raise exception 'Debes iniciar sesión';
  end if;

  select * into v_poll from public.topic_polls where id = p_poll_id for update;
  if not found then
    raise exception 'Encuesta no encontrada';
  end if;

  v_is_owner := exists (
    select 1 from public.forum_topics
    where id = v_poll.topic_id and author_id = v_uid
  );
  v_is_staff := public.is_staff_user(v_uid);
  if not v_is_owner and not v_is_staff then
    raise exception 'Solo el autor del tema puede editar la encuesta';
  end if;
  if v_poll.closed_at is not null and not v_is_staff then
    raise exception 'La encuesta está cerrada';
  end if;

  if char_length(v_q) < 5 or char_length(v_q) > 200 then
    raise exception 'La pregunta debe tener entre 5 y 200 caracteres';
  end if;

  if jsonb_typeof(p_options) <> 'array' then
    raise exception 'Opciones no válidas';
  end if;
  v_n := jsonb_array_length(p_options);
  if v_n < 2 or v_n > 12 then
    raise exception 'La encuesta necesita entre 2 y 12 opciones';
  end if;

  -- Opciones existentes que se mantienen (para saber cuáles se quitan).
  for v_item in select * from jsonb_array_elements(p_options) loop
    if coalesce(v_item ->> 'id', '') <> '' then
      v_keep := v_keep || (v_item ->> 'id')::uuid;
    end if;
  end loop;

  -- Quitar las que no vienen: solo si nadie las ha votado.
  if exists (
    select 1
    from public.topic_poll_options o
    where o.poll_id = p_poll_id
      and not (o.id = any (v_keep))
      and exists (select 1 from public.topic_poll_votes v where v.option_id = o.id)
  ) then
    raise exception 'No se puede quitar una opción que ya tiene votos';
  end if;
  delete from public.topic_poll_options o
  where o.poll_id = p_poll_id and not (o.id = any (v_keep));

  -- Aparta los órdenes para poder reordenar sin chocar con unique(poll_id, sort_order).
  update public.topic_poll_options
  set sort_order = sort_order + 1000
  where poll_id = p_poll_id;

  for v_item in select * from jsonb_array_elements(p_options) loop
    v_label := trim(coalesce(v_item ->> 'label', ''));
    if char_length(v_label) < 1 or char_length(v_label) > 80 then
      raise exception 'Cada opción debe tener entre 1 y 80 caracteres';
    end if;

    if coalesce(v_item ->> 'id', '') <> '' then
      v_id := (v_item ->> 'id')::uuid;
      select label into v_old
      from public.topic_poll_options
      where id = v_id and poll_id = p_poll_id;
      if not found then
        raise exception 'Opción no encontrada';
      end if;
      select count(*) into v_votes from public.topic_poll_votes where option_id = v_id;
      if v_votes > 0 and v_label is distinct from trim(v_old) then
        raise exception 'No se puede cambiar el texto de una opción que ya tiene votos';
      end if;
      update public.topic_poll_options
      set label = v_label, sort_order = v_i
      where id = v_id;
    else
      insert into public.topic_poll_options (poll_id, label, sort_order)
      values (p_poll_id, v_label, v_i);
    end if;
    v_i := v_i + 1;
  end loop;

  update public.topic_polls set question = v_q where id = p_poll_id;
end;
$$;

revoke all on function public.update_topic_poll(uuid, text, jsonb) from public;
grant execute on function public.update_topic_poll(uuid, text, jsonb) to authenticated;

notify pgrst, 'reload schema';
