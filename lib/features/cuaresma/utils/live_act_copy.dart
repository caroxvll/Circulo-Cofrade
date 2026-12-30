import '../../../shared/models/calendar_event.dart';

/// Textos del directo según el acto: no es lo mismo «¿por dónde va la
/// procesión?» que «¿cómo está el besamanos?».
class LiveActCopy {
  const LiveActCopy({
    required this.noun,
    this.feminine = false,
    this.moves = false,
  });

  /// «ensayo», «procesión», «besamanos»…
  final String noun;
  final bool feminine;

  /// Recorre la calle (ensayo, procesión, traslado…) o está quieto (besamanos,
  /// triduo…). Cambia lo que se pide al publicar.
  final bool moves;

  /// «el ensayo» / «la procesión».
  String get the => feminine ? 'la $noun' : 'el $noun';

  String get _capitalNoun => noun[0].toUpperCase() + noun.substring(1);

  /// «Ensayo finalizado» / «Procesión finalizada».
  String get finished => '$_capitalNoun ${feminine ? 'finalizada' : 'finalizado'}';

  /// «Este ensayo ya terminó» / «Esta procesión ya terminó».
  String get alreadyEnded => '${feminine ? 'Esta' : 'Este'} $noun ya terminó.';

  String get composeHint => moves
      ? '¿Por dónde va ahora $the?'
      : '¿Cómo está $the? Ambiente, colas…';

  String get scheduledHint => moves
      ? 'Calle, esquina o punto del recorrido…'
      : 'Ambiente, colas, horarios…';

  String get firstPostTitle => moves
      ? 'Sé el primero en situar $the'
      : 'Sé el primero en contar cómo está';

  String get liveTip => moves
      ? 'Comparte calle, esquina o punto del recorrido.'
      : 'Cuenta el ambiente, las colas o cualquier novedad.';

  String get emptyTextError =>
      moves ? 'Escribe por dónde va $the' : 'Escribe qué está pasando';

  String get locationPrompt => moves
      ? 'Activa la ubicación para compartir dónde está $the'
      : 'Activa la ubicación para compartir dónde estás';
}

LiveActCopy liveActCopy(EventType type) => switch (type) {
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
      EventType.triduo => const LiveActCopy(noun: 'triduo'),
      EventType.quinario => const LiveActCopy(noun: 'quinario'),
      EventType.besamanos => const LiveActCopy(noun: 'besamanos'),
      EventType.besapies => const LiveActCopy(noun: 'besapiés'),
      EventType.culto => const LiveActCopy(noun: 'culto'),
      EventType.concierto => const LiveActCopy(noun: 'concierto'),
      EventType.pregon => const LiveActCopy(noun: 'pregón'),
      EventType.evento => const LiveActCopy(noun: 'acto'),
    };
