import { Injectable } from '@angular/core';
import { getSupabase } from '../supabase.client';

/** Claves de app_config que lee la app móvil (AppUpdateGate). */
export const APP_VERSION_KEYS = {
  latest: 'app_latest_version',
  min: 'app_min_version',
  iosUrl: 'app_store_url_ios',
  androidUrl: 'app_store_url_android',
} as const;

export type AppVersionKey = (typeof APP_VERSION_KEYS)[keyof typeof APP_VERSION_KEYS];

export interface AppVersionConfig {
  latest: string;
  min: string;
  iosUrl: string;
  androidUrl: string;
  /** Cuándo se cambió cada clave por última vez (ISO) o null. */
  updatedAt: Partial<Record<AppVersionKey, string | null>>;
}

/** «1.0.2» o «1.0.2+48». Vacío = sin aviso. */
export const APP_VERSION_PATTERN = /^\d+(\.\d+){0,2}(\+\d+)?$/;

/** a < b (mismo criterio que la app: el build solo cuenta si viene en b). */
export function versionIsBelow(a: string, b: string): boolean {
  const parse = (raw: string) => {
    const [semver, build] = raw.trim().split('+');
    const parts = semver.split('.').map((p) => Number(p));
    while (parts.length < 3) parts.push(0);
    return { parts, build: build === undefined ? null : Number(build) };
  };
  if (!APP_VERSION_PATTERN.test(a.trim()) || !APP_VERSION_PATTERN.test(b.trim())) return false;
  const x = parse(a);
  const y = parse(b);
  for (let i = 0; i < 3; i++) {
    if (x.parts[i] !== y.parts[i]) return x.parts[i] < y.parts[i];
  }
  if (y.build === null || x.build === null) return false;
  return x.build < y.build;
}

@Injectable({ providedIn: 'root' })
export class AppVersionService {
  async get(): Promise<AppVersionConfig> {
    const keys = Object.values(APP_VERSION_KEYS);
    const { data, error } = await getSupabase()
      .from('app_config')
      .select('key, value, updated_at')
      .in('key', keys);
    if (error) throw error;

    const value = (key: AppVersionKey) =>
      String(data?.find((row) => row['key'] === key)?.['value'] ?? '').trim();
    const updatedAt: AppVersionConfig['updatedAt'] = {};
    for (const key of keys) {
      const row = data?.find((r) => r['key'] === key);
      updatedAt[key] = row ? String(row['updated_at'] ?? '') || null : null;
    }
    return {
      latest: value(APP_VERSION_KEYS.latest),
      min: value(APP_VERSION_KEYS.min),
      iosUrl: value(APP_VERSION_KEYS.iosUrl),
      androidUrl: value(APP_VERSION_KEYS.androidUrl),
      updatedAt,
    };
  }

  async set(key: AppVersionKey, value: string): Promise<void> {
    const clean = value.trim();
    if (
      (key === APP_VERSION_KEYS.latest || key === APP_VERSION_KEYS.min) &&
      clean &&
      !APP_VERSION_PATTERN.test(clean)
    ) {
      throw new Error('Escribe la versión así: 1.0.2 (o 1.0.2+48).');
    }
    if (
      (key === APP_VERSION_KEYS.iosUrl || key === APP_VERSION_KEYS.androidUrl) &&
      clean &&
      !/^https:\/\//i.test(clean)
    ) {
      throw new Error('El enlace debe empezar por https://');
    }
    const { error } = await getSupabase().from('app_config').upsert({
      key,
      value: clean,
      updated_at: new Date().toISOString(),
    });
    if (error) throw error;
  }
}
