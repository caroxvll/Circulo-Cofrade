import { Injectable, inject } from '@angular/core';
import { AuthService } from '../auth/auth.service';
import { parseHermandadTopicTitle } from '../community/community.service';
import { organizerMatchScore } from '../hermandad/season-acts';
import { getSupabase } from '../supabase.client';
import {
  CALENDAR_EVENT_TYPES,
  CalendarEventInput,
  CalendarEventListQuery,
  CalendarEventRow,
  CalendarEventStatus,
  CalendarEventType,
  EventLiveForceState,
  OrganizerLogo,
  ReusableEventCover,
  SeasonPaso,
  allowsDateSpan,
  eventTypeCellLabel,
  parseTimeSlots,
  seasonActDayLabel,
} from './events.models';

const CALENDAR_SHOW_BOARD_LINK_KEY = 'calendar_show_board_link';

const EVENT_SELECT =
  'id, title, subtitle, event_type, starts_at, ends_at, span_until, live_force_state, day_label, location, admission_label, time_slots, organizer_label, hermandad_topic_id, custom_icon_url, cover_image_url, cover_image_credit, status, created_by, created_at, updated_at, paso, season_n, with_retranqueo, profiles!created_by(handle)';

@Injectable({ providedIn: 'root' })
export class EventsService {
  private readonly auth = inject(AuthService);

  /** Filtros comunes de la lista y del calendario (estado, tipo, sin hermandad, sin foto, búsqueda). */
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  private applyListFilters<Q extends Record<string, any>>(req: Q, query: CalendarEventListQuery): Q {
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    let r: any = req;
    const status = query.status ?? 'published';
    if (status !== 'all') r = r.eq('status', status);
    if (query.eventType && query.eventType !== 'all') r = r.eq('event_type', query.eventType);
    if (query.withoutHermandad) r = r.is('hermandad_topic_id', null);
    else if (query.hermandadTopicId) r = r.eq('hermandad_topic_id', query.hermandadTopicId);
    // La columna es not null default '': sin portada = cadena vacía.
    if (query.withoutCover) r = r.eq('cover_image_url', '');
    const search = query.search?.trim();
    if (search) {
      const safe = search.replace(/[%_,]/g, '');
      if (safe) {
        r = r.or(
          `title.ilike.%${safe}%,subtitle.ilike.%${safe}%,location.ilike.%${safe}%,organizer_label.ilike.%${safe}%`,
        );
      }
    }
    return r as Q;
  }

  async listEvents(query: CalendarEventListQuery = {}): Promise<CalendarEventRow[]> {
    if (!this.auth.isAdmin()) return [];

    const range = query.range ?? 'upcoming';
    const limit = query.limit ?? 120;

    if (query.day) return this.listEventsOnDay(query.day, query);

    let req = this.applyListFilters(
      getSupabase().from('calendar_events').select(EVENT_SELECT).limit(limit),
      query,
    );

    if (range === 'upcoming') {
      req = req.gte('starts_at', startOfLocalDayIso()).order('starts_at', {
        ascending: true,
      });
    } else if (range === 'past') {
      req = req.lt('starts_at', startOfLocalDayIso()).order('starts_at', {
        ascending: false,
      });
    } else {
      req = req.order('starts_at', { ascending: true });
    }

    const { data, error } = await req;
    if (error) throw error;
    return (data ?? []).map((row) => this.mapRow(row as Record<string, unknown>));
  }

  /**
   * Eventos que ocupan un día: los que empiezan ese día y los de varios días que
   * empezaron antes (hasta 31 días) y siguen. El corte fino se hace aquí para no
   * mezclar un segundo `or` con el de la búsqueda.
   */
  private async listEventsOnDay(day: string, query: CalendarEventListQuery): Promise<CalendarEventRow[]> {
    const start = new Date(`${day}T00:00:00`);
    const end = new Date(start);
    end.setDate(end.getDate() + 1);
    const lookBack = new Date(start);
    lookBack.setDate(lookBack.getDate() - 31);
    const req = this.applyListFilters(
      getSupabase()
        .from('calendar_events')
        .select(EVENT_SELECT)
        .gte('starts_at', lookBack.toISOString())
        .lt('starts_at', end.toISOString())
        .order('starts_at', { ascending: true })
        .limit(1000),
      query,
    );
    const { data, error } = await req;
    if (error) throw error;
    return (data ?? [])
      .map((row) => this.mapRow(row as Record<string, unknown>))
      .filter((e) => {
        const first = localDay(new Date(e.startsAt));
        const last = (e.spanUntil ?? '').slice(0, 10) || first;
        return first <= day && day <= (last > first ? last : first);
      });
  }

