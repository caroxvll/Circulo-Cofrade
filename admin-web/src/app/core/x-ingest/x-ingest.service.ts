import { Injectable } from '@angular/core';
import { getSupabase } from '../supabase.client';
import {
  HermandadTopicOption,
  parseHermandadTopicTitle,
} from '../community/community.service';

export interface XIngestSettings {
  enabled: boolean;
  intervalMinutes: number;
  maxPostsPerAccount: number;
  lastRunAt: string | null;
  lastRunStatus: string | null;
  lastRunError: string | null;
  lastRunNewPosts: number;
  lastRunAccounts: number;
  lastRunForced: boolean;
}

export interface XIngestAccount {
  id: string;
  topicId: string;
  handle: string;
  ingestEnabled: boolean;
  lastError: string | null;
  lastPulledAt: string | null;
  lastCapped: boolean;
  topicTitle: string | null;
  hermandadName: string;
}

export interface XIngestDraft {
  id: string;
  accountId: string;
  topicId: string;
  handle: string;
  xPostId: string;
  body: string;
  status: string;
  suggestedCategory: string;
  sourceUrl: string | null;
  media: Array<Record<string, string>>;
  postedAt: string | null;
  topicTitle: string | null;
  hermandadName: string;
  processionDay: string | null;
  imageUrl: string | null;
  /** Título para Para ti (sugerido al importar, editable). '' si aún no hay. */
  title: string;
  /** Texto original de X (con enlaces t.co). '' en borradores antiguos. */
  rawBody: string;
  /** Portada elegida para Para ti (null = primera foto del post). */
  coverImageUrl: string | null;
  coverImageCredit: string;
  /** Fotos detrás de la portada en Para ti (URLs de X, máx. 3). */
  galleryImageUrls: string[];
  /** true si la base de datos ya tiene x_ingest_para_ti.sql. */
  paraTiReady: boolean;
}

export interface XIngestRunResult {
  skipped?: boolean;
  reason?: string;
  message?: string;
  newPosts?: number;
  accounts?: number;
  skipBacklog?: boolean;
  errors?: string[];
}

const INTERVALS = [15, 30, 60, 120, 360];

/** Fila de x_ingest_drafts tal como llega de Supabase. */
interface XIngestDraftRow {
  id: string;
  account_id: string;
  topic_id: string;
  handle: string;
  x_post_id: string;
  body: string | null;
  status: string | null;
  suggested_category: string | null;
  source_url: string | null;
  media: unknown;
  posted_at: string | null;
  forum_topics: unknown;
  title?: string | null;
  raw_body?: string | null;
  cover_image_url?: string | null;
  cover_image_credit?: string | null;
  gallery_image_urls?: string[] | null;
}

@Injectable({ providedIn: 'root' })
export class XIngestService {
  readonly intervals = INTERVALS;

  async fetchSettings(): Promise<XIngestSettings> {
    const { data, error } = await getSupabase()
      .from('x_ingest_settings')
      .select(
        'enabled, interval_minutes, max_posts_per_account, last_run_at, last_run_status, last_run_error, last_run_new_posts, last_run_accounts, last_run_forced',
      )
      .eq('id', 1)
      .maybeSingle();
    if (error) throw error;
    if (!data) throw new Error('Falta x_ingest.sql en este proyecto');
    return {
      enabled: data.enabled === true,
      intervalMinutes: Number(data.interval_minutes ?? 60),
      maxPostsPerAccount: Number(data.max_posts_per_account ?? 8),
      lastRunAt: (data.last_run_at as string | null) ?? null,
      lastRunStatus: (data.last_run_status as string | null) ?? null,
      lastRunError: (data.last_run_error as string | null) ?? null,
      lastRunNewPosts: Number(data.last_run_new_posts ?? 0),
      lastRunAccounts: Number(data.last_run_accounts ?? 0),
      lastRunForced: data.last_run_forced === true,
    };
  }

  async saveSettings(input: {
    enabled: boolean;
    intervalMinutes: number;
    maxPostsPerAccount: number;
  }): Promise<void> {
    const { error } = await getSupabase()
      .from('x_ingest_settings')
      .update({
        enabled: input.enabled,
        interval_minutes: input.intervalMinutes,
        max_posts_per_account: input.maxPostsPerAccount,
        updated_at: new Date().toISOString(),
      })
      .eq('id', 1);
    if (error) throw error;
  }

