import { Injectable } from '@angular/core';
import { getSupabase } from '../supabase.client';

export interface PlatformUsageBucket { bucket: string; bytes: number; files: number; }
export interface PlatformUsage {
  configured: boolean; databaseBytes: number; storageBytes: number; fileCount: number;
  refreshedAt?: string; message?: string; buckets: PlatformUsageBucket[];
  limits: { databaseBytes: number; storageBytes: number };
}

/** supabase-js solo dice «non-2xx status code»; el motivo real viene en el cuerpo. */
async function describeFunctionError(error: unknown): Promise<string> {
  const fallback = error instanceof Error ? error.message : 'No se pudo leer el consumo';
  const response = (error as { context?: unknown })?.context;
  if (!(response instanceof Response)) {
    return /failed to send/i.test(fallback)
      ? 'No se pudo contactar con la función platform-usage (¿está desplegada?).'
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
export class PlatformUsageService {
  async get(): Promise<PlatformUsage> {
    const { data, error } = await getSupabase().functions.invoke('platform-usage');
    if (error) throw new Error(await describeFunctionError(error));
    return data as PlatformUsage;
  }
}
