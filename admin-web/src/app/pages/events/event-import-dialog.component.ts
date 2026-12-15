import { Component, inject, output, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import {
  CALENDAR_EVENT_TYPES,
  CalendarEventInput,
  CalendarEventStatus,
  CalendarEventType,
  OrganizerLogo,
  allowsDateSpan,
} from '../../core/events/events.models';
import {
  EventsService,
  ExistingEventRef,
  HermandadBoardRef,
  matchHermandadBoard,
  matchOrganizerLogo,
} from '../../core/events/events.service';
import {
  ParsedImportEvent,
  buildChatGptPrompt,
  normalizeText,
  parseEventsText,
} from './event-import.parser';
import { DupCandidate, duplicateLabel, findDuplicate, isSameEvent } from './event-import.duplicates';

type RowState = 'idle' | 'saving' | 'done' | 'error';

interface ImportRow extends ParsedImportEvent {
  key: number;
  include: boolean;
  state: RowState;
  errorMsg: string;
  /** Tablón de hermandad detectado para el organizador actual. */
  board: HermandadBoardRef | null;
  /** Escudo de la biblioteca detectado. */
  logo: OrganizerLogo | null;
  /** Portada elegida en la ficha (subida o el escudo). '' = sin portada propia. */
  coverUrl: string;
  uploadingCover: boolean;
  /** Las fichas repetidas se ven plegadas en una línea hasta que se abren. */
  expanded: boolean;
}

/** Filtro de la lista de revisión. */
export type ImportView = 'all' | 'new' | 'dup' | 'problems' | 'done';

/** Por qué una ficha parece repetida. */
type DuplicateInfo =
  | { kind: 'existing'; event: ExistingEventRef }
  | { kind: 'draft'; index: number };

const MONTH_NAMES = [
  'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
  'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
];

function longDate(iso: string, withYear: boolean): string {
  const [y, m, d] = iso.split('-').map(Number);
  return `${d} de ${MONTH_NAMES[m - 1]}${withYear ? ` de ${y}` : ''}`;
}

const EXAMPLE = `Título: Salutación a Nuestra Señora de la Soledad
Descripción: La Hermandad de los Servitas celebra el acto de salutación…
Hermandad: Los Servitas
Titular: Nuestra Señora de la Soledad
Lugar: Capilla de los Dolores
Fecha: 7 de diciembre de 2026
Hora: Por confirmar

Título: Siguiente evento…
Fecha: 12/12/2026
Hora: 20:30`;

@Component({
  selector: 'app-event-import-dialog',
  standalone: true,
  imports: [FormsModule],
  templateUrl: './event-import-dialog.component.html',
  styleUrl: './event-import-dialog.component.scss',
})
export class EventImportDialogComponent {
  private readonly eventsApi = inject(EventsService);

  readonly closed = output<void>();
  /** Se emite al terminar si se creó al menos un evento. */
  readonly imported = output<number>();

  readonly eventTypes = CALENDAR_EVENT_TYPES;
  readonly example = EXAMPLE;

  readonly step = signal<'paste' | 'review'>('paste');
  readonly rows = signal<ImportRow[]>([]);
  readonly analyzing = signal(false);
  readonly running = signal(false);
  readonly error = signal<string | null>(null);

  rawText = '';
  /** Hora que se usa cuando el texto dice «por confirmar». */
  fallbackTime = '00:00';
  /** Añade «Hora por confirmar.» a la descripción de esos eventos. */
  noteTbdInDescription = true;
  /** Añade el titular a la descripción si no aparece ya en título/descripción. */
  appendTitular = true;
  status: CalendarEventStatus = 'published';
  /** Fichas sin portada: usar el escudo de su hermandad como portada. */
  crestAsCover = false;
  /** Importación masiva: por defecto sin aviso push a los usuarios. */
  notifyPush = false;

  /** Tablones de hermandad (para el prompt, la detección y el selector manual). */
  readonly boards = signal<HermandadBoardRef[]>([]);
  readonly copyState = signal<'idle' | 'copied' | 'manual'>('idle');
  /** Si el navegador no deja copiar, se muestra aquí para copiarlo a mano. */
  readonly manualPrompt = signal('');
  /** Eventos ya en el calendario (publicados o pendientes) en las fechas importadas. */
  readonly existing = signal<ExistingEventRef[]>([]);
  readonly duplicateCheckFailed = signal(false);
  private logos: OrganizerLogo[] = [];
  private catalogLoad: Promise<void> | null = null;
  private nextKey = 1;

  constructor() {
    void this.loadCatalog();
  }

  /** Una sola carga de tablones y escudos para todo el diálogo. */
  private loadCatalog(): Promise<void> {
    this.catalogLoad ??= Promise.all([
      this.eventsApi.listHermandadBoards().catch(() => [] as HermandadBoardRef[]),
      this.eventsApi.searchOrganizerLogos('', 1000).catch(() => [] as OrganizerLogo[]),
    ]).then(([boards, logos]) => {
      this.boards.set([...boards].sort((a, b) => a.name.localeCompare(b.name, 'es')));
      this.logos = logos;
    });
    return this.catalogLoad;
  }

  async copyPrompt(): Promise<void> {
    await this.loadCatalog();
    const prompt = buildChatGptPrompt(this.boards().map((b) => b.name));
    try {
      await navigator.clipboard.writeText(prompt);
      this.manualPrompt.set('');
      this.copyState.set('copied');
      setTimeout(() => this.copyState.set('idle'), 4000);
    } catch {
      this.manualPrompt.set(prompt);
      this.copyState.set('manual');
    }
  }

  // Métodos y no computed: las casillas cambian `row.include` dentro de la fila
  // sin avisar a la señal, y un computed se quedaría con el número viejo.
  selectedCount(): number {
    return this.rows().filter((r) => r.include && r.state !== 'done').length;
  }
  doneCount(): number {
    return this.rows().filter((r) => r.state === 'done').length;
  }
  /** Qué fichas se ven: todas, nuevas, repetidas, con problemas o creadas. */
  readonly view = signal<ImportView>('all');
  uploadingAny(): boolean {
    return this.rows().some((r) => r.uploadingCover);
  }
  finished(): boolean {
    const rows = this.rows();
    return rows.length > 0 && rows.every((r) => !r.include || r.state === 'done');
  }

  close(): void {
    if (this.running()) return;
    if (this.doneCount() > 0) this.imported.emit(this.doneCount());
    this.closed.emit();
  }

  async analyze(): Promise<void> {
    this.error.set(null);
    const parsed = parseEventsText(this.rawText);
    if (!parsed.length) {
      this.error.set(
        'No he encontrado eventos. Pega el JSON que devuelve ChatGPT, o texto en el que cada evento empiece por «Título:» y lleve «Fecha:».',
      );
      return;
    }
    this.analyzing.set(true);
    try {
      await this.loadCatalog();
      const boards = this.boards();
      const logos = this.logos;
      await this.loadExisting(parsed);
      this.rows.set(
        parsed.map((p) => ({
          ...p,
          key: this.nextKey++,
          include: !!p.title && !!p.date,
          state: 'idle' as RowState,
          errorMsg: '',
          board: matchHermandadBoard(p.organizer, boards),
          logo: matchOrganizerLogo(p.organizer, logos),
          coverUrl: '',
          uploadingCover: false,
          expanded: false,
        })),
      );
      // Las fichas que parecen repetidas empiezan desmarcadas.
      const rows = this.rows();
      for (const row of rows) {
        if (row.include && this.duplicateOf(row)) row.include = false;
      }
      this.rows.set([...rows]);
      this.step.set('review');
    } finally {
      this.analyzing.set(false);
    }
  }

  private async loadExisting(parsed: ParsedImportEvent[]): Promise<void> {
    const days = parsed.flatMap((p) => [p.date, p.endDate]).filter(Boolean).sort();
    this.duplicateCheckFailed.set(false);
    if (!days.length) {
      this.existing.set([]);
      return;
    }
    try {
      this.existing.set(
        await this.eventsApi.listEventsForDuplicateCheck(days[0], days[days.length - 1]),
      );
    } catch {
      this.existing.set([]);
      this.duplicateCheckFailed.set(true);
    }
  }

  private candidate(row: ImportRow): DupCandidate {
    return {
      title: row.title,
      eventType: row.eventType,
      organizer: row.organizer,
      hermandadTopicId: row.board?.id ?? null,
      startDay: row.date,
      endDay: row.endDate && row.endDate > row.date ? row.endDate : row.date,
    };
  }

  /** Evento igual ya en el calendario, o ficha anterior igual en esta misma lista. */
  duplicateOf(row: ImportRow): DuplicateInfo | null {
    if (row.state === 'done' || !row.date) return null;
    const cand = this.candidate(row);
    const hit = findDuplicate(cand, this.existing());
    if (hit) return { kind: 'existing', event: hit };
    const rows = this.rows();
    const at = rows.indexOf(row);
    for (let i = 0; i < at; i++) {
      if (isSameEvent(cand, this.candidate(rows[i]))) return { kind: 'draft', index: i };
    }
    return null;
  }

  existingLabel(event: ExistingEventRef): string {
    return duplicateLabel(event);
  }

  // ── Vista de revisión: resumen, filtros y acciones de golpe ────────────

  /** En qué grupo cae cada ficha (una sola vez cada una). */
  category(row: ImportRow): Exclude<ImportView, 'all'> {
    if (row.state === 'done') return 'done';
    if (this.duplicateOf(row)) return 'dup';
    if (row.state === 'error' || (row.include && this.rowProblems(row).length > 0)) return 'problems';
    return 'new';
  }

  counts(): Record<ImportView, number> {
    const out: Record<ImportView, number> = { all: 0, new: 0, dup: 0, problems: 0, done: 0 };
    for (const row of this.rows()) {
      out.all++;
      out[this.category(row)]++;
    }
    return out;
  }

  visibleRows(): ImportRow[] {
    const view = this.view();
    const rows = this.rows();
    return view === 'all' ? rows : rows.filter((r) => this.category(r) === view);
  }

  /** Número fijo de la ficha en la lista completa (no cambia al filtrar). */
  rowNumber(row: ImportRow): number {
    return this.rows().indexOf(row) + 1;
  }

  setView(view: ImportView): void {
    this.view.set(view);
  }

  /** Quita de la lista todas las fichas que ya existen o están repetidas. */
  removeDuplicates(): void {
    const dups = new Set(this.rows().filter((r) => this.category(r) === 'dup'));
    if (!dups.size) return;
    if (!confirm(`¿Quitar de la lista ${dups.size} ficha${dups.size === 1 ? '' : 's'} repetida${dups.size === 1 ? '' : 's'}?`)) {
      return;
    }
    this.rows.update((rows) => rows.filter((r) => !dups.has(r)));
    if (this.view() === 'dup') this.view.set('all');
  }

  /** Marcar una repetida para crearla de todas formas (es otro acto distinto). */
  forceCreate(row: ImportRow): void {
    row.include = true;
    this.rows.update((rows) => [...rows]);
  }

  toggleExpanded(row: ImportRow): void {
    row.expanded = !row.expanded;
    this.rows.update((rows) => [...rows]);
  }

  backToText(): void {
    if (this.running()) return;
    this.step.set('paste');
  }

  onOrganizerChange(row: ImportRow): void {
    row.board = matchHermandadBoard(row.organizer, this.boards());
    row.logo = matchOrganizerLogo(row.organizer, this.logos);
  }

  /** Elegir el tablón a mano cuando no se detecta (o se detecta mal). */
  setBoard(row: ImportRow, boardId: string): void {
    const board = this.boards().find((b) => b.id === boardId) ?? null;
    row.board = board;
    if (board) {
      if (!row.organizer.trim()) row.organizer = board.name;
      row.logo =
        matchOrganizerLogo(row.organizer, this.logos) ?? matchOrganizerLogo(board.name, this.logos);
    }
  }

  setType(row: ImportRow, type: CalendarEventType): void {
    row.eventType = type;
  }

  // ── Portada de cada ficha ───────────────────────────────────────────────

  /** Portada con la que se creará: la de la ficha o, si se pidió, el escudo. */
  coverFor(row: ImportRow): string {
    if (row.coverUrl) return row.coverUrl;
    return this.crestAsCover ? (row.logo?.logoUrl ?? '') : '';
  }

  async onRowCover(row: ImportRow, event: Event): Promise<void> {
    const input = event.target as HTMLInputElement;
    const file = input.files?.[0];
    input.value = '';
    if (!file) return;
    row.uploadingCover = true;
    this.rows.update((rows) => [...rows]);
    try {
      row.coverUrl = await this.eventsApi.uploadCover(file);
    } catch (err) {
      this.error.set(err instanceof Error ? err.message : 'No se pudo subir la portada');
    } finally {
      row.uploadingCover = false;
      this.rows.update((rows) => [...rows]);
    }
  }

  useCrestAsCover(row: ImportRow): void {
    if (row.logo?.logoUrl) row.coverUrl = row.logo.logoUrl;
  }

  clearRowCover(row: ImportRow): void {
    row.coverUrl = '';
  }

  toggleAll(include: boolean): void {
    this.rows.update((rows) =>
      rows.map((r) => (r.state === 'done' ? r : { ...r, include })),
    );
  }

  removeRow(row: ImportRow): void {
    this.rows.update((rows) => rows.filter((r) => r.key !== row.key));
  }

  rowProblems(row: ImportRow): string[] {
    const out: string[] = [];
    const title = row.title.trim();
    if (title.length < 3) out.push('Título demasiado corto (mín. 3).');
    if (title.length > 120) out.push(`Título demasiado largo (${title.length}/120).`);
    if (!row.date) out.push('Falta la fecha.');
    if (row.location.trim().length > 160) out.push('Lugar demasiado largo (máx. 160).');
    if (this.buildDescription(row).length > 1000) out.push('Descripción demasiado larga (máx. 1000).');
    if (row.endTime && row.time && row.endTime <= row.time) out.push('La hora de fin es anterior al inicio.');
    if (row.endDate && row.date && row.endDate < row.date) out.push('«Hasta el» es anterior a la fecha de inicio.');
    return out;
  }

  /** El rango se guarda en «hasta el» (span_until); hoy lo admiten todos los tipos. */
  supportsSpan(row: ImportRow): boolean {
    return allowsDateSpan(row.eventType);
  }

  /** Rango que no cabe en el tipo: se escribe en la descripción. */
  private rangeNote(row: ImportRow): string {
    if (!row.endDate || !row.date || row.endDate <= row.date || this.supportsSpan(row)) return '';
    const sameYear = row.date.slice(0, 4) === row.endDate.slice(0, 4);
    const sameMonth = sameYear && row.date.slice(5, 7) === row.endDate.slice(5, 7);
    const from = sameMonth ? String(Number(row.date.slice(8))) : longDate(row.date, !sameYear);
    return `Del ${from} al ${longDate(row.endDate, true)}.`;
  }

  isTbd(row: ImportRow): boolean {
    return !row.time;
  }

  async createAll(): Promise<void> {
    const pending = this.rows().filter((r) => r.include && r.state !== 'done');
    if (!pending.length) return;
    const blocked = pending.filter((r) => this.rowProblems(r).length);
    if (blocked.length) {
      this.error.set(
        `Corrige ${blocked.length === 1 ? 'el evento marcado' : `los ${blocked.length} eventos marcados`} en rojo o desmárcalos.`,
      );
      return;
    }
    this.error.set(null);
    this.running.set(true);
    try {
      // En serie: misma ruta que el formulario y errores por evento.
      for (const row of pending) {
        row.state = 'saving';
        row.errorMsg = '';
        this.rows.update((rows) => [...rows]);
        try {
          await this.eventsApi.createEvent(this.toInput(row));
          const organizer = row.organizer.trim();
          if (organizer.length >= 3 && row.logo?.logoUrl && !this.logoExactlyMatches(row)) {
            // Igual que el formulario: guarda el escudo con este nombre de organizador.
            await this.eventsApi.saveOrganizerLogo(organizer, row.logo.logoUrl).catch(() => {});
          }
          row.state = 'done';
          row.include = false;
        } catch (err) {
          row.state = 'error';
          row.errorMsg = err instanceof Error ? err.message : 'No se pudo crear';
        }
        this.rows.update((rows) => [...rows]);
      }
    } finally {
      this.running.set(false);
    }
  }

  private logoExactlyMatches(row: ImportRow): boolean {
    const label = normalizeText(row.organizer);
    return (
      !!row.logo &&
      (normalizeText(row.logo.displayLabel) === label || normalizeText(row.logo.organizerKey) === label)
    );
  }

  buildDescription(row: ImportRow): string {
    let text = row.description.trim();
    const titular = row.titular.trim();
    if (this.appendTitular && titular) {
      const haystack = normalizeText(`${row.title}\n${text}`);
      if (!haystack.includes(normalizeText(titular))) {
        text = `${text}${text ? '\n\n' : ''}Titular: ${titular}.`;
      }
    }
    const range = this.rangeNote(row);
    if (range && !normalizeText(text).includes(normalizeText(range).replace(/\.$/, ''))) {
      text = `${text}${text ? '\n\n' : ''}${range}`;
    }
    if (this.noteTbdInDescription && !row.time) {
      text = `${text}${text ? '\n\n' : ''}Hora por confirmar.`;
    }
    return text;
  }

  private toInput(row: ImportRow): CalendarEventInput {
    const start = row.time || this.fallbackTime || '00:00';
    const startsAt = new Date(`${row.date}T${start}`);
    if (Number.isNaN(startsAt.getTime())) throw new Error('Fecha u hora no válida');
    const end = row.time && row.endTime && row.endTime > row.time ? row.endTime : null;
    return {
      title: row.title.trim(),
      subtitle: this.buildDescription(row),
      eventType: row.eventType,
      startsAt: startsAt.toISOString(),
      endsAt: end ? new Date(`${row.date}T${end}`).toISOString() : null,
      spanUntil:
        this.supportsSpan(row) && row.endDate && row.endDate > row.date ? row.endDate : null,
      location: row.location.trim(),
      // Igual que el formulario: el primer tramo es la hora de inicio (+ fin si la hay).
      timeSlots: [{ start, end }],
      organizerLabel: row.organizer.trim(),
      customIconUrl: row.logo?.logoUrl ?? '',
      coverImageUrl: this.coverFor(row),
      notifyOnPublish: this.notifyPush,
      hermandadTopicId: row.board?.id ?? null,
      status: this.status,
    };
  }
}
