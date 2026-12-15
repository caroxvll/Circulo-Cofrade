export type CalendarEventStatus = 'published' | 'pending_review' | 'rejected';

export type EventLiveForceState = 'auto' | 'open' | 'closed';

export type CalendarEventType =
  | 'procesion'
  | 'gloria'
  | 'ensayo'
  | 'iguala'
  | 'concierto'
  | 'culto'
  | 'besamanos'
  | 'besapies'
  | 'quinario'
  | 'triduo'
  | 'pregon'
  | 'traslado'
  | 'muda'
  | 'desarma'
  | 'retranqueo'
  | 'via_crucis'
  | 'via_crucis_consejo'
  | 'evento';

export type SeasonPaso = 'ambos' | 'cristo' | 'cristo2' | 'virgen';

export interface CalendarEventRow {
  id: string;
  title: string;
  subtitle: string;
  eventType: CalendarEventType;
  startsAt: string;
  endsAt: string | null;
  spanUntil: string | null;
  liveForceState: EventLiveForceState;
  /** Tablón de hermandad enlazado (null = sin hermandad). */
  hermandadTopicId: string | null;
  dayLabel: string | null;
  location: string | null;
  admissionLabel: string | null;
  timeSlots: CalendarTimeSlot[];
  organizerLabel: string | null;
  customIconUrl: string | null;
  coverImageUrl: string | null;
  coverImageCredit: string | null;
  status: CalendarEventStatus;
  createdBy: string | null;
  createdByHandle: string | null;
  createdAt: string;
  updatedAt: string | null;
  paso: SeasonPaso;
  seasonN: number | null;
  withRetranqueo: boolean;
}

export interface CalendarEventInput {
  title: string;
  subtitle: string;
  eventType: CalendarEventType;
  startsAt: string;
  endsAt?: string | null;
  spanUntil?: string | null;
  dayLabel?: string | null;
  location?: string | null;
  admissionLabel?: string | null;
  timeSlots?: CalendarTimeSlot[] | null;
  organizerLabel?: string | null;
  customIconUrl?: string | null;
  coverImageUrl?: string | null;
  coverImageCredit?: string | null;
  paso?: SeasonPaso;
  seasonN?: number | null;
  withRetranqueo?: boolean;
  hermandadTopicId?: string | null;
  /** Solo en create: por defecto published (admin). */
  status?: CalendarEventStatus;
  /**
   * Solo en create. false = sin aviso push al crear/publicar (importación masiva).
   * Sin indicar = lo de siempre (avisa). Necesita calendar_event_silent_import.sql.
   */
  notifyOnPublish?: boolean;
}

export interface CalendarEventListQuery {
  status?: CalendarEventStatus | 'all';
  eventType?: CalendarEventType | 'all';
  search?: string;
  /** upcoming = desde hoy; past = antes de hoy; all = sin filtro fecha */
  range?: 'upcoming' | 'past' | 'all';
  /** Solo eventos sin tablón de hermandad enlazado. */
  withoutHermandad?: boolean;
  /** Solo eventos de esta hermandad (id del tablón). */
  hermandadTopicId?: string | null;
  /** Solo eventos sin portada (cover_image_url vacía). */
  withoutCover?: boolean;
  /** Solo los eventos que ocupan ese día (yyyy-mm-dd), incluidos los de varios días. Ignora `range`. */
  day?: string;
  limit?: number;
}

export const CALENDAR_EVENT_TYPES: { value: CalendarEventType; label: string; cellLabel: string }[] =
  [
    { value: 'procesion', label: 'Procesiones', cellLabel: 'Procesión' },
    { value: 'gloria', label: 'Glorias', cellLabel: 'Gloria' },
    { value: 'ensayo', label: 'Ensayos', cellLabel: 'Ensayo' },
    { value: 'iguala', label: 'Igualás', cellLabel: 'Iguala' },
    { value: 'concierto', label: 'Conciertos', cellLabel: 'Concierto' },
    { value: 'culto', label: 'Cultos', cellLabel: 'Culto' },
    { value: 'besamanos', label: 'Besamanos', cellLabel: 'Besamanos' },
    { value: 'besapies', label: 'Besapiés', cellLabel: 'Besapiés' },
    { value: 'quinario', label: 'Quinarios', cellLabel: 'Quinario' },
    { value: 'triduo', label: 'Triduos', cellLabel: 'Triduo' },
    { value: 'pregon', label: 'Pregones', cellLabel: 'Pregón' },
    { value: 'traslado', label: 'Traslados', cellLabel: 'Traslado' },
    { value: 'muda', label: 'Mudas', cellLabel: 'Muda' },
    { value: 'desarma', label: 'Desarmas', cellLabel: 'Desarma' },
    { value: 'retranqueo', label: 'Retranqueos', cellLabel: 'Retranqueo' },
    { value: 'via_crucis', label: 'Vía crucis', cellLabel: 'Vía crucis' },
    {
      value: 'via_crucis_consejo',
      label: 'Vía crucis del Consejo',
      cellLabel: 'Vía crucis del Consejo',
    },
    { value: 'evento', label: 'Eventos', cellLabel: 'Evento' },
  ];

