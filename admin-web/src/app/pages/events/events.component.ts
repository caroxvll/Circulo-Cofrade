import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { ActivatedRoute, Router } from '@angular/router';
import { AuthService } from '../../core/auth/auth.service';
import {
  CALENDAR_EVENT_TYPES,
  CalendarEventRow,
  CalendarEventType,
  OrganizerLogo,
  ReusableEventCover,
  SeasonPaso,
  allowsDateSpan,
  eventTypeLabel,
  scheduleLabel,
} from '../../core/events/events.models';
import {
  EventsService,
  HermandadBoardRef,
  matchHermandadBoard,
} from '../../core/events/events.service';
import { ModerationService } from '../../core/moderation/moderation.service';
import { formatDateTime, formatTimeAgo } from '../../core/utils/date';
import { EventImportDialogComponent } from './event-import-dialog.component';
import { normalizeText } from './event-import.parser';
import { duplicateLabel, findDuplicate } from './event-import.duplicates';

type EventsTab = 'calendar' | 'pending';

interface MiniCalCell {
  key: string;
  day: number;
  inMonth: boolean;
  isToday: boolean;
  count: number;
}

const MONTHS_ES = [
  'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
  'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
];

function dayKey(d: Date): string {
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}
type EventsRange = 'upcoming' | 'past' | 'all';

@Component({
  selector: 'app-events-page',
  standalone: true,
  imports: [FormsModule, EventImportDialogComponent],
  templateUrl: './events.component.html',
  styleUrl: './events.component.scss',
})
export class EventsPageComponent implements OnInit {
  private readonly eventsApi = inject(EventsService);
  private readonly moderation = inject(ModerationService);
  private readonly auth = inject(AuthService);
  private readonly router = inject(Router);
  private readonly route = inject(ActivatedRoute);

  readonly tab = signal<EventsTab>('calendar');
  readonly range = signal<EventsRange>('upcoming');
  readonly typeFilter = signal<CalendarEventType | 'all'>('all');
  /** Filtro por hermandad (id del tablón) y recuento de sus eventos por tipo. */
  readonly hermandadFilter = signal('');
  readonly typeCounts = signal<Map<string, number>>(new Map());
  readonly hermandadFilterName = computed(() => {
    const id = this.hermandadFilter();
    return id ? (this.boards().find((b) => b.id === id)?.name ?? 'Hermandad') : '';
  });
  /** Botones de tipo de la hermandad elegida: solo los tipos que tiene, en el orden habitual. */
  readonly typeChips = computed(() => {
    const counts = this.typeCounts();
    return CALENDAR_EVENT_TYPES.filter((t) => (counts.get(t.value) ?? 0) > 0).map((t) => ({
      value: t.value,
      label: t.label,
      count: counts.get(t.value) ?? 0,
    }));
  });
  /** Buscador de hermandad: texto escrito, lista abierta y opción resaltada con el teclado. */
  hermandadQuery = '';
  readonly hermandadOpen = signal(false);
  readonly hermandadActive = signal(0);
  private readonly hermandadQueryTick = signal(0);
  readonly hermandadMatches = computed(() => {
    this.hermandadQueryTick();
    const q = normalizeText(this.hermandadQuery);
    const list = this.boards();
    if (!q) return list.slice(0, 50);
    // Primero las que empiezan por lo escrito; luego las que lo contienen en cualquier palabra.
    const starts: HermandadBoardRef[] = [];
    const contains: HermandadBoardRef[] = [];
    for (const b of list) {
      const name = normalizeText(b.name);
      if (name.startsWith(q)) starts.push(b);
      else if (name.includes(q) || normalizeText(b.title).includes(q)) contains.push(b);
    }
    return [...starts, ...contains].slice(0, 50);
  });
  readonly typeChipsTotal = computed(() => {
    let total = 0;
    for (const n of this.typeCounts().values()) total += n;
    return total;
  });
  /** Filtro «Sin hermandad»: eventos sin tablón enlazado, para revisarlos uno a uno. */
  readonly withoutHermandad = signal(false);
  /** Filtro «Sin foto»: eventos sin portada, para subirla uno a uno. */
  readonly withoutCover = signal(false);

