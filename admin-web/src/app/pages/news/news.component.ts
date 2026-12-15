import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { DomSanitizer, SafeHtml } from '@angular/platform-browser';
import { FormsModule } from '@angular/forms';
import {
  NOTICIAS_RELATED_OPTIONS,
  NewsPlacement,
  NewsTopic,
  ScheduledNews,
} from '../../core/news/news.models';
import { NewsService } from '../../core/news/news.service';
import { OrganizerLogo } from '../../core/events/events.models';
import { EventsService, matchOrganizerLogo } from '../../core/events/events.service';
import { ParsedNews, buildNewsPrompt, parseNewsList } from './news-import';
import { normalizeText } from '../events/event-import.parser';
import { formatDateTime } from '../../core/utils/date';
import {
  MdWrapKind,
  forumMarkdownToSafeHtml,
  wrapMarkdownSelection,
} from '../../shared/forum-markdown';

type NewsTab = 'compose' | 'published' | 'scheduled';

@Component({
  selector: 'app-news-page',
  standalone: true,
  imports: [FormsModule],
  templateUrl: './news.component.html',
  styleUrl: './news.component.scss',
})
export class NewsPageComponent implements OnInit {
  private readonly api = inject(NewsService);
  private readonly eventsApi = inject(EventsService);
  private readonly sanitizer = inject(DomSanitizer);

  readonly tab = signal<NewsTab>('compose');
  readonly published = signal<NewsTopic[]>([]);
  readonly scheduled = signal<ScheduledNews[]>([]);
  readonly loading = signal(true);
  readonly busy = signal(false);
  readonly uploading = signal(false);
  readonly error = signal<string | null>(null);
  readonly ok = signal<string | null>(null);
  readonly showPreview = signal(true);
  /** Fuerza recálculo de la vista previa al editar. */
  readonly previewTick = signal(0);

  readonly relatedOptions = NOTICIAS_RELATED_OPTIONS;
  unifyA = '';
  unifyB = '';
  readonly dateTime = formatDateTime;
  readonly canManage = computed(() => this.api.canManageNoticias());

  readonly previewHtml = computed<SafeHtml>(() => {
    this.previewTick();
    return this.sanitizer.bypassSecurityTrustHtml(
      forumMarkdownToSafeHtml(this.body),
    );
  });

  readonly previewRelated = computed(() => {
    this.previewTick();
    return this.api.relatedLabel(this.relatedForumId || null);
  });

  // ── Redactar con ChatGPT ────────────────────────────────────────────────
  readonly showAi = signal(false);
  readonly aiCopyState = signal<'idle' | 'copied' | 'manual'>('idle');
  readonly aiManualPrompt = signal('');
  readonly aiNote = signal<string | null>(null);
  aiText = '';
  /** Noticias que devolvió ChatGPT, para ir publicándolas una a una. */
  readonly aiQueue = signal<ParsedNews[]>([]);
  /** Índice de la noticia cargada ahora en el formulario (-1 = ninguna). */
  readonly aiCurrent = signal(-1);
  /** Índices ya publicadas o programadas. */
  readonly aiDone = signal<Set<number>>(new Set());
  /** Índices descartadas. */
  readonly aiSkipped = signal<Set<number>>(new Set());

  // ── Escudo de hermandad como portada ────────────────────────────────────
  /** Escudos de la biblioteca (tablones y organizadores con logo). */
  readonly crests = signal<OrganizerLogo[]>([]);
  readonly crestPickerOpen = signal(false);
  /** Escudo sugerido por la hermandad que detectó ChatGPT. */
  readonly suggestedCrest = signal<OrganizerLogo | null>(null);
  crestQuery = '';
  private crestsLoad: Promise<void> | null = null;

  title = '';
  body = '';
  /** Dónde sale: canal Noticias o solo «Para ti» de Comunidad. */
  placement: NewsPlacement = 'noticias';
  relatedForumId = '';
  coverImageUrl = '';
  scheduleMode = false;
  scheduledLocal = '';
  /** Si edita una publicada. */
  editingTopicId: string | null = null;
  /** La publicada que se edita es de «Para ti». */
  editingIsEditorial = false;
  /** Si edita una programada. */
  editingScheduledId: string | null = null;

