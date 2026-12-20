import { DatePipe } from '@angular/common';
import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import {
  APP_VERSION_KEYS,
  APP_VERSION_PATTERN,
  AppVersionConfig,
  AppVersionKey,
  AppVersionService,
  versionIsBelow,
} from '../../core/platform/app-version.service';

/**
 * Versión de la app: aviso suave («hay versión nueva») y versión mínima
 * (bloquea hasta actualizar). La app móvil lo lee de app_config al abrirse.
 */
@Component({
  selector: 'app-app-version',
  standalone: true,
  imports: [FormsModule, DatePipe],
  templateUrl: './app-version.component.html',
  styleUrl: './app-version.component.scss',
})
export class AppVersionPageComponent implements OnInit {
  private readonly api = inject(AppVersionService);

  readonly keys = APP_VERSION_KEYS;
  readonly loading = signal(true);
  readonly saving = signal<AppVersionKey | null>(null);
  readonly error = signal<string | null>(null);
  readonly notice = signal<string | null>(null);

  /** Lo guardado en Supabase. */
  readonly saved = signal<AppVersionConfig | null>(null);

  // Borradores de los campos.
  readonly latest = signal('');
  readonly min = signal('');
  readonly iosUrl = signal('');
  readonly androidUrl = signal('');

  readonly latestValid = computed(() => this.isValidVersion(this.latest()));
  readonly minValid = computed(() => this.isValidVersion(this.min()));

  /** La mínima no debería ser mayor que la última anunciada. */
  readonly minAboveLatest = computed(() => {
    const s = this.saved();
    if (!s?.min || !s.latest) return false;
    return versionIsBelow(s.latest, s.min);
  });

  readonly status = computed<'none' | 'optional' | 'required'>(() => {
    const s = this.saved();
    if (!s) return 'none';
    if (s.min) return 'required';
    if (s.latest) return 'optional';
    return 'none';
  });

  ngOnInit(): void {
    void this.load();
  }

  async load(): Promise<void> {
    this.loading.set(true);
    this.error.set(null);
    try {
      const config = await this.api.get();
      this.saved.set(config);
      this.latest.set(config.latest);
      this.min.set(config.min);
      this.iosUrl.set(config.iosUrl);
      this.androidUrl.set(config.androidUrl);
    } catch (e) {
      this.error.set(
        this.friendly(e instanceof Error ? e.message : 'No se pudo leer la configuración'),
      );
    } finally {
      this.loading.set(false);
    }
  }

  isValidVersion(value: string): boolean {
    const clean = value.trim();
    return !clean || APP_VERSION_PATTERN.test(clean);
  }

  dirty(key: AppVersionKey): boolean {
    const s = this.saved();
    if (!s) return false;
    return this.draft(key).trim() !== this.savedValue(s, key);
  }

  updatedAt(key: AppVersionKey): string | null {
    return this.saved()?.updatedAt[key] ?? null;
  }

  async save(key: AppVersionKey): Promise<void> {
    const value = this.draft(key).trim();
    if (key === APP_VERSION_KEYS.min && value) {
      const ok = confirm(
        `Esto BLOQUEARÁ la app a quien tenga una versión anterior a ${value}: ` +
          'verá «Actualiza para seguir» y no podrá usarla hasta actualizar.\n\n' +
          '¿Está ya esa versión publicada en la App Store y en Google Play?',
      );
      if (!ok) return;
    }
    if (key === APP_VERSION_KEYS.latest && value) {
      const ok = confirm(
        `Quien tenga una versión anterior a ${value} verá el aviso «Nueva versión disponible».\n\n` +
          '¿Está ya publicada en la App Store y en Google Play?',
      );
      if (!ok) return;
    }
    await this.write(key, value, value ? 'Guardado.' : 'Aviso quitado.');
  }

  async clear(key: AppVersionKey): Promise<void> {
    this.setDraft(key, '');
    await this.write(key, '', 'Aviso quitado.');
  }

  private async write(key: AppVersionKey, value: string, message: string): Promise<void> {
    this.saving.set(key);
    this.error.set(null);
    this.notice.set(null);
    try {
      await this.api.set(key, value);
      await this.load();
      this.notice.set(message);
    } catch (e) {
      this.error.set(this.friendly(e instanceof Error ? e.message : 'No se pudo guardar'));
    } finally {
      this.saving.set(null);
    }
  }

  draft(key: AppVersionKey): string {
    switch (key) {
      case APP_VERSION_KEYS.latest:
        return this.latest();
      case APP_VERSION_KEYS.min:
        return this.min();
      case APP_VERSION_KEYS.iosUrl:
        return this.iosUrl();
      case APP_VERSION_KEYS.androidUrl:
        return this.androidUrl();
    }
  }

  private setDraft(key: AppVersionKey, value: string): void {
    switch (key) {
      case APP_VERSION_KEYS.latest:
        this.latest.set(value);
        break;
      case APP_VERSION_KEYS.min:
        this.min.set(value);
        break;
      case APP_VERSION_KEYS.iosUrl:
        this.iosUrl.set(value);
        break;
      case APP_VERSION_KEYS.androidUrl:
        this.androidUrl.set(value);
        break;
    }
  }

  private savedValue(s: AppVersionConfig, key: AppVersionKey): string {
    switch (key) {
      case APP_VERSION_KEYS.latest:
        return s.latest;
      case APP_VERSION_KEYS.min:
        return s.min;
      case APP_VERSION_KEYS.iosUrl:
        return s.iosUrl;
      case APP_VERSION_KEYS.androidUrl:
        return s.androidUrl;
    }
  }

  private friendly(message: string): string {
    if (/app_config|relation .* does not exist/i.test(message)) {
      return 'Falta la tabla app_config en este proyecto de Supabase.';
    }
    if (/row-level security|permission denied/i.test(message)) {
      return 'Solo un admin puede cambiar la versión de la app.';
    }
    return message;
  }
}