  /** Calendario lateral: mes visible, eventos por día y día elegido (filtra la lista). */
  readonly calMonth = signal(new Date(new Date().getFullYear(), new Date().getMonth(), 1));
  readonly dayCounts = signal<Map<string, number>>(new Map());
  readonly selectedDay = signal<string | null>(null);
  readonly weekDays = ['L', 'M', 'X', 'J', 'V', 'S', 'D'];
  readonly calTitle = computed(() => {
    const m = this.calMonth();
    const name = MONTHS_ES[m.getMonth()];
    return `${name.charAt(0).toUpperCase()}${name.slice(1)} ${m.getFullYear()}`;
  });
  readonly calCells = computed<MiniCalCell[]>(() => {
    const month = this.calMonth();
    const counts = this.dayCounts();
    const todayKey = dayKey(new Date());
    // La semana empieza en lunes.
    const offset = (month.getDay() + 6) % 7;
    const start = new Date(month.getFullYear(), month.getMonth(), 1 - offset);
    const daysInMonth = new Date(month.getFullYear(), month.getMonth() + 1, 0).getDate();
    const total = Math.ceil((offset + daysInMonth) / 7) * 7;
    const cells: MiniCalCell[] = [];
    for (let i = 0; i < total; i++) {
      const d = new Date(start.getFullYear(), start.getMonth(), start.getDate() + i);
      const key = dayKey(d);
      const inMonth = d.getMonth() === month.getMonth();
      cells.push({
        key,
        day: d.getDate(),
        inMonth,
        isToday: key === todayKey,
        count: inMonth ? (counts.get(key) ?? 0) : 0,
      });
    }
    return cells;
  });
  readonly monthTotal = computed(() => {
    // Eventos distintos no se pueden sumar (los de varios días cuentan cada día): días con actos.
    let days = 0;
    for (const n of this.dayCounts().values()) if (n > 0) days++;
    return days;
  });
  readonly selectedDayLabel = computed(() => {
    const key = this.selectedDay();
    if (!key) return '';
    const [y, m, d] = key.split('-').map(Number);
    const weekday = new Date(y, m - 1, d).toLocaleDateString('es-ES', { weekday: 'long' });
    return `${weekday} ${d} de ${MONTHS_ES[m - 1]}${y !== new Date().getFullYear() ? ` de ${y}` : ''}`;
  });
  /** Tablones para elegir a mano en el formulario. */
  readonly boards = signal<HermandadBoardRef[]>([]);
  private boardsLoaded = false;
  /** Lugares usados antes por la hermandad del formulario (para autorrellenar). */
  readonly locationSuggestions = signal<string[]>([]);
  private locationTimer: ReturnType<typeof setTimeout> | null = null;
  private locationRequest = 0;
  readonly events = signal<CalendarEventRow[]>([]);
  readonly pending = signal<CalendarEventRow[]>([]);
  readonly pendingCount = signal(0);
  readonly loading = signal(true);
  readonly showBoardLink = signal(false);
  readonly savingBoardLink = signal(false);
  readonly saving = signal(false);
  readonly uploading = signal(false);
  readonly error = signal<string | null>(null);
  readonly busyId = signal<string | null>(null);
  readonly showForm = signal(false);
  readonly showImport = signal(false);
  readonly editing = signal<CalendarEventRow | null>(null);
  readonly organizers = signal<OrganizerLogo[]>([]);
  readonly organizersLoading = signal(false);
  readonly selectedOrganizerKey = signal<string | null>(null);
  readonly reusableCovers = signal<ReusableEventCover[]>([]);
  readonly coversLoading = signal(false);

  search = '';
  organizerSearch = '';
  formTitle = '';
  formSubtitle = '';
  formType: CalendarEventType = 'evento';
  formLocation = '';
  formAdmission = '';
  formOrganizer = '';
  formStartsAtLocal = '';
  formEndsAtLocal = '';
  formSpanUntil = '';
  formFirstEnd = '';
  formExtraSlots: { start: string; end: string }[] = [];
  formCoverUrl = '';
  formCoverCredit = '';
  formIconUrl = '';
  formPaso: SeasonPaso = 'ambos';
  formEnsayoN = 1;
  formWithRetranqueo = false;
  /** '' = automático por el nombre del organizador · '__none__' = sin tablón · id = ese tablón. */
  formHermandadTopicId = '';

  readonly pasoOpts: { id: SeasonPaso; label: string }[] = [
    { id: 'ambos', label: 'Ambos' },
    { id: 'cristo', label: 'Cristo' },
    { id: 'cristo2', label: 'Cristo 2' },
    { id: 'virgen', label: 'Virgen' },
  ];
  readonly ensayoNs = [1, 2, 3, 4, 5, 6, 7, 8];

  get showSeasonPaso(): boolean {
    return this.formType === 'iguala' || this.formType === 'ensayo';
  }
  get showEnsayoN(): boolean {
    return this.formType === 'ensayo';
  }
  get showRetranqueo(): boolean {
    return this.formType === 'muda';
  }
  get showSpanUntil(): boolean {
    return allowsDateSpan(this.formType);
  }

