import { DatePipe } from '@angular/common';
import { Component, OnInit, inject, signal } from '@angular/core';
import { PlatformUsage, PlatformUsageService } from '../../core/platform/platform-usage.service';
import { StorageCleanupComponent } from './storage-cleanup.component';

@Component({
  selector: 'app-platform-usage',
  standalone: true,
  imports: [DatePipe, StorageCleanupComponent],
  templateUrl: './platform-usage.component.html',
  styleUrl: './platform-usage.component.scss',
})
export class PlatformUsagePageComponent implements OnInit {
  private readonly api = inject(PlatformUsageService);
  readonly usage = signal<PlatformUsage | null>(null);
  readonly loading = signal(true);
  readonly error = signal<string | null>(null);
  ngOnInit(): void { void this.refresh(); }
  async refresh(): Promise<void> { this.loading.set(true); this.error.set(null); try { this.usage.set(await this.api.get()); } catch (e) { this.error.set(e instanceof Error ? e.message : 'No se pudo leer el consumo'); } finally { this.loading.set(false); } }
  percent(used: number, limit: number): number { return limit ? Math.min(100, Math.round((used / limit) * 100)) : 0; }
  level(used: number, limit: number): 'normal' | 'warning' | 'danger' | 'critical' {
    const value = this.percent(used, limit);
    if (value >= 95) return 'critical';
    if (value >= 85) return 'danger';
    if (value >= 70) return 'warning';
    return 'normal';
  }
  bytes(value: number): string { return value >= 1024 ** 3 ? `${(value / 1024 ** 3).toFixed(2)} GB` : `${(value / 1024 ** 2).toFixed(1)} MB`; }
}
