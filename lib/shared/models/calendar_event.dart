/// Tipos de actividad en el calendario cofrade.
library;

/// Paso del misterio en igualá, ensayo, muda…
enum SeasonPaso {
  ambos,
  cristo,
  cristo2,
  virgen;

  static SeasonPaso fromDb(String? raw) => switch (raw) {
        'cristo' => SeasonPaso.cristo,
        'cristo2' => SeasonPaso.cristo2,
        'virgen' => SeasonPaso.virgen,
        _ => SeasonPaso.ambos,
      };

  String get dbValue => name;

  String get label => switch (this) {
        SeasonPaso.ambos => 'Los dos pasos',
        SeasonPaso.cristo => 'Cristo',
        SeasonPaso.cristo2 => 'Cristo 2',
        SeasonPaso.virgen => 'Virgen',
      };

  String get shortLabel => switch (this) {
        SeasonPaso.ambos => 'Ambos',
        SeasonPaso.cristo => 'Cristo',
        SeasonPaso.cristo2 => 'Cristo 2',
        SeasonPaso.virgen => 'Virgen',
      };

  bool covers(SeasonPaso needed) {
    if (needed == SeasonPaso.ambos) return true;
    if (this == needed) return true;
    if (this == SeasonPaso.ambos) {
      return needed == SeasonPaso.cristo || needed == SeasonPaso.virgen;
    }
    return false;
  }
}

enum EventType {
  procesion('Procesiones'),

  gloria('Glorias'),

  ensayo('Ensayos'),

  iguala('Igualás'),

  concierto('Conciertos'),

  culto('Cultos'),

  besamanos('Besamanos'),

  besapies('Besapiés'),

  quinario('Quinarios'),

  triduo('Triduos'),

  pregon('Pregones'),

  traslado('Traslados'),

  muda('Mudas'),

  desarma('Desarmas'),

  retranqueo('Retranqueos'),

  viaCrucis('Vía crucis'),

  viaCrucisConsejo('Vía crucis del Consejo'),

  evento('Eventos');

  const EventType(this.label);

  final String label;

  static EventType fromDb(String? raw) {
    return switch (raw) {
      'procesion' => EventType.procesion,

      'gloria' => EventType.gloria,

      'ensayo' => EventType.ensayo,

      'iguala' => EventType.iguala,

      'concierto' => EventType.concierto,

      'culto' => EventType.culto,

      'besamanos' => EventType.besamanos,

      'besapies' => EventType.besapies,

      'quinario' => EventType.quinario,

      'triduo' => EventType.triduo,

      'pregon' => EventType.pregon,

      'traslado' => EventType.traslado,

      'muda' => EventType.muda,

      'desarma' => EventType.desarma,

      'retranqueo' => EventType.retranqueo,

      'via_crucis' => EventType.viaCrucis,

      'via_crucis_consejo' => EventType.viaCrucisConsejo,

      _ => EventType.evento,
    };
  }

  String get dbValue => switch (this) {
    EventType.procesion => 'procesion',

    EventType.gloria => 'gloria',

    EventType.ensayo => 'ensayo',

    EventType.iguala => 'iguala',

    EventType.concierto => 'concierto',

    EventType.culto => 'culto',

    EventType.besamanos => 'besamanos',

    EventType.besapies => 'besapies',

    EventType.quinario => 'quinario',

    EventType.triduo => 'triduo',

    EventType.pregon => 'pregon',

    EventType.traslado => 'traslado',

    EventType.muda => 'muda',

    EventType.desarma => 'desarma',

    EventType.retranqueo => 'retranqueo',

    EventType.viaCrucis => 'via_crucis',

    EventType.viaCrucisConsejo => 'via_crucis_consejo',

    EventType.evento => 'evento',
  };