  ngOnInit(): void {
    void this.reload();
  }

  isEditing(): boolean {
    return !!(this.editingTopicId || this.editingScheduledId);
  }

  setTab(tab: NewsTab): void {
    this.tab.set(tab);
    this.error.set(null);
    this.ok.set(null);
  }

  onBodyInput(): void {
    this.previewTick.update((n) => n + 1);
  }

  onTitleInput(): void {
    this.previewTick.update((n) => n + 1);
  }

  onMetaChange(): void {
    this.previewTick.update((n) => n + 1);
  }

  applyFormat(kind: MdWrapKind, textarea: HTMLTextAreaElement): void {
    const start = textarea.selectionStart;
    const end = textarea.selectionEnd;
    const next = wrapMarkdownSelection(this.body, start, end, kind);
    this.body = next.text;
    this.previewTick.update((n) => n + 1);
    queueMicrotask(() => {
      textarea.focus();
      textarea.setSelectionRange(next.selectionStart, next.selectionEnd);
    });
  }

  setPlacement(value: NewsPlacement): void {
    if (this.editingTopicId || this.editingScheduledId) return;
    this.placement = value;
    // «Para ti» publica al momento: no se programa ni lleva etiqueta.
    if (value === 'para_ti') this.scheduleMode = false;
    this.previewTick.update((n) => n + 1);
  }

  togglePreview(): void {
    this.showPreview.update((v) => !v);
  }

  async reload(): Promise<void> {
    this.loading.set(true);
    this.error.set(null);
    try {
      const [published, scheduled] = await Promise.all([
        this.api.listPublished(),
        this.api.listScheduled(),
      ]);
      this.published.set(published);
      this.scheduled.set(scheduled);
    } catch (err) {
      this.error.set(this.errMsg(err, 'No se pudieron cargar las noticias'));
    } finally {
      this.loading.set(false);
    }
  }

  async onCoverSelected(event: Event): Promise<void> {
    const input = event.target as HTMLInputElement;
    const file = input.files?.[0];
    if (!file) return;
    this.uploading.set(true);
    this.error.set(null);
    try {
      this.coverImageUrl = await this.api.uploadCover(file);
      this.previewTick.update((n) => n + 1);
    } catch (err) {
      this.error.set(this.errMsg(err, 'No se pudo subir la portada'));
    } finally {
      this.uploading.set(false);
      input.value = '';
    }
  }

  clearCover(): void {
    this.coverImageUrl = '';
    this.previewTick.update((n) => n + 1);
  }

  // ── Redactar con ChatGPT ────────────────────────────────────────────────

  toggleAi(): void {
    this.showAi.update((v) => !v);
    if (this.showAi()) void this.loadCrests();
  }

  async copyNewsPrompt(): Promise<void> {
    let names: string[] = [];
    try {
      names = (await this.eventsApi.listHermandadBoards()).map((b) => b.name);
    } catch {
      // Sin lista también vale: solo se pierde el nombre exacto de la hermandad.
    }
    const prompt = buildNewsPrompt(names);
    try {
      await navigator.clipboard.writeText(prompt);
      this.aiManualPrompt.set('');
      this.aiCopyState.set('copied');
      setTimeout(() => this.aiCopyState.set('idle'), 4000);
    } catch {
      this.aiManualPrompt.set(prompt);
      this.aiCopyState.set('manual');
    }
  }

  async applyAi(): Promise<void> {
    this.error.set(null);
    this.aiNote.set(null);
    const list = parseNewsList(this.aiText);
    if (!list.length) {
      this.error.set('Pega primero la respuesta de ChatGPT.');
      return;
    }
    if (
      (this.title.trim() || this.body.trim()) &&
      !confirm('¿Sustituir el título y el cuerpo que ya has escrito por los de ChatGPT?')
    ) {
      return;
    }
    this.aiQueue.set(list);
    this.aiDone.set(new Set());
    this.aiSkipped.set(new Set());
    this.aiText = '';
    await this.loadQueued(0);
  }