  /**
   * Número de eventos por tipo con los mismos filtros que la lista (salvo el
   * tipo): sirve para los botones «Cultos (4) · Triduos (2)…» de una hermandad.
   */
  async countEventsByType(query: CalendarEventListQuery = {}): Promise<Map<string, number>> {
    const counts = new Map<string, number>();
    if (!this.auth.isAdmin()) return counts;
    const range = query.range ?? 'upcoming';
    let req = this.applyListFilters(
      getSupabase().from('calendar_events').select('event_type, starts_at, span_until').limit(5000),
      { ...query, eventType: 'all' },
    );
    const day = query.day;
    if (day) {
      const start = new Date(`${day}T00:00:00`);
      const end = new Date(start);
      end.setDate(end.getDate() + 1);
      const lookBack = new Date(start);
      lookBack.setDate(lookBack.getDate() - 31);
      req = req.gte('starts_at', lookBack.toISOString()).lt('starts_at', end.toISOString());
    } else if (range === 'upcoming') {
      req = req.gte('starts_at', startOfLocalDayIso());
    } else if (range === 'past') {
      req = req.lt('starts_at', startOfLocalDayIso());
    }
    const { data, error } = await req;
    if (error) throw error;
    for (const row of data ?? []) {
      if (day) {
        const first = localDay(new Date(String(row['starts_at'] ?? '')));
        const span = String(row['span_until'] ?? '').slice(0, 10);
        const last = span > first ? span : first;
        if (!(first <= day && day <= last)) continue;
      }
      const type = String(row['event_type'] ?? 'evento');
      counts.set(type, (counts.get(type) ?? 0) + 1);
    }
    return counts;
  }

  /**
   * Número de eventos por día (yyyy-mm-dd) del mes de `month`, con los mismos
   * filtros que la lista. Un evento de varios días cuenta en cada uno de sus días.
   */
  async countEventsByDay(month: Date, query: CalendarEventListQuery = {}): Promise<Map<string, number>> {
    const counts = new Map<string, number>();
    if (!this.auth.isAdmin()) return counts;
    const first = new Date(month.getFullYear(), month.getMonth(), 1);
    const next = new Date(month.getFullYear(), month.getMonth() + 1, 1);
    const lookBack = new Date(first);
    lookBack.setDate(lookBack.getDate() - 31);
    const req = this.applyListFilters(
      getSupabase()
        .from('calendar_events')
        .select('starts_at, span_until')
        .gte('starts_at', lookBack.toISOString())
        .lt('starts_at', next.toISOString())
        .limit(5000),
      { ...query, day: undefined },
    );
    const { data, error } = await req;
    if (error) throw error;
    const firstKey = localDay(first);
    const lastKey = localDay(new Date(next.getTime() - 1));
    for (const row of data ?? []) {
      const startDate = new Date(String(row['starts_at'] ?? ''));
      const startKey = localDay(startDate);
      if (!startKey) continue;
      const span = String(row['span_until'] ?? '').slice(0, 10);
      const endKey = span > startKey ? span : startKey;
      const cursor = new Date(startDate.getFullYear(), startDate.getMonth(), startDate.getDate());
      for (let i = 0; i < 62; i++) {
        const key = localDay(cursor);
        if (key > endKey || key > lastKey) break;
        if (key >= firstKey) counts.set(key, (counts.get(key) ?? 0) + 1);
        cursor.setDate(cursor.getDate() + 1);
      }
    }
    return counts;
  }