  async fetchAccounts(): Promise<XIngestAccount[]> {
    const { data, error } = await getSupabase()
      .from('x_ingest_accounts')
      .select('id, topic_id, handle, ingest_enabled, last_error, last_pulled_at, last_capped, forum_topics(title)')
      .order('handle');
    if (error) throw error;
    return (data ?? []).map((row) => {
      const topic = row.forum_topics as { title?: string } | null;
      const title = topic?.title ?? null;
      return {
        id: String(row.id),
        topicId: String(row.topic_id),
        handle: String(row.handle),
        ingestEnabled: row.ingest_enabled !== false,
        lastError: (row.last_error as string | null) ?? null,
        lastPulledAt: (row.last_pulled_at as string | null) ?? null,
        lastCapped: row.last_capped === true,
        topicTitle: title,
        hermandadName: title
          ? parseHermandadTopicTitle(title).hermandadName
          : String(row.handle),
      };
    });
  }

  async upsertAccount(input: { topicId: string; handle: string }): Promise<void> {
    const { error } = await getSupabase().from('x_ingest_accounts').upsert(
      {
        topic_id: input.topicId,
        handle: input.handle.replace(/^@+/, '').trim(),
      },
      { onConflict: 'topic_id' },
    );
    if (error) throw error;
  }

  async setAccountEnabled(id: string, enabled: boolean): Promise<void> {
    const { error } = await getSupabase()
      .from('x_ingest_accounts')
      .update({ ingest_enabled: enabled })
      .eq('id', id);
    if (error) throw error;
  }

  async deleteAccount(id: string): Promise<void> {
    const { error } = await getSupabase()
      .from('x_ingest_accounts')
      .delete()
      .eq('id', id);
    if (error) throw error;
  }

  async fetchDrafts(): Promise<XIngestDraft[]> {
    const base =
      'id, account_id, topic_id, handle, x_post_id, body, status, suggested_category, source_url, media, posted_at, forum_topics(title)';
    const query = (columns: string) =>
      getSupabase()
        .from('x_ingest_drafts')
        .select(columns)
        .eq('status', 'pending')
        .order('created_at', { ascending: false })
        .limit(200);
    let paraTiReady = true;
    let { data, error } = await query(
      `${base}, title, raw_body, cover_image_url, cover_image_credit, gallery_image_urls`,
    );
    if (error && /title|raw_body|cover_image|column/i.test(error.message)) {
      // Falta x_ingest_para_ti.sql: seguimos con lo básico.
      paraTiReady = false;
      ({ data, error } = await query(base));
    }
    if (error) throw error;
    return ((data ?? []) as unknown as XIngestDraftRow[]).map((row) => {
      const topic = row.forum_topics as { title?: string } | null;
      const title = topic?.title ?? null;
      const parsed = title ? parseHermandadTopicTitle(title) : null;
      const media = Array.isArray(row.media)
        ? (row.media as Array<Record<string, string>>)
        : [];
      return {
        id: String(row.id),
        accountId: String(row.account_id),
        topicId: String(row.topic_id),
        handle: String(row.handle),
        xPostId: String(row.x_post_id),
        body: String(row.body ?? ''),
        status: String(row.status ?? 'pending'),
        suggestedCategory: String(row.suggested_category ?? 'noticia'),
        sourceUrl: (row.source_url as string | null) ?? null,
        media,
        postedAt: (row.posted_at as string | null) ?? null,
        topicTitle: title,
        hermandadName: parsed?.hermandadName ?? String(row.handle),
        processionDay: parsed?.processionDay ?? null,
        imageUrl: firstMediaUrl(media),
        title: String(row.title ?? ''),
        rawBody: String(row.raw_body ?? ''),
        coverImageUrl: row.cover_image_url ?? null,
        coverImageCredit: String(row.cover_image_credit ?? ''),
        galleryImageUrls: Array.isArray(row.gallery_image_urls) ? row.gallery_image_urls : [],
        paraTiReady,
      };
    });
  }

  async discardDraftsForTopic(topicId: string): Promise<number> {
    const { data, error } = await getSupabase()
      .from('x_ingest_drafts')
      .update({
        status: 'discarded',
        reviewed_at: new Date().toISOString(),
      })
      .eq('topic_id', topicId)
      .eq('status', 'pending')
      .select('id');
    if (error) throw error;
    return data?.length ?? 0;
  }