  /// Etiqueta corta para la celda del calendario.
  String get cellLabel => switch (this) {
    EventType.procesion => 'Procesión',
    EventType.gloria => 'Gloria',
    EventType.ensayo => 'Ensayo',
    EventType.iguala => 'Iguala',
    EventType.concierto => 'Concierto',
    EventType.culto => 'Culto',
    EventType.besamanos => 'Besamanos',
    EventType.besapies => 'Besapiés',
    EventType.quinario => 'Quinario',
    EventType.triduo => 'Triduo',
    EventType.pregon => 'Pregón',
    EventType.traslado => 'Traslado',
    EventType.muda => 'Muda',
    EventType.desarma => 'Desarma',
    EventType.retranqueo => 'Retranqueo',
    EventType.viaCrucis => 'Vía crucis',
    EventType.viaCrucisConsejo => 'Vía crucis del Consejo',
    EventType.evento => 'Evento',
  };

  /// Qué se puede hacer dentro del acto (igual que en SQL
  /// can_post_event_live_update · supabase/event_live_engagement.sql):
  ///   · live: avisos en directo mientras ocurre («¿por dónde va?»).
  ///   · opinions: opiniones durante el acto y unos días después.
  ///   · info: solo la ficha (fecha, hora, lugar), sin comentarios.
  EventEngagement get engagement => switch (this) {
    EventType.ensayo ||
    EventType.traslado ||
    EventType.viaCrucis ||
    EventType.viaCrucisConsejo ||
    EventType.procesion ||
    EventType.gloria => EventEngagement.live,
    EventType.concierto ||
    EventType.pregon ||
    EventType.besamanos ||
    EventType.besapies ||
    EventType.quinario ||
    EventType.triduo => EventEngagement.opinions,
    EventType.culto ||
    EventType.iguala ||
    EventType.muda ||
    EventType.retranqueo ||
    EventType.desarma ||
    EventType.evento => EventEngagement.info,
  };

  /// Tiene hilo propio (directo u opiniones). Los informativos no.
  bool get opensCuaresmaLive => engagement != EventEngagement.info;

  /// Hilo de opiniones (no de avisos de recorrido).
  bool get isOpinionThread => engagement == EventEngagement.opinions;

  /// Cualquier acto puede ocupar varios días seguidos (span_until): besamanos,
  /// quinarios, triduos, novenas… Igual que `allowsDateSpan` en la web de admin.
  /// Se deja como getter por si algún tipo hubiera que excluirlo en el futuro.
  bool get allowsDateSpan => true;
}

/// Qué se puede hacer dentro de un acto (ver [EventType.engagement]).
enum EventEngagement { live, opinions, info }

enum CalendarEventStatus { published, pendingReview, rejected }

/// Control manual del live (ensayo / procesión / etc.).
enum EventLiveForceState {
  auto,
  open,
  closed;

  static EventLiveForceState fromDb(String? raw) => switch (raw) {
    'open' => EventLiveForceState.open,
    'closed' => EventLiveForceState.closed,
    _ => EventLiveForceState.auto,
  };

  String get dbValue => switch (this) {
    EventLiveForceState.auto => 'auto',
    EventLiveForceState.open => 'open',
    EventLiveForceState.closed => 'closed',
  };
}

extension CalendarEventStatusX on CalendarEventStatus {
  static CalendarEventStatus fromDb(String? raw) => switch (raw) {
    'pending_review' => CalendarEventStatus.pendingReview,
    'rejected' => CalendarEventStatus.rejected,
    _ => CalendarEventStatus.published,
  };

  String get dbValue => switch (this) {
    CalendarEventStatus.published => 'published',
    CalendarEventStatus.pendingReview => 'pending_review',
    CalendarEventStatus.rejected => 'rejected',
  };

  bool get isVisibleInCalendar => this == CalendarEventStatus.published;
}

/// Un tramo horario del mismo día (`18:30` o `18:30–20:00`).
class EventTimeSlot {
  const EventTimeSlot({required this.start, this.end});

  final String start;
  final String? end;

  static final RegExp _clock = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');

  String get label {
    final until = end?.trim() ?? '';
    if (until.isEmpty) return '$start h';
    return '$start–$until h';
  }

  Map<String, String> toJson() => {
        'start': start,
        if (end != null && end!.trim().isNotEmpty) 'end': end!.trim(),
      };