  async fetchEventById(eventId: string): Promise<CalendarEventRow | null> {
    if (!this.auth.isAdmin()) return null;
    const id = eventId.trim();
    if (!id) return null;
    const { data, error } = await getSupabase()
      .from('calendar_events')
      .select(EVENT_SELECT)
      .eq('id', id)
      .maybeSingle();
    if (error) throw error;
    return data ? this.mapRow(data as Record<string, unknown>) : null;
  }

  async countPending(): Promise<number> {
    if (!this.auth.isAdmin()) return 0;
    const { count, error } = await getSupabase()
      .from('calendar_events')
      .select('id', { count: 'exact', head: true })
      .eq('status', 'pending_review');
    if (error) throw error;
    return count ?? 0;
  }

  async createEvent(input: CalendarEventInput): Promise<CalendarEventRow> {
    const userId = this.auth.user()?.id;
    if (!userId) throw new Error('Sesión no disponible');

    const payload = this.toDbPayload(input);
    await this.ensureHermandadTopicId(payload, input);
    const { data, error } = await getSupabase()
      .from('calendar_events')
      .insert({
        ...payload,
        created_by: userId,
        status: input.status ?? 'published',
        ...(input.notifyOnPublish === false ? { notify_on_publish: false } : {}),
      })
      .select(EVENT_SELECT)
      .single();
    if (error) {
      if (input.notifyOnPublish === false && /notify_on_publish/.test(error.message ?? '')) {
        throw new Error('Falta ejecutar supabase/calendar_event_silent_import.sql en Supabase (columna notify_on_publish). No se ha creado el evento para no mandar avisos push.');
      }
      throw error;
    }
    return this.mapRow(data as Record<string, unknown>);
  }

  async updateEvent(eventId: string, input: CalendarEventInput): Promise<CalendarEventRow> {
    const payload = this.toDbPayload(input);
    await this.ensureHermandadTopicId(payload, input, { keepExisting: true });
    const { data, error } = await getSupabase()
      .from('calendar_events')
      .update({
        ...payload,
        ...(input.status ? { status: input.status } : {}),
        updated_at: new Date().toISOString(),
      })
      .eq('id', eventId)
      .select(EVENT_SELECT)
      .single();
    if (error) throw error;
    return this.mapRow(data as Record<string, unknown>);
  }

  async publishEvent(eventId: string): Promise<void> {
    const { error } = await getSupabase()
      .from('calendar_events')
      .update({ status: 'published', updated_at: new Date().toISOString() })
      .eq('id', eventId);
    if (error) throw error;
  }

  async deleteEvent(eventId: string): Promise<void> {
    const { error } = await getSupabase().from('calendar_events').delete().eq('id', eventId);
    if (error) throw error;
  }

  async uploadCover(file: File): Promise<string> {
    return this.uploadAsset(file, 'event-covers', 3 * 1024 * 1024);
  }

  async uploadIcon(file: File): Promise<string> {
    return this.uploadAsset(file, 'event-icons', 1 * 1024 * 1024);
  }

  async listReusableCovers(limit = 80): Promise<ReusableEventCover[]> {
    if (!this.auth.isAdmin()) return [];
    const { data, error } = await getSupabase()
      .from('calendar_events')
      .select('title, organizer_label, cover_image_url, cover_image_credit, updated_at, created_at')
      .not('cover_image_url', 'is', null)
      .neq('cover_image_url', '')
      .order('updated_at', { ascending: false, nullsFirst: false })
      .limit(limit);
    if (error) throw error;

    const seen = new Set<string>();
    const covers: ReusableEventCover[] = [];
    for (const row of data ?? []) {
      const url = String(row['cover_image_url'] ?? '').trim();
      const identity = url.split('?')[0];
      if (!identity || seen.has(identity)) continue;
      seen.add(identity);
      covers.push({
        url,
        credit: String(row['cover_image_credit'] ?? '').trim() || null,
        organizerLabel: String(row['organizer_label'] ?? '').trim() || null,
        eventTitle: String(row['title'] ?? '').trim() || 'Evento',
      });
    }
    return covers;
  }

