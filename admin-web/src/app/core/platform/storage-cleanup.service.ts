import { Injectable } from '@angular/core';
import { getSupabase } from '../supabase.client';

export type CleanupKind = 'events' | 'news' | 'para_ti' | 'topics';
export type CleanupMode = 'strip' | 'delete' | 'close';

export interface OrphanFile {
  bucket: string;
  name: string;
  bytes: number;
  createdAt: string;
  url: string;
}

export interface OrphanScan {
  count: number;
  bytes: number;
  minAgeDays: number;
  items: OrphanFile[];
}

export interface CleanupCandidate {
  id: string;
  title: string;
  happenedAt: string;
  detail: string;
  imageBytes: number;
  imageCount: number;
  /** Si no se puede tocar desde aquí (p. ej. vídeo subido), el motivo. */
  blockedReason: string | null;
}

export interface CleanupResult {
  affected: number;
  deleted: number;
  bytes: number;
  errors: string[];
  skipped?: number;
}

async function describeFunctionError(error: unknown): Promise<string> {
  const fallback = error instanceof Error ? error.message : 'No se pudo completar';
  const response = (error as { context?: unknown })?.context;
  if (!(response instanceof Response)) {
    return /failed to send/i.test(fallback)
      ? 'No se pudo contactar con la función storage-cleanup (¿está desplegada?).'
      : fallback;
  }
  let detail = '';
  try {
    const body = await response.clone().json();
    detail = String(body?.message ?? body?.error ?? '');
  } catch {
    detail = (await response.text().catch(() => '')).slice(0, 300);
  }
  return `Error ${response.status}${detail ? `: ${detail}` : ''}`;
}

@Injectable({ providedIn: 'root' })
export class StorageCleanupService {
  private async call<T>(body: Record<string, unknown>): Promise<T> {
    const { data, error } = await getSupabase().functions.invoke('storage-cleanup', { body });
    if (error) throw new Error(await describeFunctionError(error));
    if (data && typeof data === 'object' && 'error' in data && data.error) {
      throw new Error(String(data.error));
    }
    return data as T;
  }

  scanOrphans(minAgeDays = 7): Promise<OrphanScan> {
    return this.call<OrphanScan>({ action: 'orphans_scan', minAgeDays });
  }

  async deleteOrphans(items: OrphanFile[], minAgeDays = 7): Promise<CleanupResult> {
    const res = await this.call<Partial<CleanupResult>>({
      action: 'orphans_delete',
      minAgeDays,
      items: items.map((i) => ({ bucket: i.bucket, name: i.name })),
    });
    return {
      affected: 0,
      deleted: Number(res.deleted) || 0,
      bytes: Number(res.bytes) || 0,
      errors: res.errors ?? [],
      skipped: Number(res.skipped) || 0,
    };
  }

  async candidates(kind: CleanupKind, months: number): Promise<CleanupCandidate[]> {
    const res = await this.call<{ items: Array<Record<string, unknown>> }>({
      action: 'content_candidates',
      kind,
      months,
    });
    return (res.items ?? []).map((row) => ({
      id: String(row['id'] ?? ''),
      title: String(row['title'] ?? ''),
      happenedAt: String(row['happened_at'] ?? ''),
      detail: String(row['detail'] ?? ''),
      imageBytes: Number(row['image_bytes']) || 0,
      imageCount: Number(row['image_count']) || 0,
      blockedReason: row['blocked_reason'] ? String(row['blocked_reason']) : null,
    }));
  }

  async apply(kind: CleanupKind, mode: CleanupMode, ids: string[]): Promise<CleanupResult> {
    const res = await this.call<Partial<CleanupResult>>({
      action: 'content_apply',
      kind,
      mode,
      ids,
    });
    return {
      affected: Number(res.affected) || 0,
      deleted: Number(res.deleted) || 0,
      bytes: Number(res.bytes) || 0,
      errors: res.errors ?? [],
    };
  }
}