  readonly eventTypes = CALENDAR_EVENT_TYPES;
  readonly typeLabel = eventTypeLabel;
  readonly timeAgo = formatTimeAgo;
  readonly dateTime = formatDateTime;
  readonly scheduleOf = (event: CalendarEventRow) => scheduleLabel(event.timeSlots);

  addExtraSlot(): void {
    if (this.formExtraSlots.length >= 5) return;
    this.formExtraSlots = [...this.formExtraSlots, { start: '19:00', end: '' }];
  }

  removeExtraSlot(index: number): void {
    this.formExtraSlots = this.formExtraSlots.filter((_, i) => i !== index);
  }

  private slotsFromForm(): { start: string; end?: string | null }[] | null {
    const match = this.formStartsAtLocal.match(/T(\d{2}:\d{2})/);
    const start = match?.[1];
    if (!start) return null;
    const slots = [
      { start, end: this.formFirstEnd.trim() || null },
      ...this.formExtraSlots
        .map((slot) => ({
          start: slot.start.trim(),
          end: slot.end.trim() || null,
        }))
        .filter((slot) => /^\d{2}:\d{2}$/.test(slot.start)),
    ];
    return slots;
  }

  readonly formTitleText = computed(() =>
    this.editing() ? 'Editar evento' : 'Nuevo evento',
  );

  ngOnInit(): void {
    if (!this.auth.isAdmin()) {
      void this.router.navigateByUrl('/app/resumen');
      return;
    }
    const tab = this.route.snapshot.queryParamMap.get('tab');
    if (tab === 'pending') {
      this.tab.set('pending');
    }
    void this.reload().then(() => this.openFromQuery());
    void this.loadBoards();
  }

  private async openFromQuery(): Promise<void> {
    const id = this.route.snapshot.queryParamMap.get('edit')?.trim();
    if (!id) return;
    try {
      const listed = [...this.events(), ...this.pending()].find((e) => e.id === id);
      const event = listed ?? (await this.eventsApi.fetchEventById(id));
      if (event) this.openEdit(event);
    } catch (err) {
      this.error.set(
        err instanceof Error ? err.message : 'No se pudo abrir el evento',
      );
    } finally {
      const tab = this.tab() === 'pending' ? 'pending' : null;
      void this.router.navigate([], {
        relativeTo: this.route,
        queryParams: tab ? { tab } : {},
        replaceUrl: true,
      });
    }
  }

  setTab(tab: EventsTab): void {
    this.tab.set(tab);
    void this.router.navigate([], {
      relativeTo: this.route,
      queryParams: tab === 'pending' ? { tab: 'pending' } : {},
      replaceUrl: true,
    });
  }

  setRange(range: EventsRange): void {
    this.range.set(range);
    this.selectedDay.set(null);
    void this.reloadCalendar();
  }

  /** Pulsar un día filtra la lista; pulsarlo otra vez lo quita. */
  selectDay(cell: MiniCalCell): void {
    if (this.selectedDay() === cell.key) {
      this.clearDay();
      return;
    }
    this.selectedDay.set(cell.key);
    if (!cell.inMonth) {
      const [y, m] = cell.key.split('-').map(Number);
      this.calMonth.set(new Date(y, m - 1, 1));
    }
    void this.reloadCalendar();
  }

  clearDay(): void {
    this.selectedDay.set(null);
    void this.reloadCalendar();
  }

  shiftMonth(delta: number): void {
    const m = this.calMonth();
    this.calMonth.set(new Date(m.getFullYear(), m.getMonth() + delta, 1));
    void this.reloadDayCounts();
  }

  goToToday(): void {
    const now = new Date();
    this.calMonth.set(new Date(now.getFullYear(), now.getMonth(), 1));
    this.selectedDay.set(dayKey(now));
    void this.reloadCalendar();
  }

  private listFilters() {
    return {
      status: 'published' as const,
      eventType: this.typeFilter(),
      withoutHermandad: this.withoutHermandad(),
      hermandadTopicId: this.hermandadFilter() || null,
      withoutCover: this.withoutCover(),
      search: this.search,
    };
  }

  onHermandadQuery(value: string): void {
    this.hermandadQuery = value;
    this.hermandadQueryTick.update((n) => n + 1);
    this.hermandadActive.set(0);
    this.hermandadOpen.set(true);
    // Borrar el texto quita el filtro.
    if (!value.trim() && this.hermandadFilter()) this.setHermandadFilter('');
  }

  openHermandadList(): void {
    this.hermandadActive.set(0);
    this.hermandadOpen.set(true);
  }