  /** Biblioteca de escudos (misma tabla que la app). */
  async searchOrganizerLogos(rawQuery = '', limit = 40): Promise<OrganizerLogo[]> {
    const query = rawQuery.replace(/[%_]/g, '').trim();
    let req = getSupabase()
      .from('organizer_logos')
      .select('organizer_key, display_label, logo_url')
      .order('display_label', { ascending: true })
      .limit(limit);

    if (query) {
      req = req.or(
        `display_label.ilike.%${query}%,organizer_key.ilike.%${query}%`,
      );
    }

    const { data, error } = await req;
    if (error) throw error;
    return (data ?? []).map((row) => ({
      organizerKey: String(row['organizer_key'] ?? ''),
      displayLabel: String(row['display_label'] ?? '').trim(),
      logoUrl: String(row['logo_url'] ?? '').trim(),
    }));
  }

  /** Guarda/actualiza escudo en biblioteca al publicar (como la app). */
  async saveOrganizerLogo(organizerLabel: string, logoUrl: string): Promise<void> {
    const userId = this.auth.user()?.id;
    if (!userId) return;
    const label = organizerLabel.trim();
    const url = logoUrl.trim();
    if (label.length < 3 || !url) return;

    const { error } = await getSupabase().from('organizer_logos').upsert(
      {
        organizer_key: normalizeOrganizerKey(label),
        display_label: label,
        logo_url: url,
        updated_by: userId,
        updated_at: new Date().toISOString(),
      },
      { onConflict: 'organizer_key' },
    );
    if (error) throw error;
  }

  async deleteOrganizerLogo(organizerKey: string): Promise<void> {
    const key = organizerKey.trim();
    if (!key) return;
    const { error } = await getSupabase()
      .from('organizer_logos')
      .delete()
      .eq('organizer_key', key);
    if (error) throw error;
  }

  eventTypes() {
    return CALENDAR_EVENT_TYPES;
  }

  private async uploadAsset(
    file: File,
    bucket: 'event-covers' | 'event-icons',
    maxBytes: number,
  ): Promise<string> {
    const userId = this.auth.user()?.id;
    if (!userId) throw new Error('Sesión no disponible');
    if (file.size > maxBytes) {
      throw new Error(
        bucket === 'event-covers'
          ? 'La portada no puede superar 3 MB.'
          : 'El icono no puede superar 1 MB.',
      );
    }

    const ext = (file.name.split('.').pop() || 'jpg').toLowerCase().replace(/[^a-z0-9]/g, '');
    const hash = await sha256Hex(await file.arrayBuffer());
    const path = `${userId}/${hash}.${ext || 'jpg'}`;
    const { error } = await getSupabase().storage.from(bucket).upload(path, file, {
      upsert: true,
      contentType: file.type || 'image/jpeg',
    });
    if (error) throw error;
    const publicUrl = getSupabase().storage.from(bucket).getPublicUrl(path).data.publicUrl;
    return `${publicUrl}?v=${hash.slice(0, 12)}`;
  }

  private toDbPayload(input: CalendarEventInput): Record<string, unknown> {
    const type = input.eventType;
    const endsAt =
      input.endsAt === undefined
        ? undefined
        : input.endsAt
          ? new Date(input.endsAt).toISOString()
          : null;
    const isEnsayo = type === 'ensayo';
    const isMuda = type === 'muda';
    const seasonLabel = seasonActDayLabel({
      eventType: type,
      paso: input.paso,
      seasonN: isEnsayo ? input.seasonN : null,
      withRetranqueo: isMuda && input.withRetranqueo,
    });
    return {
      title: input.title.trim(),
      subtitle: input.subtitle.trim(),
      event_type: type,
      starts_at: new Date(input.startsAt).toISOString(),
      ...(endsAt !== undefined ? { ends_at: endsAt } : {}),
      span_until: allowsDateSpan(type) ? input.spanUntil?.trim() || null : null,
      day_label: (
        input.dayLabel?.trim() ||
        seasonLabel ||
        eventTypeCellLabel(type)
      ).trim(),
      location: (input.location ?? '').trim(),
      admission_label: emptyToNull(input.admissionLabel),
      time_slots: normalizeSlots(input.timeSlots),
      organizer_label: (input.organizerLabel ?? '').trim(),
      custom_icon_url: (input.customIconUrl ?? '').trim(),
      cover_image_url: (input.coverImageUrl ?? '').trim(),
      cover_image_credit: emptyToNull(input.coverImageCredit),
      paso: input.paso ?? 'ambos',
      season_n: isEnsayo ? (input.seasonN ?? 1) : null,
      with_retranqueo: isMuda && input.withRetranqueo === true,
      ...(input.hermandadTopicId !== undefined
        ? { hermandad_topic_id: input.hermandadTopicId?.trim() || null }
        : {}),
    };
  }

