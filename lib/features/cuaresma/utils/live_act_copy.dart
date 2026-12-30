import '../../../shared/models/calendar_event.dart';

/// Textos del hilo según el acto: no es lo mismo «¿por dónde va la
/// procesión?» (directo) que «¿qué te ha parecido el concierto?» (opiniones).
class LiveActCopy {
  const LiveActCopy({
    required this.noun,
    this.feminine = false,
    this.moves = false,
    this.opinions = false,
  });

  /// «ensayo», «procesión», «besamanos»…
  final String noun;
  final bool feminine;

  /// Recorre la calle (ensayo, procesión, traslado…). Cambia lo que se pide.
  final bool moves;

  /// Hilo de opiniones (concierto, pregón, besamanos, cultos…), no de avisos.
  final bool opinions;

  /// «el ensayo» / «la procesión».
  String get the => feminine ? 'la $noun' : 'el $noun';

  String get _capitalNoun => noun[0].toUpperCase() + noun.substring(1);

  /// Título de la sección del hilo.
  String get threadTitle => opinions ? 'Opiniones' : 'Avisos en directo';

  /// «aviso» / «opinión» (singular, plural).
  String itemNoun(int count) => opinions
      ? (count == 1 ? 'opinión' : 'opiniones')
      : (count == 1 ? 'aviso' : 'avisos');

  /// «Ensayo finalizado» / «Procesión finalizada».
  String get finished => '$_capitalNoun ${feminine ? 'finalizada' : 'finalizado'}';

  /// Barra cuando ya no se puede escribir.
  String get closedMessage => opinions
      ? 'Las opiniones de $the ya están cerradas.'
      : '$finished. Ya no se pueden publicar avisos.';

  /// «Este ensayo ya terminó» / «Esta procesión ya terminó».
  String get alreadyEnded => '${feminine ? 'Esta' : 'Este'} $noun ya terminó.';

  String get composeHint {
    if (opinions) return '¿Qué te ha parecido $the?';
    return moves ? '¿Por dónde va ahora $the?' : '¿Cómo está $the? Ambiente, colas…';
  }

  String get scheduledHint {
    if (opinions) return 'Tu opinión sobre $the…';
    return moves ? 'Calle, esquina o punto del recorrido…' : 'Ambiente, colas, horarios…';
  }

  String get firstPostTitle {
    if (opinions) return 'Sé el primero en opinar';
    return moves ? 'Sé el primero en situar $the' : 'Sé el primero en contar cómo está';
  }

  String get liveTip {
    if (opinions) return 'Cuenta qué te ha parecido: repertorio, exorno, ambiente…';
    return moves
        ? 'Comparte calle, esquina o punto del recorrido.'
        : 'Cuenta el ambiente, las colas o cualquier novedad.';
  }

  String get waitingTip => opinions
      ? 'Podrás opinar cuando empiece $the.'
      : 'Los avisos se habilitan cuando empiece $the.';

  String get emptyTextError {
    if (opinions) return 'Escribe tu opinión';
    return moves ? 'Escribe por dónde va $the' : 'Escribe qué está pasando';
  }

  String get locationPrompt => moves
      ? 'Activa la ubicación para compartir dónde está $the'
      : 'Activa la ubicación para compartir dónde estás';
}

LiveActCopy liveActCopy(EventType type) {
  final opinions = type.isOpinionThread;
  return switch (type) {
    EventType.ensayo => const LiveActCopy(noun: 'ensayo', moves: true),
    EventType.procesion ||
    EventType.gloria =>
      const LiveActCopy(noun: 'procesión', feminine: true, moves: true),
    EventType.traslado => const LiveActCopy(noun: 'traslado', moves: true),
    EventType.viaCrucis ||
    EventType.viaCrucisConsejo =>
      const LiveActCopy(noun: 'vía crucis', moves: true),
    EventType.iguala => const LiveActCopy(noun: 'igualá', feminine: true),
    EventType.muda => const LiveActCopy(noun: 'muda', feminine: true),
    EventType.retranqueo => const LiveActCopy(noun: 'retranqueo'),
    EventType.desarma => const LiveActCopy(noun: 'desarmá', feminine: true),
    EventType.triduo => LiveActCopy(noun: 'triduo', opinions: opinions),
    EventType.quinario => LiveActCopy(noun: 'quinario', opinions: opinions),
    EventType.besamanos => LiveActCopy(noun: 'besamanos', opinions: opinions),
    EventType.besapies => LiveActCopy(noun: 'besapiés', opinions: opinions),
    EventType.culto => const LiveActCopy(noun: 'culto'),
    EventType.concierto => LiveActCopy(noun: 'concierto', opinions: opinions),
    EventType.pregon => LiveActCopy(noun: 'pregón', opinions: opinions),
    EventType.evento => const LiveActCopy(noun: 'acto'),
  };
}