  /** Rellena el formulario con la noticia `index` de la lista de ChatGPT. */
  async loadQueued(index: number): Promise<void> {
    const news = this.aiQueue()[index];
    if (!news) return;
    if (this.isEditing()) this.resetForm();
    this.title = news.title.slice(0, 160);
    this.body = news.body;
    this.relatedForumId = news.relatedForumId || '';
    this.coverImageUrl = '';
    this.aiCurrent.set(index);
    await this.loadCrests();
    const crest = news.hermandad ? matchOrganizerLogo(news.hermandad, this.crests()) : null;
    this.suggestedCrest.set(crest);
    const total = this.aiQueue().length;
    const notes: string[] = [
      total > 1
        ? `Noticia ${index + 1} de ${total} cargada: revísala y publícala; después se cargará la siguiente.`
        : 'Noticia rellenada: revísala antes de publicar.',
    ];
    if (news.hermandad && !crest) notes.push(`No hay escudo en la biblioteca para «${news.hermandad}».`);
    this.aiNote.set(notes.join(' '));
    this.tab.set('compose');
    this.previewTick.update((n) => n + 1);
  }

  /** Siguiente noticia de la lista que no se ha publicado ni descartado. */
  private nextQueuedIndex(after: number): number {
    const queue = this.aiQueue();
    const done = this.aiDone();
    const skipped = this.aiSkipped();
    for (let k = 1; k <= queue.length; k++) {
      const i = (after + k) % queue.length;
      if (!done.has(i) && !skipped.has(i)) return i;
    }
    return -1;
  }

  skipQueued(): void {
    const current = this.aiCurrent();
    if (current < 0) return;
    this.aiSkipped.update((set) => new Set(set).add(current));
    const next = this.nextQueuedIndex(current);
    if (next >= 0) {
      void this.loadQueued(next);
    } else {
      this.resetForm();
      this.aiCurrent.set(-1);
    }
  }

  clearQueue(): void {
    this.aiQueue.set([]);
    this.aiCurrent.set(-1);
    this.aiDone.set(new Set());
    this.aiSkipped.set(new Set());
    this.aiNote.set(null);
  }

  queueState(i: number): 'done' | 'skipped' | 'current' | 'pending' {
    if (this.aiDone().has(i)) return 'done';
    if (this.aiSkipped().has(i)) return 'skipped';
    if (this.aiCurrent() === i) return 'current';
    return 'pending';
  }

  // ── Escudo como portada ─────────────────────────────────────────────────

  private loadCrests(): Promise<void> {
    this.crestsLoad ??= this.eventsApi
      .searchOrganizerLogos('', 1000)
      .then((list) =>
        this.crests.set(
          list
            .filter((l) => !!l.logoUrl)
            .sort((a, b) => a.displayLabel.localeCompare(b.displayLabel, 'es')),
        ),
      )
      .catch(() => this.crests.set([]));
    return this.crestsLoad;
  }

  toggleCrestPicker(): void {
    this.crestPickerOpen.update((v) => !v);
    if (this.crestPickerOpen()) void this.loadCrests();
  }

  filteredCrests(): OrganizerLogo[] {
    const q = normalizeText(this.crestQuery);
    const list = q
      ? this.crests().filter((c) => normalizeText(c.displayLabel).includes(q))
      : this.crests();
    return list.slice(0, 24);
  }

  useCrest(crest: OrganizerLogo): void {
    this.coverImageUrl = crest.logoUrl;
    this.crestPickerOpen.set(false);
    this.crestQuery = '';
    this.previewTick.update((n) => n + 1);
  }