  async resolveHermandadTopicId(organizerLabel: string): Promise<string | null> {
    if (organizerLabel.trim().length < 3) return null;
    const boards = await this.listHermandadBoards().catch(() => []);
    return matchHermandadBoard(organizerLabel, boards)?.id ?? null;
  }

  /**
   * Eventos publicados o pendientes que tocan los días [fromDay, toDay] (yyyy-mm-dd),
   * para avisar de repetidos al importar. Incluye besamanos que empezaron antes.
   */
  async listEventsForDuplicateCheck(fromDay: string, toDay: string): Promise<ExistingEventRef[]> {
    const from = new Date(`${fromDay}T00:00:00`);
    const lookBack = new Date(from.getTime() - 31 * 24 * 60 * 60 * 1000);
    const until = new Date(`${toDay}T00:00:00`);
    until.setDate(until.getDate() + 1);
    const { data, error } = await getSupabase()
      .from('calendar_events')
      .select('id, title, event_type, starts_at, span_until, organizer_label, hermandad_topic_id, status')
      .in('status', ['published', 'pending_review'])
      .gte('starts_at', lookBack.toISOString())
      .lt('starts_at', until.toISOString())
      .order('starts_at', { ascending: true })
      .limit(2000);
    if (error) throw error;
    return (data ?? [])
      .map((row) => {
        const startsAt = String(row['starts_at'] ?? '');
        const startDay = localDay(new Date(startsAt));
        const span = String(row['span_until'] ?? '').slice(0, 10);
        return {
          id: String(row['id'] ?? ''),
          title: String(row['title'] ?? ''),
          eventType: String(row['event_type'] ?? ''),
          organizer: String(row['organizer_label'] ?? ''),
          hermandadTopicId: (row['hermandad_topic_id'] as string | null) || null,
          startsAt,
          startDay,
          endDay: span && span > startDay ? span : startDay,
          status: row['status'] as CalendarEventStatus,
        };
      })
      .filter((e) => e.startDay && e.endDay >= fromDay && e.startDay <= toDay);
  }

  /**
   * Lugares que ya usó esta hermandad en eventos anteriores, para autorrellenar
   * «Lugar». Busca por tablón si lo hay y, si no, por el nombre del organizador.
   * Orden: el más repetido primero y, a igualdad, el más reciente. Máximo 3.
   */
  async suggestLocations(opts: {
    organizer: string;
    hermandadTopicId?: string | null;
    excludeEventId?: string | null;
  }): Promise<string[]> {
    const topicId = opts.hermandadTopicId?.trim();
    const organizer = opts.organizer.trim().replace(/[%_]/g, '');
    if (!topicId && organizer.length < 3) return [];
    let req = getSupabase()
      .from('calendar_events')
      .select('id, location')
      .neq('location', '')
      .neq('status', 'rejected')
      .order('starts_at', { ascending: false })
      .limit(60);
    req = topicId ? req.eq('hermandad_topic_id', topicId) : req.ilike('organizer_label', organizer);
    const { data, error } = await req;
    if (error) throw error;
    return rankLocations(
      (data ?? [])
        .filter((row) => !opts.excludeEventId || row['id'] !== opts.excludeEventId)
        .map((row) => String(row['location'] ?? '')),
    );
  }

  /** Tablones oficiales de hermandad publicados (para emparejar organizador). */
  async listHermandadBoards(): Promise<HermandadBoardRef[]> {
    const { data, error } = await getSupabase()
      .from('forum_topics')
      .select('id, title')
      .eq('forum_id', 'hermandades')
      .eq('status', 'published')
      .limit(400);
    if (error) throw error;
    return (data ?? []).map((row) => {
      const title = String(row['title'] ?? '');
      return {
        id: String(row['id'] ?? ''),
        title,
        name: parseHermandadTopicTitle(title).hermandadName.trim() || title.trim(),
      };
    });
  }