  async runPull(input: {
    force?: boolean;
    skipBacklog?: boolean;
    accountId?: string;
  } = {}): Promise<XIngestRunResult> {
    const { data, error } = await getSupabase().functions.invoke('x-ingest-pull', {
      body: {
        force: input.force !== false,
        skipBacklog: input.skipBacklog === true,
        accountId: input.accountId,
      },
    });
    if (error) throw error;
    const payload = data as Record<string, unknown>;
    if (payload?.['error']) {
      throw new Error(String(payload['error']));
    }
    return payload as XIngestRunResult;
  }

  async publishDraft(input: {
    draftId: string;
    topicId: string;
    category: string;
    body: string;
  }): Promise<void> {
    const { error } = await getSupabase().rpc('x_ingest_publish_draft', {
      p_draft_id: input.draftId,
      p_topic_id: input.topicId,
      p_category: input.category,
      p_body: input.body,
    });
    if (error) throw error;
  }

  /** Guarda los retoques sin publicar (para seguir otro día). */
  async saveDraftEdits(input: {
    draftId: string;
    title: string;
    body: string;
    coverImageUrl: string | null;
    coverImageCredit: string;
    galleryImageUrls: string[];
    category: string;
    topicId: string;
  }): Promise<void> {
    const { error } = await getSupabase()
      .from('x_ingest_drafts')
      .update({
        title: input.title.trim() || null,
        body: input.body,
        cover_image_url: input.coverImageUrl,
        cover_image_credit: input.coverImageCredit.trim() || null,
        gallery_image_urls: input.galleryImageUrls.slice(0, 3),
        suggested_category: input.category,
        topic_id: input.topicId,
        edited_at: new Date().toISOString(),
      })
      .eq('id', input.draftId)
      .eq('status', 'pending');
    if (error) {
      if (/column|title|cover_image|edited_at/i.test(error.message)) {
        throw new Error('Falta ejecutar supabase/x_ingest_para_ti.sql para guardar retoques.');
      }
      throw error;
    }
  }

  /** Publica el borrador como publicación de «Para ti». Devuelve el id del tema. */
  async publishParaTi(input: {
    draftId: string;
    title: string;
    body: string;
    coverImageUrl: string | null;
    coverImageCredit: string;
    galleryImageUrls: string[];
    /** MP4 de X; null = publicar con fotos. */
    videoUrl?: string | null;
    videoPosterUrl?: string | null;
  }): Promise<string> {
    const title = input.title.trim();
    if (title.length < 3) throw new Error('Pon un título de al menos 3 caracteres.');
    const videoUrl = input.videoUrl?.trim() || null;
    if (!input.body.trim() && !input.coverImageUrl && !videoUrl) {
      throw new Error('Escribe un texto o elige una portada.');
    }
    const { data, error } = await getSupabase().rpc('x_ingest_publish_para_ti', {
      p_draft_id: input.draftId,
      p_title: title,
      p_body: input.body.trim(),
      p_cover_image_url: input.coverImageUrl,
      p_cover_image_credit: input.coverImageCredit.trim() || null,
      p_gallery_image_urls:
        input.coverImageUrl && !videoUrl ? input.galleryImageUrls.slice(0, 3) : [],
      p_video_url: videoUrl,
      p_video_poster_url: videoUrl ? input.videoPosterUrl?.trim() || null : null,
    });
    if (error) {
      if (/x_ingest_publish_para_ti|function .* does not exist|schema cache/i.test(error.message)) {
        throw new Error('Falta ejecutar supabase/x_ingest_source.sql en Supabase.');
      }
      throw error;
    }
    return String(data ?? '');
  }

  async discardDraft(draftId: string): Promise<void> {
    const { error } = await getSupabase().rpc('x_ingest_discard_draft', {
      p_draft_id: draftId,
    });
    if (error) throw error;
  }

  unusedBoards(
    boards: HermandadTopicOption[],
    accounts: XIngestAccount[],
  ): HermandadTopicOption[] {
    const taken = new Set(accounts.map((a) => a.topicId));
    return boards.filter((b) => !taken.has(b.id));
  }
}

function firstMediaUrl(media: Array<Record<string, string>>): string | null {
  for (const item of media) {
    if ((item['type'] === 'photo' || item['type'] === 'image') && item['url']) {
      return item['url'];
    }
  }
  for (const item of media) {
    if (item['previewUrl'] || item['url']) return item['previewUrl'] || item['url'];
  }
  return null;
}