  static EventTimeSlot? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final start = '${raw['start'] ?? ''}'.trim();
    if (!_clock.hasMatch(start)) return null;
    final endRaw = '${raw['end'] ?? ''}'.trim();
    final end =
        _clock.hasMatch(endRaw) && endRaw.compareTo(start) > 0 ? endRaw : null;
    return EventTimeSlot(start: start, end: end);
  }

  static List<EventTimeSlot> listFrom(Object? raw) {
    if (raw is! List) return const [];
    final slots = <EventTimeSlot>[];
    for (final item in raw) {
      final slot = tryParse(item);
      if (slot == null) continue;
      slots.add(slot);
      if (slots.length == 6) break;
    }
    slots.sort((a, b) => a.start.compareTo(b.start));
    return slots;
  }
}

class CalendarEvent {
  const CalendarEvent({
    this.id,

    required this.date,

    required this.title,

    required this.subtitle,

    required this.type,

    this.dayLabel,

    this.time,

    this.location,

    this.organizerLabel,

    this.hermandadTopicId,

    this.createdById,

    this.publisherHandle,

    this.customIconUrl,

    this.coverImageUrl,
    this.coverImageCredit,
    this.status = CalendarEventStatus.published,
    this.endsAt,
    this.spanUntil,
    this.liveForceState = EventLiveForceState.auto,
    this.viewCount = 0,
    this.admissionLabel,
    this.slots = const [],
    this.paso = SeasonPaso.ambos,
    this.seasonNumber,
    this.withRetranqueo = false,
  });

  final String? id;

  final DateTime date;

  final String title;

  final String subtitle;

  final EventType type;

  final String? dayLabel;

  final String? time;

  final String? location;

  final String? organizerLabel;

  /// Tablón oficial enlazado (`forum_topics.id` en foro hermandades).
  final String? hermandadTopicId;

  final String? createdById;

  final String? publisherHandle;

  final String? customIconUrl;

  /// Foto de portada para carrusel y miniatura en listas.
  final String? coverImageUrl;

  /// Origen de la foto (archivo, fotógrafo, web) para el copyright.
  final String? coverImageCredit;

  final CalendarEventStatus status;

  /// Fin estimado del live (si null, duración por tipo en la app).
  final DateTime? endsAt;

  /// Último día inclusive, si el acto dura más de una jornada.
  final DateTime? spanUntil;

  /// auto / open / closed — cierre manual (lluvia, etc.).
  final EventLiveForceState liveForceState;

  /// Visitas deduplicadas (1 por viewer/día) al abrir el evento en la app.
  final int viewCount;

  /// Texto corto de entrada, si la hay. Vacío = no se muestra.
  final String? admissionLabel;

  /// Tramos del mismo día. Vacío = solo vale [time].
  final List<EventTimeSlot> slots;

  /// Cristo, Virgen o los dos.
  final SeasonPaso paso;

  /// 1º, 2º… ensayo. Null si no aplica.
  final int? seasonNumber;

  /// La muda incluye retranqueo el mismo día.
  final bool withRetranqueo;

  String? get admissionChip {
    final text = admissionLabel?.trim() ?? '';
    if (text.isEmpty) return null;
    return 'Entrada · $text';
  }

  bool get isPublished => status == CalendarEventStatus.published;
  bool get isPendingReview => status == CalendarEventStatus.pendingReview;

  /// Etiqueta corta bajo el día en el grid (p. ej. «Iguala», «Procesión»).
  String get calendarCellLabel {
    if (dayLabel != null && dayLabel!.trim().isNotEmpty) {
      return dayLabel!.replaceAll('\n', ' ').trim();
    }
    return type.cellLabel;
  }