  private async ensureHermandadTopicId(
    payload: Record<string, unknown>,
    input: CalendarEventInput,
    opts: { keepExisting?: boolean } = {},
  ): Promise<void> {
    const organizer = (input.organizerLabel ?? '').trim();
    // null explícito = «sin tablón» elegido a mano: no se vuelve a buscar.
    if (!organizer || input.hermandadTopicId === null) {
      payload['hermandad_topic_id'] = null;
      return;
    }
    if (payload['hermandad_topic_id']) return;
    const resolved = await this.resolveHermandadTopicId(organizer);
    if (resolved) {
      payload['hermandad_topic_id'] = resolved;
      return;
    }
    if (opts.keepExisting) {
      delete payload['hermandad_topic_id'];
    }
  }

  async setLiveForceState(
    eventId: string,
    forceState: 'auto' | 'open' | 'closed',
  ): Promise<void> {
    const rpc = await getSupabase().rpc('admin_set_event_live_force_state', {
      p_event_id: eventId,
      p_force_state: forceState,
    });
    if (!rpc.error) return;

    const { error } = await getSupabase()
      .from('calendar_events')
      .update({
        live_force_state: forceState,
        updated_at: new Date().toISOString(),
      })
      .eq('id', eventId);
    if (error) throw error;
  }

  private mapRow(row: Record<string, unknown>): CalendarEventRow {
    const profiles = row['profiles'] as { handle?: string } | null;
    const typeRaw = String(row['event_type'] ?? 'evento');
    const eventType = (
      CALENDAR_EVENT_TYPES.some((t) => t.value === typeRaw) ? typeRaw : 'evento'
    ) as CalendarEventType;
    const statusRaw = String(row['status'] ?? 'published');
    const status = (
      ['published', 'pending_review', 'rejected'].includes(statusRaw)
        ? statusRaw
        : 'published'
    ) as CalendarEventStatus;
    const forceRaw = String(row['live_force_state'] ?? 'auto');
    const liveForceState = (
      ['auto', 'open', 'closed'].includes(forceRaw) ? forceRaw : 'auto'
    ) as EventLiveForceState;

    return {
      id: String(row['id'] ?? ''),
      title: String(row['title'] ?? ''),
      subtitle: String(row['subtitle'] ?? ''),
      eventType,
      startsAt: String(row['starts_at'] ?? ''),
      endsAt: (row['ends_at'] as string | null) ?? null,
      spanUntil: (row['span_until'] as string | null) ?? null,
      liveForceState,
      hermandadTopicId: (row['hermandad_topic_id'] as string | null) || null,
      dayLabel: (row['day_label'] as string | null) ?? null,
      location: emptyToNull(row['location'] as string | null),
      admissionLabel: emptyToNull(row['admission_label'] as string | null),
      timeSlots: parseTimeSlots(row['time_slots']),
      organizerLabel: emptyToNull(row['organizer_label'] as string | null),
      customIconUrl: emptyToNull(row['custom_icon_url'] as string | null),
      coverImageUrl: emptyToNull(row['cover_image_url'] as string | null),
      coverImageCredit: emptyToNull(row['cover_image_credit'] as string | null),
      status,
      createdBy: (row['created_by'] as string | null) ?? null,
      createdByHandle: profiles?.handle ?? null,
      createdAt: String(row['created_at'] ?? ''),
      updatedAt: (row['updated_at'] as string | null) ?? null,
      paso: parsePaso(row['paso']),
      seasonN: (row['season_n'] as number | null) ?? null,
      withRetranqueo: row['with_retranqueo'] === true,
    };
  }

  async fetchShowBoardLink(): Promise<boolean> {
    const { data, error } = await getSupabase()
      .from('app_config')
      .select('value')
      .eq('key', CALENDAR_SHOW_BOARD_LINK_KEY)
      .maybeSingle();
    if (error) throw error;
    return String(data?.['value'] ?? '').trim() === 'on';
  }

