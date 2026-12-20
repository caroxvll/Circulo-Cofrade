import { DatePipe } from '@angular/common';
import { Component, computed, inject, output, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import {
  CleanupCandidate,
  CleanupKind,
  CleanupMode,
  OrphanFile,
  StorageCleanupService,
} from '../../core/platform/storage-cleanup.service';

type Tab = 'orphans' | 'content' | 'topics';
type ContentKind = Exclude<CleanupKind, 'topics'>;

/** Diálogo de confirmación propio (en vez de confirm()/prompt() del navegador). */
interface ConfirmDialog {
  tone: 'danger' | 'warn' | 'neutral';
  title: string;
  message: string;
  /** Qué pasa exactamente, en frases cortas. */
  points: string[];
  /** Primeros elementos afectados, para ver qué se toca. */
  preview: Array<{ label: string; meta: string }>;
  more: number;
  /** «Se liberan 31 MB». */
  totals: string | null;
  confirmLabel: string;
  /** Palabra a escribir para activar el botón (borrados definitivos). */
  requireWord: string | null;
}

const PREVIEW_MAX = 6;

const KIND_LABELS: Record<ContentKind, { label: string; noun: string; when: string }> = {
  events: { label: 'Eventos terminados', noun: 'eventos', when: 'Terminó' },
  news: { label: 'Noticias', noun: 'noticias', when: 'Publicada' },
  para_ti: { label: 'Publicaciones de Para ti', noun: 'publicaciones', when: 'Publicada' },
};

/** Consumo · «Liberar espacio»: huérfanos, contenido antiguo y temas sin actividad. */
@Component({
  selector: 'app-storage-cleanup',
  standalone: true,
  imports: [FormsModule, DatePipe],
  templateUrl: './storage-cleanup.component.html',
  styleUrl: './storage-cleanup.component.scss',
})
export class StorageCleanupComponent {
  private readonly api = inject(StorageCleanupService);

  /** Avisa a Consumo para que recalcule las cuotas. */
  readonly changed = output<void>();

  readonly tab = signal<Tab>('orphans');
  readonly busy = signal(false);
  readonly error = signal<string | null>(null);
  readonly notice = signal<string | null>(null);

  readonly dialog = signal<ConfirmDialog | null>(null);
  readonly typed = signal('');
  readonly canConfirm = computed(() => {
    const d = this.dialog();
    if (!d) return false;
    if (!d.requireWord) return true;
    return this.typed().trim().toUpperCase() === d.requireWord;
  });
  private resolveDialog: ((ok: boolean) => void) | null = null;

  readonly kindOptions = Object.entries(KIND_LABELS).map(([value, v]) => ({
    value: value as ContentKind,
    label: v.label,
  }));
  readonly monthOptions = [3, 6, 12, 18, 24, 36];

  // ── Huérfanos ───────────────────────────────────────────────────────────
  readonly orphans = signal<OrphanFile[] | null>(null);
  readonly orphanSelected = signal<ReadonlySet<string>>(new Set());
  readonly orphanSelection = computed(() => {
    const sel = this.orphanSelected();
    const items = (this.orphans() ?? []).filter((o) => sel.has(this.orphanKey(o)));
    return { items, bytes: items.reduce((s, o) => s + o.bytes, 0) };
  });

  // ── Contenido antiguo ───────────────────────────────────────────────────
  readonly kind = signal<ContentKind>('events');
  readonly months = signal(12);
  readonly candidates = signal<CleanupCandidate[] | null>(null);
  readonly selected = signal<ReadonlySet<string>>(new Set());
  readonly selection = computed(() => {
    const sel = this.selected();
    const items = (this.candidates() ?? []).filter((c) => sel.has(c.id) && !c.blockedReason);
    return {
      items,
      bytes: items.reduce((s, c) => s + c.imageBytes, 0),
      withImages: items.filter((c) => c.imageCount > 0).length,
    };
  });

  // ── Temas sin actividad ─────────────────────────────────────────────────
  readonly topicMonths = signal(6);
  readonly topics = signal<CleanupCandidate[] | null>(null);
  readonly topicSelected = signal<ReadonlySet<string>>(new Set());

  setTab(tab: Tab): void {
    this.tab.set(tab);
    this.error.set(null);
    this.notice.set(null);
  }

  labels(kind: ContentKind) {
    return KIND_LABELS[kind];
  }

  bytes(value: number): string {
    if (value >= 1024 ** 3) return `${(value / 1024 ** 3).toFixed(2)} GB`;
    if (value >= 1024 ** 2) return `${(value / 1024 ** 2).toFixed(1)} MB`;
    if (value >= 1024) return `${Math.round(value / 1024)} KB`;
    return `${value} B`;
  }

  isImage(name: string): boolean {
    return /\.(jpe?g|png|webp|gif|avif)$/i.test(name);
  }

  orphanKey(o: OrphanFile): string {
    return `${o.bucket}/${o.name}`;
  }

  // ── Huérfanos ───────────────────────────────────────────────────────────

  async scanOrphans(): Promise<void> {
    await this.run(async () => {
      const scan = await this.api.scanOrphans(7);
      this.orphans.set(scan.items);
      this.orphanSelected.set(new Set(scan.items.map((o) => this.orphanKey(o))));
      if (!scan.items.length) this.notice.set('No hay archivos sin uso. Todo limpio.');
    });
  }

  toggleOrphan(o: OrphanFile): void {
    const next = new Set(this.orphanSelected());
    const key = this.orphanKey(o);
    if (next.has(key)) next.delete(key);
    else next.add(key);
    this.orphanSelected.set(next);
  }

  toggleAllOrphans(on: boolean): void {
    this.orphanSelected.set(
      on ? new Set((this.orphans() ?? []).map((o) => this.orphanKey(o))) : new Set(),
    );
  }

  async deleteOrphans(): Promise<void> {
    const { items, bytes } = this.orphanSelection();
    if (!items.length) return;
    const ok = await this.ask({
      tone: 'warn',
      title: `Borrar ${items.length} archivo${items.length === 1 ? '' : 's'} sin uso`,
      message: 'Son imágenes que ya no aparecen en ningún sitio de la app.',
      points: [
        'No se toca ningún evento, noticia, publicación ni perfil.',
        'Antes de borrar se vuelve a comprobar que siguen sin usarse.',
      ],
      preview: items.slice(0, PREVIEW_MAX).map((o) => ({
        label: o.name.split('/').pop() || o.name,
        meta: `${o.bucket} · ${this.bytes(o.bytes)}`,
      })),
      more: Math.max(0, items.length - PREVIEW_MAX),
      totals: `Se liberan ${this.bytes(bytes)}`,
      confirmLabel: `Borrar ${items.length} archivo${items.length === 1 ? '' : 's'}`,
      requireWord: null,
    });
    if (!ok) return;
    await this.run(async () => {
      const res = await this.api.deleteOrphans(items, 7);
      this.notice.set(
        `Borrados ${res.deleted} archivos · ${this.bytes(res.bytes)} liberados.` +
          (res.skipped ? ` ${res.skipped} se saltaron porque ya se usan.` : '') +
          (res.errors.length ? ` Errores: ${res.errors.join(' · ')}` : ''),
      );
      const scan = await this.api.scanOrphans(7);
      this.orphans.set(scan.items);
      this.orphanSelected.set(new Set());
      this.changed.emit();
    });
  }

  // ── Contenido antiguo ───────────────────────────────────────────────────

  async searchContent(): Promise<void> {
    await this.run(async () => {
      const items = await this.api.candidates(this.kind(), this.months());
      this.candidates.set(items);
      // Por defecto nada marcado: borrar es una decisión, no un descuido.
      this.selected.set(new Set());
      if (!items.length) {
        this.notice.set(
          `No hay ${this.labels(this.kind()).noun} de hace más de ${this.months()} meses.`,
        );
      }
    });
  }

  toggle(id: string): void {
    const next = new Set(this.selected());
    if (next.has(id)) next.delete(id);
    else next.add(id);
    this.selected.set(next);
  }

  toggleAll(on: boolean): void {
    this.selected.set(
      on
        ? new Set((this.candidates() ?? []).filter((c) => !c.blockedReason).map((c) => c.id))
        : new Set(),
    );
  }

  async applyContent(mode: Extract<CleanupMode, 'strip' | 'delete'>): Promise<void> {
    const { items, bytes, withImages } = this.selection();
    if (!items.length) return;
    const kind = this.kind();
    const { noun, when } = this.labels(kind);
    const preview = (list: CleanupCandidate[]) =>
      list.slice(0, PREVIEW_MAX).map((c) => ({
        label: c.title,
        meta:
          `${when} ${this.shortDate(c.happenedAt)}` +
          (c.imageCount ? ` · ${c.imageCount} img · ${this.bytes(c.imageBytes)}` : ''),
      }));

    if (mode === 'strip') {
      if (!withImages) {
        this.notice.set('Ninguna de las elegidas tiene imágenes.');
        return;
      }
      const withImg = items.filter((c) => c.imageCount > 0);
      const ok = await this.ask({
        tone: 'warn',
        title: `Quitar las imágenes de ${withImages} ${noun}`,
        message: 'El texto se queda tal cual: solo desaparece la foto.',
        points: [
          kind === 'events'
            ? 'Los eventos siguen en el calendario, sin portada.'
            : 'Siguen publicadas con sus comentarios, sin foto.',
          'Una imagen que se use en otro sitio no se borra de Storage.',
        ],
        preview: preview(withImg),
        more: Math.max(0, withImg.length - PREVIEW_MAX),
        totals: `Se liberan hasta ${this.bytes(bytes)}`,
        confirmLabel: 'Quitar imágenes',
        requireWord: null,
      });
      if (!ok) return;
    } else {
      const ok = await this.ask({
        tone: 'danger',
        title: `Borrar ${items.length} ${noun} para siempre`,
        message: 'Esto no se puede deshacer.',
        points: [
          kind === 'events'
            ? 'Desaparecen del calendario, con su portada.'
            : 'Desaparecen de la app con sus imágenes, comentarios y reacciones.',
          kind === 'events'
            ? 'Las noticias ligadas a esos eventos se quedan, sin el enlace.'
            : 'Los enlaces compartidos a ellas dejarán de funcionar.',
        ],
        preview: preview(items),
        more: Math.max(0, items.length - PREVIEW_MAX),
        totals: bytes ? `Se liberan hasta ${this.bytes(bytes)}` : null,
        confirmLabel: `Borrar ${items.length} ${noun}`,
        requireWord: 'BORRAR',
      });
      if (!ok) return;
    }

    await this.run(async () => {
      const res = await this.api.apply(
        this.kind(),
        mode,
        items.map((c) => c.id),
      );
      this.notice.set(
        (mode === 'strip'
          ? `Imágenes quitadas de ${res.affected} ${noun}.`
          : `Borrados ${res.affected} ${noun}.`) +
          ` ${this.bytes(res.bytes)} liberados de Storage.` +
          (res.errors.length ? ` Errores: ${res.errors.join(' · ')}` : ''),
      );
      this.candidates.set(await this.api.candidates(this.kind(), this.months()));
      this.selected.set(new Set());
      this.changed.emit();
    });
  }

  // ── Temas sin actividad ─────────────────────────────────────────────────

  async searchTopics(): Promise<void> {
    await this.run(async () => {
      const items = await this.api.candidates('topics', this.topicMonths());
      this.topics.set(items);
      this.topicSelected.set(new Set(items.map((t) => t.id)));
      if (!items.length) {
        this.notice.set(`No hay temas abiertos sin actividad desde hace ${this.topicMonths()} meses.`);
      }
    });
  }

  toggleTopic(id: string): void {
    const next = new Set(this.topicSelected());
    if (next.has(id)) next.delete(id);
    else next.add(id);
    this.topicSelected.set(next);
  }

  toggleAllTopics(on: boolean): void {
    this.topicSelected.set(on ? new Set((this.topics() ?? []).map((t) => t.id)) : new Set());
  }

  async closeTopics(): Promise<void> {
    const ids = [...this.topicSelected()];
    if (!ids.length) return;
    const chosen = (this.topics() ?? []).filter((t) => this.topicSelected().has(t.id));
    const ok = await this.ask({
      tone: 'neutral',
      title: `Cerrar ${ids.length} tema${ids.length === 1 ? '' : 's'}`,
      message: 'No se borra nada.',
      points: [
        'Siguen visibles con todos sus mensajes.',
        'Nadie podrá responder en ellos.',
      ],
      preview: chosen.slice(0, PREVIEW_MAX).map((t) => ({
        label: t.title,
        meta: `Último mensaje ${this.shortDate(t.happenedAt)}`,
      })),
      more: Math.max(0, chosen.length - PREVIEW_MAX),
      totals: null,
      confirmLabel: `Cerrar ${ids.length} tema${ids.length === 1 ? '' : 's'}`,
      requireWord: null,
    });
    if (!ok) return;
    await this.run(async () => {
      const res = await this.api.apply('topics', 'close', ids);
      this.notice.set(`Cerrados ${res.affected} temas.`);
      this.topics.set(await this.api.candidates('topics', this.topicMonths()));
      this.topicSelected.set(new Set());
    });
  }

  // ── Diálogo ─────────────────────────────────────────────────────────────

  private ask(dialog: ConfirmDialog): Promise<boolean> {
    this.resolveDialog?.(false);
    this.typed.set('');
    this.dialog.set(dialog);
    return new Promise<boolean>((resolve) => {
      this.resolveDialog = resolve;
    });
  }

  closeDialog(ok: boolean): void {
    if (ok && !this.canConfirm()) return;
    const resolve = this.resolveDialog;
    this.resolveDialog = null;
    this.dialog.set(null);
    this.typed.set('');
    resolve?.(ok);
  }

  private shortDate(iso: string): string {
    const date = new Date(iso);
    if (Number.isNaN(date.getTime())) return '';
    return date.toLocaleDateString('es-ES', { day: 'numeric', month: 'short', year: 'numeric' });
  }

  private async run(task: () => Promise<void>): Promise<void> {
    this.busy.set(true);
    this.error.set(null);
    this.notice.set(null);
    try {
      await task();
    } catch (e) {
      this.error.set(e instanceof Error ? e.message : 'No se pudo completar');
    } finally {
      this.busy.set(false);
    }
  }
}