/**
 * Cualquier tipo puede durar varios días seguidos («Último día» / span_until).
 * Igual que `allowsDateSpan` en la app. Se deja como función por si algún tipo
 * hubiera que excluirlo en el futuro.
 */
export function allowsDateSpan(_type: CalendarEventType | string): boolean {
  return true;
}

export function eventTypeLabel(type: string | null | undefined): string {
  const hit = CALENDAR_EVENT_TYPES.find((t) => t.value === type);
  return hit?.label ?? type ?? 'Evento';
}

export function eventTypeCellLabel(type: CalendarEventType): string {
  return CALENDAR_EVENT_TYPES.find((t) => t.value === type)?.cellLabel ?? 'Evento';
}

export function seasonActDayLabel(input: {
  eventType: CalendarEventType;
  paso?: SeasonPaso;
  seasonN?: number | null;
  withRetranqueo?: boolean;
}): string {
  const pasoBit =
    input.paso === 'cristo' ? ' Cristo' : input.paso === 'virgen' ? ' Virgen' : '';
  if (input.eventType === 'ensayo') {
    const n = input.seasonN;
    const label = n ? `${n}º ensayo` : 'Ensayo';
    return `${label}${pasoBit}`.trim();
  }
  if (input.eventType === 'iguala') return `Igualá${pasoBit}`.trim();
  if (input.eventType === 'muda') {
    return input.withRetranqueo ? 'Muda y retranqueo' : `Muda${pasoBit}`.trim();
  }
  if (input.eventType === 'retranqueo') return `Retranqueo${pasoBit}`.trim();
  if (input.eventType === 'desarma') return 'Desarmá';
  return '';
}

/** Tramo del mismo día. `end` vacío = solo hora de inicio. */
export interface CalendarTimeSlot {
  start: string;
  end?: string | null;
}

const CLOCK = /^([01]\d|2[0-3]):[0-5]\d$/;

export function parseTimeSlots(raw: unknown): CalendarTimeSlot[] {
  if (!Array.isArray(raw)) return [];
  const slots: CalendarTimeSlot[] = [];
  for (const item of raw) {
    if (!item || typeof item !== 'object') continue;
    const row = item as { start?: unknown; end?: unknown };
    const start = String(row.start ?? '').trim();
    if (!CLOCK.test(start)) continue;
    const endRaw = String(row.end ?? '').trim();
    const end = CLOCK.test(endRaw) && endRaw > start ? endRaw : null;
    slots.push({ start, end });
    if (slots.length === 6) break;
  }
  slots.sort((a, b) => a.start.localeCompare(b.start));
  return slots;
}

export function slotLabel(slot: CalendarTimeSlot): string {
  return slot.end ? `${slot.start}–${slot.end} h` : `${slot.start} h`;
}

export function scheduleLabel(slots: CalendarTimeSlot[] | null | undefined): string | null {
  const list = slots ?? [];
  if (!list.length) return null;
  const hasRange = list.some((slot) => !!slot.end);
  if (list.length < 2 && !hasRange) return null;
  return list.map(slotLabel).join(' · ');
}

/** Escudo de la biblioteca (misma tabla que la app). */
export interface OrganizerLogo {
  organizerKey: string;
  displayLabel: string;
  logoUrl: string;
}

export interface ReusableEventCover {
  url: string;
  credit: string | null;
  organizerLabel: string | null;
  eventTitle: string;
}