  async setShowBoardLink(enabled: boolean): Promise<void> {
    const { error } = await getSupabase().from('app_config').upsert({
      key: CALENDAR_SHOW_BOARD_LINK_KEY,
      value: enabled ? 'on' : 'off',
      updated_at: new Date().toISOString(),
    });
    if (error) throw error;
  }
}

function normalizeSlots(
  slots: { start: string; end?: string | null }[] | null | undefined,
): { start: string; end?: string }[] | null {
  const list = parseTimeSlots(slots ?? []);
  const hasRange = list.some((slot) => !!slot.end);
  if (list.length < 2 && !hasRange) return null;
  return list.map((slot) =>
    slot.end ? { start: slot.start, end: slot.end } : { start: slot.start },
  );
}

function emptyToNull(value: string | null | undefined): string | null {
  const trimmed = value?.trim();
  if (!trimmed) return null;
  return trimmed;
}

function parsePaso(raw: unknown): SeasonPaso {
  return raw === 'cristo' || raw === 'cristo2' || raw === 'virgen' ? raw : 'ambos';
}

function startOfLocalDayIso(): string {
  const now = new Date();
  const start = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  return start.toISOString();
}

/** Lugares distintos (sin tildes ni mayúsculas), por frecuencia y luego por recencia. */
export function rankLocations(recentFirst: string[], max = 3): string[] {
  const byKey = new Map<string, { label: string; count: number; firstSeen: number }>();
  recentFirst.forEach((raw, i) => {
    const label = raw.replace(/\s+/g, ' ').trim();
    if (!label) return;
    const key = label
      .normalize('NFD')
      .replace(/[\u0300-\u036f]/g, '')
      .toLowerCase();
    const hit = byKey.get(key);
    if (hit) hit.count++;
    else byKey.set(key, { label, count: 1, firstSeen: i });
  });
  return [...byKey.values()]
    .sort((a, b) => b.count - a.count || a.firstSeen - b.firstSeen)
    .slice(0, max)
    .map((x) => x.label);
}

/** Evento existente, reducido a lo necesario para detectar repetidos. */
export interface ExistingEventRef {
  id: string;
  title: string;
  eventType: string;
  organizer: string;
  hermandadTopicId: string | null;
  startsAt: string;
  /** yyyy-mm-dd local. */
  startDay: string;
  endDay: string;
  status: CalendarEventStatus;
}

function localDay(date: Date): string {
  if (Number.isNaN(date.getTime())) return '';
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

export interface HermandadBoardRef {
  id: string;
  title: string;
  /** Nombre sin el prefijo de día («Lunes Santo · …»). */
  name: string;
}

/** Mejor tablón para un organizador (misma regla que al guardar un evento). */
export function matchHermandadBoard(
  organizerLabel: string,
  boards: HermandadBoardRef[],
): HermandadBoardRef | null {
  const label = organizerLabel.trim();
  if (label.length < 3) return null;
  let best: HermandadBoardRef | null = null;
  let bestScore = 0;
  for (const board of boards) {
    const score = Math.max(
      organizerMatchScore(label, board.name),
      organizerMatchScore(label, board.title),
    );
    if (score > bestScore && board.id) {
      bestScore = score;
      best = board;
    }
  }
  return best;
}

/** Escudo de la biblioteca que mejor encaja con el organizador. */
export function matchOrganizerLogo(
  organizerLabel: string,
  logos: OrganizerLogo[],
): OrganizerLogo | null {
  const label = organizerLabel.trim();
  if (label.length < 3) return null;
  let best: OrganizerLogo | null = null;
  let bestScore = 0;
  for (const logo of logos) {
    if (!logo.logoUrl) continue;
    const score = Math.max(
      organizerMatchScore(label, logo.displayLabel),
      organizerMatchScore(label, logo.organizerKey),
    );
    if (score > bestScore) {
      bestScore = score;
      best = logo;
    }
  }
  return best;
}

function normalizeOrganizerKey(raw: string): string {
  return raw
    .toLowerCase()
    .trim()
    .replace(/\s+/g, ' ')
    .replace(/\.+/g, '.');
}

async function sha256Hex(value: ArrayBuffer): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', value);
  return Array.from(new Uint8Array(digest))
    .map((byte) => byte.toString(16).padStart(2, '0'))
    .join('');
}