  /** Se cierra con un pequeño margen para que el clic en una opción llegue antes. */
  closeHermandadList(): void {
    setTimeout(() => {
      this.hermandadOpen.set(false);
      // Si se dejó texto a medias, vuelve a mostrar la hermandad elegida (o nada).
      this.hermandadQuery = this.hermandadFilterName();
      this.hermandadQueryTick.update((n) => n + 1);
    }, 150);
  }

  pickHermandad(board: HermandadBoardRef): void {
    this.hermandadOpen.set(false);
    this.setHermandadFilter(board.id);
  }

  onHermandadKey(event: KeyboardEvent): void {
    const matches = this.hermandadMatches();
    if (event.key === 'ArrowDown') {
      event.preventDefault();
      this.hermandadOpen.set(true);
      this.hermandadActive.update((i) => Math.min(i + 1, matches.length - 1));
    } else if (event.key === 'ArrowUp') {
      event.preventDefault();
      this.hermandadActive.update((i) => Math.max(i - 1, 0));
    } else if (event.key === 'Enter') {
      event.preventDefault();
      const hit = matches[this.hermandadActive()];
      if (this.hermandadOpen() && hit) this.pickHermandad(hit);
    } else if (event.key === 'Escape') {
      this.hermandadOpen.set(false);
      (event.target as HTMLInputElement).blur();
    }
  }

  setHermandadFilter(id: string): void {
    this.hermandadFilter.set(id);
    this.hermandadQuery = id ? (this.boards().find((b) => b.id === id)?.name ?? '') : '';
    this.hermandadQueryTick.update((n) => n + 1);
    if (id) this.withoutHermandad.set(false);
    // Al cambiar de hermandad se vuelve a «todos los tipos» para ver qué tiene.
    this.typeFilter.set('all');
    void this.reloadCalendar();
  }

  private async reloadTypeCounts(): Promise<void> {
    if (!this.hermandadFilter()) {
      this.typeCounts.set(new Map());
      return;
    }
    try {
      this.typeCounts.set(
        await this.eventsApi.countEventsByType({
          ...this.listFilters(),
          range: this.range(),
          day: this.selectedDay() ?? undefined,
        }),
      );
    } catch {
      this.typeCounts.set(new Map());
    }
  }

  async reloadDayCounts(): Promise<void> {
    try {
      this.dayCounts.set(await this.eventsApi.countEventsByDay(this.calMonth(), this.listFilters()));
    } catch {
      this.dayCounts.set(new Map());
    }
  }

  setTypeFilter(value: CalendarEventType | 'all'): void {
    this.typeFilter.set(value);
    void this.reloadCalendar();
  }

  toggleWithoutHermandad(): void {
    this.withoutHermandad.update((v) => !v);
    if (this.withoutHermandad()) {
      this.hermandadFilter.set('');
      this.typeCounts.set(new Map());
    }
    void this.reloadCalendar();
  }

  toggleWithoutCover(): void {
    this.withoutCover.update((v) => !v);
    void this.reloadCalendar();
  }

  private async loadBoards(): Promise<void> {
    if (this.boardsLoaded) return;
    try {
      const boards = await this.eventsApi.listHermandadBoards();
      this.boards.set([...boards].sort((a, b) => a.name.localeCompare(b.name, 'es')));
      this.boardsLoaded = true;
    } catch {
      this.boards.set([]);
    }
  }

  onBoardPicked(id: string): void {
    this.formHermandadTopicId = id;
    const board = this.boards().find((b) => b.id === id);
    if (board && !this.formOrganizer.trim()) {
      this.formOrganizer = board.name;
      this.syncSelectedOrganizerKey();
    }
    this.scheduleLocationSuggestions();
  }