  CalendarEvent copyWith({
    String? id,
    DateTime? date,
    String? title,
    String? subtitle,
    EventType? type,
    String? dayLabel,
    String? time,
    String? location,
    String? organizerLabel,
    String? hermandadTopicId,
    bool clearHermandadTopicId = false,
    String? createdById,
    String? publisherHandle,
    String? customIconUrl,
    String? coverImageUrl,
    String? coverImageCredit,
    CalendarEventStatus? status,
    DateTime? endsAt,
    bool clearEndsAt = false,
    DateTime? spanUntil,
    bool clearSpanUntil = false,
    EventLiveForceState? liveForceState,
    int? viewCount,
    String? admissionLabel,
    bool clearAdmissionLabel = false,
    List<EventTimeSlot>? slots,
    SeasonPaso? paso,
    int? seasonNumber,
    bool clearSeasonNumber = false,
    bool? withRetranqueo,
  }) {
    return CalendarEvent(
      id: id ?? this.id,
      date: date ?? this.date,
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      type: type ?? this.type,
      dayLabel: dayLabel ?? this.dayLabel,
      time: time ?? this.time,
      location: location ?? this.location,
      organizerLabel: organizerLabel ?? this.organizerLabel,
      hermandadTopicId: clearHermandadTopicId
          ? null
          : (hermandadTopicId ?? this.hermandadTopicId),
      createdById: createdById ?? this.createdById,
      publisherHandle: publisherHandle ?? this.publisherHandle,
      customIconUrl: customIconUrl ?? this.customIconUrl,
      coverImageUrl: coverImageUrl ?? this.coverImageUrl,
      coverImageCredit: coverImageCredit ?? this.coverImageCredit,
      status: status ?? this.status,
      endsAt: clearEndsAt ? null : (endsAt ?? this.endsAt),
      spanUntil: clearSpanUntil ? null : (spanUntil ?? this.spanUntil),
      liveForceState: liveForceState ?? this.liveForceState,
      viewCount: viewCount ?? this.viewCount,
      admissionLabel: clearAdmissionLabel
          ? null
          : (admissionLabel ?? this.admissionLabel),
      slots: slots ?? this.slots,
      paso: paso ?? this.paso,
      seasonNumber: clearSeasonNumber ? null : (seasonNumber ?? this.seasonNumber),
      withRetranqueo: withRetranqueo ?? this.withRetranqueo,
    );
  }
}

/// Filtros del calendario (chip «Todas» + una por tipo).

enum EventFilter {
  todas('Todas'),

  conciertos('Conciertos'),

  igualas('Igualás'),

  ensayos('Ensayos'),

  procesiones('Procesiones'),

  glorias('Glorias'),

  cultos('Cultos'),

  besamanos('Besamanos'),

  besapies('Besapiés'),

  quinarios('Quinarios'),

  triduos('Triduos'),

  pregones('Pregones'),

  traslados('Traslados'),

  mudas('Mudas'),

  desarmas('Desarmas'),

  retranqueos('Retranqueos'),

  viaCrucis('Vía crucis'),

  viaCrucisConsejo('Vía crucis Consejo'),

  eventos('Eventos'),

  guardados('Guardados');

  const EventFilter(this.label);

  final String label;

  EventType? get type => switch (this) {
    EventFilter.todas => null,
    EventFilter.guardados => null,

    EventFilter.conciertos => EventType.concierto,

    EventFilter.igualas => EventType.iguala,

    EventFilter.ensayos => EventType.ensayo,

    EventFilter.procesiones => EventType.procesion,

    EventFilter.glorias => EventType.gloria,

    EventFilter.cultos => EventType.culto,

    EventFilter.besamanos => EventType.besamanos,

    EventFilter.besapies => EventType.besapies,

    EventFilter.quinarios => EventType.quinario,

    EventFilter.triduos => EventType.triduo,

    EventFilter.pregones => EventType.pregon,

    EventFilter.traslados => EventType.traslado,

    EventFilter.mudas => EventType.muda,

    EventFilter.desarmas => EventType.desarma,

    EventFilter.retranqueos => EventType.retranqueo,

    EventFilter.viaCrucis => EventType.viaCrucis,

    EventFilter.viaCrucisConsejo => EventType.viaCrucisConsejo,

    EventFilter.eventos => EventType.evento,
  };

  bool get isBookmarkedOnly => this == EventFilter.guardados;

  bool matches(CalendarEvent event) {
    if (isBookmarkedOnly) return true;

    final filterType = type;

    if (filterType == null) return true;

    return event.type == filterType;
  }
}