  async submit(): Promise<void> {
    if (!this.canManage()) return;
    this.busy.set(true);
    this.error.set(null);
    this.ok.set(null);
    try {
      const payload = {
        title: this.title,
        body: this.body,
        relatedForumId: this.relatedForumId || null,
        coverImageUrl: this.coverImageUrl || null,
        scheduledAt: this.scheduleMode
          ? this.toIsoFromLocal(this.scheduledLocal)
          : null,
      };

      if (this.editingTopicId) {
        await this.api.updatePublished(this.editingTopicId, payload, this.editingIsEditorial);
        this.ok.set(this.editingIsEditorial ? 'Publicación de Para ti actualizada.' : 'Noticia actualizada.');
        this.tab.set('published');
      } else if (this.placement === 'para_ti') {
        const topic = await this.api.publishEditorial(payload);
        this.ok.set(
          topic.status === 'published'
            ? 'Publicada en Para ti.'
            : 'Enviada a revisión: saldrá en Para ti cuando se apruebe.',
        );
        this.tab.set('published');
      } else if (this.editingScheduledId) {
        await this.api.updateScheduled(this.editingScheduledId, {
          ...payload,
          scheduledAt: this.toIsoFromLocal(this.scheduledLocal),
        });
        this.ok.set('Programación actualizada.');
        this.tab.set('scheduled');
      } else if (this.scheduleMode) {
        await this.api.schedule(payload);
        this.ok.set('Noticia programada.');
        this.tab.set('scheduled');
      } else {
        const topic = await this.api.publishNow(payload);
        this.ok.set(
          topic.status === 'published'
            ? 'Noticia publicada.'
            : 'Noticia enviada a revisión (pendiente de aprobación).',
        );
        this.tab.set('published');
      }
      const fromQueue = !this.editingTopicId && !this.editingScheduledId ? this.aiCurrent() : -1;
      this.resetForm();
      await this.reload();
      if (fromQueue >= 0) {
        this.aiDone.update((set) => new Set(set).add(fromQueue));
        const next = this.nextQueuedIndex(fromQueue);
        if (next >= 0) {
          const saved = this.ok();
          await this.loadQueued(next);
          this.ok.set(`${saved ?? 'Guardada.'} Cargada la siguiente de la lista.`);
        } else {
          this.aiCurrent.set(-1);
          this.ok.set(`${this.ok() ?? 'Guardada.'} Ya has terminado la lista de ChatGPT.`);
        }
      }
    } catch (err) {
      this.error.set(this.errMsg(err, 'No se pudo guardar la noticia'));
    } finally {
      this.busy.set(false);
    }
  }

  startEditPublished(item: NewsTopic): void {
    this.editingTopicId = item.id;
    this.editingIsEditorial = item.isEditorial;
    this.placement = item.isEditorial ? 'para_ti' : 'noticias';
    this.editingScheduledId = null;
    this.title = item.title;
    this.body = item.body;
    this.relatedForumId = item.relatedForumId ?? '';
    this.coverImageUrl = item.coverImageUrl ?? '';
    this.scheduleMode = false;
    this.scheduledLocal = '';
    this.tab.set('compose');
    this.error.set(null);
    this.ok.set(null);
    this.previewTick.update((n) => n + 1);
  }

  startEditScheduled(item: ScheduledNews): void {
    if (item.status !== 'scheduled') return;
    this.editingScheduledId = item.id;
    this.editingIsEditorial = false;
    this.placement = 'noticias';
    this.editingTopicId = null;
    this.title = item.title;
    this.body = item.body;
    this.relatedForumId = item.relatedForumId ?? '';
    this.coverImageUrl = item.coverImageUrl ?? '';
    this.scheduleMode = true;
    this.scheduledLocal = this.toLocalInput(item.scheduledAt);
    this.tab.set('compose');
    this.error.set(null);
    this.ok.set(null);
    this.previewTick.update((n) => n + 1);
  }

  cancelEdit(): void {
    this.resetForm();
    this.ok.set(null);
    this.error.set(null);
  }

  publishedForUnify(): NewsTopic[] {
    // Solo se unen noticias del canal, no las de «Para ti».
    return this.published().filter((item) => item.status === 'published' && !item.isEditorial);
  }

  async unifySelected(): Promise<void> {
    if (!this.unifyA || !this.unifyB || this.unifyA === this.unifyB) {
      this.error.set('Elige dos noticias distintas.');
      return;
    }
    this.busy.set(true);
    this.error.set(null);
    this.ok.set(null);
    try {
      await this.api.unifyNoticias(this.unifyA, this.unifyB);
      this.unifyA = '';
      this.unifyB = '';
      this.ok.set('Noticias unidas en un carrusel. En la app se pasa con el dedo.');
      await this.reload();
    } catch (err) {
      this.error.set(
        this.errMsg(err, 'No se pudo unir. ¿Ejecutaste news_publishers.sql?'),
      );
    } finally {
      this.busy.set(false);
    }
  }