  /**
   * Evento ya existente el mismo día de la misma hermandad o con título parecido.
   * Al editar no se mira si no cambian ni el día ni la hermandad. Si falla la
   * consulta no se bloquea el guardado.
   */
  private async findManualDuplicate(title: string): Promise<string | null> {
    const day = this.formStartsAtLocal.slice(0, 10);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(day)) return null;
    const span = this.showSpanUntil ? this.formSpanUntil.trim() : '';
    const endDay = span && span > day ? span : day;
    const organizer = this.formOrganizer.trim();
    const picked = this.formHermandadTopicId;
    let topicId: string | null = picked && picked !== '__none__' ? picked : null;
    if (!topicId && picked !== '__none__' && organizer.length >= 3) {
      await this.loadBoards();
      topicId = matchHermandadBoard(organizer, this.boards())?.id ?? null;
    }
    const editing = this.editing();
    if (editing) {
      const sameDay = editing.startsAt && new Date(editing.startsAt).toDateString() === new Date(`${day}T12:00`).toDateString();
      const sameHermandad =
        (editing.hermandadTopicId ?? null) === topicId &&
        normalizeText(editing.organizerLabel ?? '') === normalizeText(organizer);
      if (sameDay && sameHermandad) return null;
    }
    try {
      const existing = (await this.eventsApi.listEventsForDuplicateCheck(day, endDay)).filter(
        (e) => e.id !== editing?.id,
      );
      const hit = findDuplicate(
        {
          title,
          eventType: this.formType,
          organizer,
          hermandadTopicId: topicId,
          startDay: day,
          endDay,
        },
        existing,
      );
      return hit ? duplicateLabel(hit) : null;
    } catch {
      return null;
    }
  }

  /** Busca (con una pequeña espera) los lugares que ya usó esta hermandad. */
  scheduleLocationSuggestions(delay = 400): void {
    if (this.locationTimer) clearTimeout(this.locationTimer);
    this.locationTimer = setTimeout(() => void this.loadLocationSuggestions(), delay);
  }

  private async loadLocationSuggestions(): Promise<void> {
    const request = ++this.locationRequest;
    const organizer = this.formOrganizer.trim();
    const picked = this.formHermandadTopicId;
    let topicId: string | null = picked && picked !== '__none__' ? picked : null;
    if (!topicId && picked !== '__none__' && organizer.length >= 3) {
      await this.loadBoards();
      topicId = matchHermandadBoard(organizer, this.boards())?.id ?? null;
    }
    if (!topicId && organizer.length < 3) {
      this.locationSuggestions.set([]);
      return;
    }
    try {
      const list = await this.eventsApi.suggestLocations({
        organizer,
        hermandadTopicId: topicId,
        excludeEventId: this.editing()?.id ?? null,
      });
      if (request === this.locationRequest) this.locationSuggestions.set(list);
    } catch {
      if (request === this.locationRequest) this.locationSuggestions.set([]);
    }
  }

  /** Sugerencias que no coinciden ya con lo escrito en «Lugar». */
  visibleLocationSuggestions(): string[] {
    const current = this.formLocation.trim().toLowerCase();
    return this.locationSuggestions().filter((l) => l.toLowerCase() !== current);
  }

  useLocation(location: string): void {
    this.formLocation = location;
  }

  async reload(): Promise<void> {
    this.loading.set(true);
    this.error.set(null);
    try {
      await Promise.all([
        this.reloadCalendar(),
        this.reloadPending(),
        this.reloadBoardLink(),
      ]);
      await this.moderation.refreshCounts();
    } catch (err) {
      this.error.set(err instanceof Error ? err.message : 'No se pudo cargar');
    } finally {
      this.loading.set(false);
    }
  }

  async reloadCalendar(): Promise<void> {
    const [rows] = await Promise.all([
      this.eventsApi.listEvents({
        ...this.listFilters(),
        range: this.range(),
        day: this.selectedDay() ?? undefined,
        limit: 150,
      }),
      this.reloadDayCounts(),
      this.reloadTypeCounts(),
    ]);
    this.events.set(rows);
  }

  async reloadPending(): Promise<void> {
    const rows = await this.eventsApi.listEvents({
      status: 'pending_review',
      range: 'all',
      limit: 80,
    });
    this.pending.set(rows);
    this.pendingCount.set(rows.length);
  }

  private async reloadBoardLink(): Promise<void> {
    try {
      this.showBoardLink.set(await this.eventsApi.fetchShowBoardLink());
    } catch {
      this.showBoardLink.set(false);
    }
  }

  async setShowBoardLink(enabled: boolean): Promise<void> {
    this.savingBoardLink.set(true);
    try {
      await this.eventsApi.setShowBoardLink(enabled);
      this.showBoardLink.set(enabled);
    } catch (err) {
      this.error.set(
        err instanceof Error ? err.message : 'No se pudo guardar el enlace al tablón',
      );
    } finally {
      this.savingBoardLink.set(false);
    }
  }

  searchCalendar(): void {
    void this.reloadCalendar();
  }

  openCreate(): void {
    this.editing.set(null);
    this.resetFormFields();
    this.formStartsAtLocal = toDatetimeLocalValue(
      new Date(Date.now() + 60 * 60 * 1000),
    );
    this.showForm.set(true);
    void this.reloadOrganizers();
    void this.reloadReusableCovers();
    void this.loadBoards();
  }

  openEdit(event: CalendarEventRow): void {
    this.editing.set(event);
    this.resetFormFields();
    this.formTitle = event.title;
    this.formSubtitle = event.subtitle;
    this.formType = event.eventType;
    this.formLocation = event.location ?? '';
    this.formAdmission = event.admissionLabel ?? '';
    this.formOrganizer = event.organizerLabel ?? '';
    this.formStartsAtLocal = toDatetimeLocalValue(new Date(event.startsAt));
    const slots = event.timeSlots ?? [];
    this.formFirstEnd = slots[0]?.end ?? '';
    this.formExtraSlots = slots.slice(1).map((slot) => ({
      start: slot.start,
      end: slot.end ?? '',
    }));
    this.formSpanUntil = (event.spanUntil ?? '').slice(0, 10);
    this.formEndsAtLocal = event.endsAt
      ? toDatetimeLocalValue(new Date(event.endsAt))
      : '';
    this.formCoverUrl = event.coverImageUrl ?? '';
    this.formCoverCredit = event.coverImageCredit ?? '';
    this.formIconUrl = event.customIconUrl ?? '';
    this.formPaso = event.paso ?? 'ambos';
    this.formEnsayoN = event.seasonN ?? 1;
    this.formWithRetranqueo = event.withRetranqueo === true;
    this.formHermandadTopicId = event.hermandadTopicId ?? '';
    this.showForm.set(true);
    void this.loadBoards();
    this.scheduleLocationSuggestions(0);
    void this.reloadOrganizers(event.organizerLabel ?? '');
    void this.reloadReusableCovers();
  }

  onImported(): void {
    void this.reload();
  }

  closeForm(): void {
    if (this.saving() || this.uploading()) return;
    this.showForm.set(false);
    this.editing.set(null);
    this.selectedOrganizerKey.set(null);
    this.organizerSearch = '';
  }

  async reloadOrganizers(seedQuery = ''): Promise<void> {
    this.organizersLoading.set(true);
    try {
      const q = this.organizerSearch.trim() || seedQuery.trim();
      this.organizers.set(await this.eventsApi.searchOrganizerLogos(q, 50));
      this.syncSelectedOrganizerKey();
    } catch (err) {
      this.error.set(
        err instanceof Error ? err.message : 'No se pudo cargar la biblioteca',
      );
    } finally {
      this.organizersLoading.set(false);
    }
  }

  searchOrganizers(): void {
    void this.reloadOrganizers();
  }

  async reloadReusableCovers(): Promise<void> {
    this.coversLoading.set(true);
    try {
      this.reusableCovers.set(await this.eventsApi.listReusableCovers());
    } catch (err) {
      this.error.set(
        err instanceof Error ? err.message : 'No se pudo cargar la biblioteca de portadas',
      );
    } finally {
      this.coversLoading.set(false);
    }
  }

  reusableCoversForForm(): ReusableEventCover[] {
    const organizer = this.formOrganizer.trim().toLowerCase();
    return [...this.reusableCovers()]
      .sort((a, b) => {
        const aMatch = organizer && a.organizerLabel?.trim().toLowerCase() === organizer;
        const bMatch = organizer && b.organizerLabel?.trim().toLowerCase() === organizer;
        return Number(bMatch) - Number(aMatch);
      })
      .slice(0, 12);
  }

  pickReusableCover(cover: ReusableEventCover): void {
    this.formCoverUrl = cover.url;
    this.formCoverCredit = cover.credit ?? '';
  }

  creditSuggestions(): string[] {
    const organizer = this.formOrganizer.trim();
    const values = [
      organizer ? `Archivo de ${organizer}` : '',
      'Archivo de la Hermandad',
      'Fotografía cedida por la Hermandad',
      'Archivo Cofradeo',
      'Dominio público',
      ...this.reusableCovers().map((cover) => cover.credit ?? ''),
    ];
    return [...new Set(values.map((value) => value.trim()).filter(Boolean))];
  }

  pickOrganizer(item: OrganizerLogo): void {
    this.formOrganizer = item.displayLabel || item.organizerKey;
    if (item.logoUrl) {
      this.formIconUrl = item.logoUrl;
    }
    this.selectedOrganizerKey.set(item.organizerKey);
    this.scheduleLocationSuggestions(0);
  }

  async removeOrganizerFromLibrary(
    event: MouseEvent,
    item: OrganizerLogo,
  ): Promise<void> {
    event.preventDefault();
    event.stopPropagation();
    const name = item.displayLabel || item.organizerKey;
    if (!confirm(`¿Eliminar «${name}» de la biblioteca de escudos?`)) return;

    this.busyId.set(item.organizerKey);
    this.error.set(null);
    try {
      await this.eventsApi.deleteOrganizerLogo(item.organizerKey);
      if (this.selectedOrganizerKey() === item.organizerKey) {
        this.selectedOrganizerKey.set(null);
      }
      await this.reloadOrganizers();
    } catch (err) {
      this.error.set(err instanceof Error ? err.message : 'No se pudo eliminar');
    } finally {
      this.busyId.set(null);
    }
  }

  onOrganizerTyped(): void {
    this.syncSelectedOrganizerKey();
    this.scheduleLocationSuggestions();
  }

  private resetFormFields(): void {
    this.formTitle = '';
    this.formSubtitle = '';
    this.formType = 'evento';
    this.formLocation = '';
    this.formAdmission = '';
    this.formOrganizer = '';
    this.formStartsAtLocal = '';
    this.formEndsAtLocal = '';
    this.formSpanUntil = '';
    this.formFirstEnd = '';
    this.formExtraSlots = [];
    this.formCoverUrl = '';
    this.formCoverCredit = '';
    this.formIconUrl = '';
    this.formPaso = 'ambos';
    this.formEnsayoN = 1;
    this.formWithRetranqueo = false;
    this.formHermandadTopicId = '';
    this.locationSuggestions.set([]);
    this.organizerSearch = '';
    this.selectedOrganizerKey.set(null);
  }

  private syncSelectedOrganizerKey(): void {
    const label = this.formOrganizer.trim().toLowerCase();
    if (!label) {
      this.selectedOrganizerKey.set(null);
      return;
    }
    const hit = this.organizers().find(
      (o) =>
        o.displayLabel.trim().toLowerCase() === label ||
        o.organizerKey === label,
    );
    this.selectedOrganizerKey.set(hit?.organizerKey ?? null);
  }

  async saveForm(): Promise<void> {
    const title = this.formTitle.trim();
    const subtitle = this.formSubtitle.trim();
    if (title.length < 3) {
      this.error.set('El título debe tener al menos 3 caracteres.');
      return;
    }
    if (title.length > 120) {
      this.error.set('El título no puede superar 120 caracteres.');
      return;
    }
    if (subtitle.length > 1000) {
      this.error.set(
        `La descripción no puede superar 1000 caracteres (${subtitle.length}/1000).`,
      );
      return;
    }
    if (this.formLocation.trim().length > 160) {
      this.error.set('El lugar no puede superar 160 caracteres.');
      return;
    }
    if (!this.formStartsAtLocal) {
      this.error.set('Indica fecha y hora del evento.');
      return;
    }

    // Aviso si ya hay un evento de la misma hermandad (o con título parecido) ese día.
    const dup = await this.findManualDuplicate(title);
    if (dup && !confirm(`${dup}\n\n¿${this.editing() ? 'Guardar' : 'Crear'} igualmente?`)) {
      return;
    }

    this.saving.set(true);
    this.error.set(null);
    try {
      const organizerLabel = this.formOrganizer.trim();
      let customIconUrl = this.formIconUrl.trim();
      const coverImageUrl = this.formCoverUrl.trim();

      // Si no hay escudo, intenta el de la biblioteca o la portada.
      if (!customIconUrl && organizerLabel) {
        const fromLib = this.organizers().find(
          (o) =>
            o.displayLabel.trim().toLowerCase() === organizerLabel.toLowerCase() ||
            o.organizerKey === organizerLabel.toLowerCase(),
        );
        if (fromLib?.logoUrl) {
          customIconUrl = fromLib.logoUrl.trim();
          this.formIconUrl = customIconUrl;
        }
      }
      if (!customIconUrl && coverImageUrl) {
        customIconUrl = coverImageUrl;
        this.formIconUrl = customIconUrl;
      }

      const input = {
        title,
        subtitle,
        eventType: this.formType,
        startsAt: fromDatetimeLocalValue(this.formStartsAtLocal),
        endsAt: this.formEndsAtLocal.trim()
          ? fromDatetimeLocalValue(this.formEndsAtLocal)
          : null,
        spanUntil: allowsDateSpan(this.formType) ? this.formSpanUntil.trim() || null : null,
        location: this.formLocation,
        admissionLabel: this.formAdmission.trim() || null,
        timeSlots: this.slotsFromForm(),
        organizerLabel,
        coverImageUrl,
        coverImageCredit: this.formCoverCredit.trim() || null,
        customIconUrl,
        paso: this.formPaso,
        seasonN: this.formType === 'ensayo' ? this.formEnsayoN : null,
        withRetranqueo: this.formType === 'muda' && this.formWithRetranqueo,
        hermandadTopicId:
          this.formHermandadTopicId === '__none__'
            ? null
            : this.formHermandadTopicId || undefined,
        status: 'published' as const,
      };
      const editing = this.editing();
      if (editing) {
        await this.eventsApi.updateEvent(editing.id, input);
      } else {
        await this.eventsApi.createEvent(input);
      }
      if (organizerLabel.length >= 3 && customIconUrl) {
        try {
          await this.eventsApi.saveOrganizerLogo(organizerLabel, customIconUrl);
        } catch (logoErr) {
          console.warn('No se pudo guardar el escudo en biblioteca', logoErr);
          this.error.set(
            'Evento guardado, pero el escudo no se pudo añadir a la biblioteca. Revisa permisos o vuelve a editar.',
          );
        }
      }
      this.showForm.set(false);
      this.editing.set(null);
      this.selectedOrganizerKey.set(null);
      this.tab.set('calendar');
      await this.reload();
    } catch (err) {
      this.error.set(err instanceof Error ? err.message : 'No se pudo guardar');
    } finally {
      this.saving.set(false);
    }
  }

  async onUpload(kind: 'cover' | 'icon', event: Event): Promise<void> {
    const input = event.target as HTMLInputElement;
    const file = input.files?.[0];
    input.value = '';
    if (!file) return;

    this.uploading.set(true);
    this.error.set(null);
    try {
      if (kind === 'cover') {
        this.formCoverUrl = await this.eventsApi.uploadCover(file);
      } else {
        this.formIconUrl = await this.eventsApi.uploadIcon(file);
      }
    } catch (err) {
      this.error.set(err instanceof Error ? err.message : 'No se pudo subir');
    } finally {
      this.uploading.set(false);
    }
  }

  clearCover(): void {
    this.formCoverUrl = '';
    this.formCoverCredit = '';
  }

  clearIcon(): void {
    this.formIconUrl = '';
  }

  async publish(event: CalendarEventRow): Promise<void> {
    this.busyId.set(event.id);
    this.error.set(null);
    try {
      await this.eventsApi.publishEvent(event.id);
      await this.reload();
    } catch (err) {
      this.error.set(err instanceof Error ? err.message : 'No se pudo publicar');
    } finally {
      this.busyId.set(null);
    }
  }

  async reject(event: CalendarEventRow): Promise<void> {
    if (!confirm(`¿Rechazar y borrar «${event.title}»?`)) return;
    this.busyId.set(event.id);
    this.error.set(null);
    try {
      await this.eventsApi.deleteEvent(event.id);
      await this.reload();
    } catch (err) {
      this.error.set(err instanceof Error ? err.message : 'No se pudo rechazar');
    } finally {
      this.busyId.set(null);
    }
  }

  async remove(event: CalendarEventRow): Promise<void> {
    if (!confirm(`¿Eliminar el evento publicado «${event.title}»?`)) return;
    this.busyId.set(event.id);
    this.error.set(null);
    try {
      await this.eventsApi.deleteEvent(event.id);
      await this.reloadCalendar();
      await this.moderation.refreshCounts();
    } catch (err) {
      this.error.set(err instanceof Error ? err.message : 'No se pudo eliminar');
    } finally {
      this.busyId.set(null);
    }
  }

  liveForceLabel(event: CalendarEventRow): string {
    return event.liveForceState === 'closed'
      ? 'Live cerrado'
      : event.liveForceState === 'open'
        ? 'Live forzado'
        : 'Live auto';
  }

  async setLiveForce(
    event: CalendarEventRow,
    forceState: 'auto' | 'open' | 'closed',
  ): Promise<void> {
    const action =
      forceState === 'closed'
        ? 'cerrar el live (p. ej. lluvia / fin anticipado)'
        : forceState === 'open'
          ? 'forzar el live abierto'
          : 'volver al modo automático';
    if (!confirm(`¿${action} en «${event.title}»?`)) return;

    this.busyId.set(event.id);
    this.error.set(null);
    try {
      await this.eventsApi.setLiveForceState(event.id, forceState);
      await this.reloadCalendar();
    } catch (err) {
      this.error.set(
        err instanceof Error
          ? `${err.message} · ¿Ejecutaste calendar_event_live_window.sql?`
          : 'No se pudo actualizar el live',
      );
    } finally {
      this.busyId.set(null);
    }
  }
}

function toDatetimeLocalValue(date: Date): string {
  if (Number.isNaN(date.getTime())) return '';
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}T${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

function fromDatetimeLocalValue(value: string): string {
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) {
    throw new Error('Fecha u hora no válida');
  }
  return date.toISOString();
}
