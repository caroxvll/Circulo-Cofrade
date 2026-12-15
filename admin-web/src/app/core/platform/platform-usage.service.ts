import { Injectable } from '@angular/core';
import { getSupabase } from '../supabase.client';

export interface PlatformUsageBucket { bucket: string; bytes: number; files: number; }
export interface PlatformUsage {
  configured: boolean; databaseBytes: number; storageBytes: number; fileCount: number;
  refreshedAt?: string; message?: string; buckets: PlatformUsageBucket[];
  limits: { databaseBytes: number; storageBytes: number };
}

@Injectable({ providedIn: 'root' })
export class PlatformUsageService {
  async get(): Promise<PlatformUsage> {
    const { data, error } = await getSupabase().functions.invoke('platform-usage');
    if (error) throw error;
    return data as PlatformUsage;
  }
}