  async splitPublished(item: NewsTopic): Promise<void> {
    if (!confirm(`¿Separar «${item.title}» del carrusel?`)) return;
    this.busy.set(true);
    this.error.set(null);
    try {
      await this.api.splitNoticia(item.id);
      this.ok.set('Noticia separada. Vuelve a ser una ficha propia.');
      await this.reload();
    } catch (err) {
      this.error.set(this.errMsg(err, 'No se pudo separar'));
    } finally {
      this.busy.set(false);
    }
  }

  async deletePublished(item: NewsTopic): Promise<void> {
    if (
      !confirm(
        `¿Eliminar definitivamente «${item.title}» y todas sus respuestas?`,
      )
    ) {
      return;
    }
    this.busy.set(true);
    this.error.set(null);
    try {
      await this.api.deletePublished(item.id, item.isEditorial);
      if (this.editingTopicId === item.id) this.resetForm();
      this.ok.set('Noticia eliminada.');
      await this.reload();
    } catch (err) {
      this.error.set(this.errMsg(err, 'No se pudo eliminar'));
    } finally {
      this.busy.set(false);
    }
  }

  async cancelScheduled(item: ScheduledNews): Promise<void> {
    if (item.status !== 'scheduled') return;
    if (!confirm(`¿Cancelar la programación de «${item.title}»?`)) return;
    this.busy.set(true);
    try {
      await this.api.cancelScheduled(item.id);
      await this.reload();
    } catch (err) {
      this.error.set(this.errMsg(err, 'No se pudo cancelar'));
    } finally {
      this.busy.set(false);
    }
  }

  async deleteScheduled(item: ScheduledNews): Promise<void> {
    if (!confirm(`¿Eliminar «${item.title}» de la cola?`)) return;
    this.busy.set(true);
    try {
      await this.api.deleteScheduled(item.id);
      await this.reload();
    } catch (err) {
      this.error.set(this.errMsg(err, 'No se pudo eliminar'));
    } finally {
      this.busy.set(false);
    }
  }

  async publishDue(): Promise<void> {
    this.busy.set(true);
    this.error.set(null);
    try {
      const n = await this.api.publishDueNow();
      this.ok.set(
        n > 0
          ? `Se publicaron ${n} noticia${n === 1 ? '' : 's'} programada${n === 1 ? '' : 's'}.`
          : 'No hay noticias pendientes de publicar ahora.',
      );
      await this.reload();
    } catch (err) {
      this.error.set(this.errMsg(err, 'No se pudo ejecutar la publicación'));
    } finally {
      this.busy.set(false);
    }
  }

  relatedLabel(id: string | null): string {
    return this.api.relatedLabel(id);
  }

  statusLabel(status: string): string {
    switch (status) {
      case 'published':
        return 'Publicada';
      case 'pending':
        return 'Pendiente';
      case 'rejected':
        return 'Rechazada';
      case 'scheduled':
        return 'Programada';
      case 'cancelled':
        return 'Cancelada';
      default:
        return status;
    }
  }

  private resetForm(): void {
    this.title = '';
    this.body = '';
    this.relatedForumId = '';
    this.coverImageUrl = '';
    this.scheduleMode = false;
    this.scheduledLocal = '';
    this.editingTopicId = null;
    this.editingScheduledId = null;
    this.editingIsEditorial = false;
    // Se mantiene el destino elegido para la siguiente (útil al ir por la lista de ChatGPT).
    this.suggestedCrest.set(null);
    this.aiNote.set(null);
    this.previewTick.update((n) => n + 1);
  }

  private toLocalInput(iso: string): string {
    const d = new Date(iso);
    if (Number.isNaN(d.getTime())) return '';
    const pad = (n: number) => String(n).padStart(2, '0');
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
  }

  private toIsoFromLocal(value: string): string {
    const trimmed = value.trim();
    if (!trimmed) return '';
    const d = new Date(trimmed);
    if (Number.isNaN(d.getTime())) return trimmed;
    return d.toISOString();
  }

  private errMsg(err: unknown, fallback: string): string {
    if (err instanceof Error && err.message) return err.message;
    if (
      err &&
      typeof err === 'object' &&
      'message' in err &&
      typeof (err as { message: unknown }).message === 'string' &&
      (err as { message: string }).message
    ) {
      return (err as { message: string }).message;
    }
    return fallback;
  }
}
