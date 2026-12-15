import 'dart:convert';

import '../../../shared/models/calendar_event.dart';

/// Evento interpretado desde el JSON de ChatGPT o desde texto «Campo: valor».
///
/// Es la versión Dart de `admin-web/src/app/pages/events/event-import.parser.ts`:
/// si cambias reglas o el prompt, cámbialos en los dos sitios.
class ParsedImportEvent {
  ParsedImportEvent({
    required this.title,
    required this.description,
    required this.organizer,
    required this.titular,
    required this.location,
    required this.type,
    required this.date,
    required this.endDate,
    required this.time,
    required this.endTime,
    required this.rawDate,
    required this.rawTime,
  });

  final String title;
  final String description;
  final String organizer;
  final String titular;
  final String location;
  final EventType type;

  /// Día de inicio (sin hora) o null si no se pudo leer.
  final DateTime? date;

  /// Último día si es un rango («del 5 al 8 de diciembre»).
  final DateTime? endDate;

  /// `HH:mm` o '' si está por confirmar.
  final String time;
  final String endTime;
  final String rawDate;
  final String rawTime;
}

enum _Field { title, description, organizer, titular, location, date, time, type }

const _textAliases = <String, _Field>{
  'titulo': _Field.title,
  'nombre': _Field.title,
  'descripcion': _Field.description,
  'subtitulo': _Field.description,
  'hermandad': _Field.organizer,
  'organizador': _Field.organizer,
  'organiza': _Field.organizer,
  'cofradia': _Field.organizer,
  'titular': _Field.titular,
  'titulares': _Field.titular,
  'lugar': _Field.location,
  'ubicacion': _Field.location,
  'sitio': _Field.location,
  'fecha': _Field.date,
  'dia': _Field.date,
  'hora': _Field.time,
  'horario': _Field.time,
  'tipo': _Field.type,
};

/// Claves del JSON. `fecha_fin` y `hora_fin` se tratan aparte.
const _jsonAliases = <String, String>{
  'titulo': 'title',
  'title': 'title',
  'nombre': 'title',
  'descripcion': 'description',
  'description': 'description',
  'tipo': 'type',
  'type': 'type',
  'hermandad': 'organizer',
  'organizador': 'organizer',
  'organizer': 'organizer',
  'titular': 'titular',
  'titulares': 'titular',
  'lugar': 'location',
  'location': 'location',
  'fecha': 'date',
  'fecha_inicio': 'date',
  'date': 'date',
  'fecha_fin': 'endDate',
  'hasta': 'endDate',
  'end_date': 'endDate',
  'hora': 'time',
  'hora_inicio': 'time',
  'time': 'time',
  'hora_fin': 'endTime',
  'end_time': 'endTime',
};

const _months = <String, int>{
  'enero': 1,
  'febrero': 2,
  'marzo': 3,
  'abril': 4,
  'mayo': 5,
  'junio': 6,
  'julio': 7,
  'agosto': 8,
  'septiembre': 9,
  'setiembre': 9,
  'octubre': 10,
  'noviembre': 11,
  'diciembre': 12,
};

const _typeKeywords = <(EventType, List<String>)>[
  (EventType.viaCrucisConsejo, ['via crucis del consejo', 'via crucis oficial']),
  (EventType.viaCrucis, ['via crucis', 'viacrucis']),
  (EventType.besamanos, ['besamanos', 'besamano']),
  (EventType.besapies, ['besapies', 'besapie']),
  (EventType.quinario, ['quinario']),
  (EventType.triduo, ['triduo']),
  (EventType.pregon, ['pregon', 'exaltacion']),
  (EventType.concierto, ['concierto', 'certamen']),
  (EventType.traslado, ['traslado']),
  (EventType.procesion, ['procesion', 'estacion de penitencia']),
  (EventType.gloria, ['gloria', 'rosario de la aurora', 'salida extraordinaria']),
  (EventType.ensayo, ['ensayo']),
  (EventType.iguala, ['iguala']),
  (EventType.muda, ['muda']),
  (EventType.desarma, ['desarma']),
  (EventType.retranqueo, ['retranqueo']),
  (
    EventType.culto,
    [
      'salutacion',
      'funcion',
      'misa',
      'eucaristia',
      'novena',
      'septenario',
      'octavario',
      'vigilia',
      'adoracion',
      'jubileo',
    ],
  ),
];

String normalizeImportText(String value) {
  const from = 'áàäâãéèëêíìïîóòöôõúùüûñçÁÀÄÂÃÉÈËÊÍÌÏÎÓÒÖÔÕÚÙÜÛÑÇ';
  const to = 'aaaaaeeeeiiiiooooouuuuncAAAAAEEEEIIIIOOOOOUUUUNC';
  final buffer = StringBuffer();
  for (final rune in value.runes) {
    final ch = String.fromCharCode(rune);
    final i = from.indexOf(ch);
    buffer.write(i >= 0 ? to[i] : ch);
  }
  return buffer.toString().toLowerCase().trim();
}

/// Interpreta el texto pegado: primero intenta JSON (ChatGPT) y si no, «Campo: valor».
List<ParsedImportEvent> parseImportText(String raw, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final fromJson = _parseJson(raw, today);
  if (fromJson != null) return fromJson;

  final blocks = <Map<_Field, String>>[];
  Map<_Field, String>? current;
  _Field? lastKey;
  final labelRe = RegExp(r'^[-•*·]?\s*([A-Za-zÁÉÍÓÚÜÑáéíóúüñ ]{2,20})\s*:\s*(.*)$');

  for (final rawLine in raw.replaceAll('\r', '').split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    if (RegExp(r'^[-–—=_*·•]{3,}$').hasMatch(line)) {
      current = null;
      lastKey = null;
      continue;
    }
    final match = labelRe.firstMatch(line);
    final key = match == null ? null : _textAliases[normalizeImportText(match.group(1)!)];
    if (key != null) {
      final value = match!.group(2)!.trim();
      if (current == null || key == _Field.title || current.containsKey(key)) {
        current = {};
        blocks.add(current);
      }
      current[key] = value;
      lastKey = key;
      continue;
    }
    if (current != null && lastKey != null) {
      final prev = current[lastKey] ?? '';
      final sep = lastKey == _Field.description ? '\n' : ' ';
      current[lastKey] = prev.isEmpty ? line : '$prev$sep$line';
    }
  }

  return [
    for (final b in blocks)
      if (b.values.any((v) => v.trim().isNotEmpty)) _toParsed(b, today),
  ];
}

List<ParsedImportEvent>? _parseJson(String raw, DateTime today) {
  final decoded = _extractJson(raw);
  if (decoded == null) return null;
  List<dynamic> list;
  if (decoded is List) {
    list = decoded;
  } else if (decoded is Map) {
    final inner = decoded.values.whereType<List>().firstOrNull;
    list = inner ?? [decoded];
  } else {
    return null;
  }

  final out = <ParsedImportEvent>[];
  for (final item in list) {
    if (item is! Map) continue;
    final fields = <String, String>{};
    item.forEach((k, v) {
      final key = _jsonAliases[normalizeImportText('$k').replaceAll(RegExp(r'[\s-]+'), '_')];
      if (key == null || v == null) return;
      fields[key] = v is List ? v.map((e) => '$e').join(', ') : '$v'.trim();
    });
    final block = <_Field, String>{
      if (fields['title'] != null) _Field.title: fields['title']!,
      if (fields['description'] != null) _Field.description: fields['description']!,
      if (fields['organizer'] != null) _Field.organizer: fields['organizer']!,
      if (fields['titular'] != null) _Field.titular: fields['titular']!,
      if (fields['location'] != null) _Field.location: fields['location']!,
      if (fields['type'] != null) _Field.type: fields['type']!,
      if (fields['date'] != null) _Field.date: fields['date']!,
      if (fields['time'] != null) _Field.time: fields['time']!,
    };
    final date = fields['date'] ?? '';
    final endDate = fields['endDate'] ?? '';
    if (date.isNotEmpty && endDate.isNotEmpty && endDate != date) {
      block[_Field.date] = '$date al $endDate';
    }
    final time = fields['time'] ?? '';
    final endTime = fields['endTime'] ?? '';
    if (endTime.isNotEmpty && time.isNotEmpty && !isTbdImport(time)) {
      block[_Field.time] = '$time a $endTime';
    }
    if (block.values.any((v) => v.trim().isNotEmpty)) out.add(_toParsed(block, today));
  }
  return out;
}

Object? _extractJson(String text) {
  final fenced = RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false).firstMatch(text);
  final candidate = (fenced != null ? fenced.group(1)! : text).trim();
  final start = candidate.indexOf(RegExp(r'[\[{]'));
  if (start == -1) return null;
  final end = candidate.lastIndexOf(candidate[start] == '[' ? ']' : '}');
  if (end <= start) return null;
  final slice = candidate.substring(start, end + 1);
  try {
    return jsonDecode(slice);
  } catch (_) {
    // Copiado a mano, a veces llegan saltos de línea reales dentro de las cadenas.
    try {
      return jsonDecode(_escapeRawNewlinesInStrings(slice));
    } catch (_) {
      return null;
    }
  }
}

/// Cambia saltos de línea y tabuladores literales dentro de cadenas JSON por \n y \t.
String _escapeRawNewlinesInStrings(String json) {
  final out = StringBuffer();
  var inString = false;
  var escaped = false;
  for (final rune in json.runes) {
    final ch = String.fromCharCode(rune);
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch == r'\') {
        escaped = true;
      } else if (ch == '"') {
        inString = false;
      } else if (ch == '\n') {
        out.write(r'\n');
        continue;
      } else if (ch == '\r') {
        continue;
      } else if (ch == '\t') {
        out.write(r'\t');
        continue;
      }
    } else if (ch == '"') {
      inString = true;
    }
    out.write(ch);
  }
  return out.toString();
}

ParsedImportEvent _toParsed(Map<_Field, String> b, DateTime today) {
  final title = _clean(b[_Field.title]);
  final description = (b[_Field.description] ?? '').trim();
  final rawDate = _clean(b[_Field.date]);
  final rawTime = _clean(b[_Field.time]);
  final range = parseImportDateRange(rawDate, now: today);
  final times = parseImportTimes(rawTime);
  return ParsedImportEvent(
    title: title,
    description: description,
    organizer: _clean(b[_Field.organizer]),
    titular: _clean(b[_Field.titular]),
    location: _clean(b[_Field.location]),
    type: _typeFromLabel(b[_Field.type]) ?? guessImportEventType('$title\n$description'),
    date: range.$1,
    endDate: range.$2,
    time: times.$1,
    endTime: times.$2,
    rawDate: rawDate,
    rawTime: rawTime,
  );
}

String _clean(String? value) => (value ?? '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(RegExp(r'[.\s]+$'), '')
    .trim();

bool isTbdImport(String value) {
  final n = normalizeImportText(value);
  return n.isEmpty ||
      RegExp(r'(confirmar|determinar|definir|pendiente|tbd|por fijar|\?)').hasMatch(n);
}

EventType? _typeFromLabel(String? raw) {
  final n = normalizeImportText(raw ?? '').replaceAll(RegExp(r'[\s_]+'), ' ');
  if (n.isEmpty) return null;
  for (final t in EventType.values) {
    if (n == t.dbValue.replaceAll('_', ' ') ||
        n == normalizeImportText(t.label) ||
        n == normalizeImportText(t.cellLabel)) {
      return t;
    }
  }
  return null;
}

EventType guessImportEventType(String text) {
  final n = normalizeImportText(text);
  for (final (type, words) in _typeKeywords) {
    if (words.any((w) => RegExp('\\b$w').hasMatch(n))) return type;
  }
  return EventType.evento;
}

DateTime? _validDate(int y, int m, int d) {
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  final dt = DateTime(y, m, d);
  if (dt.year != y || dt.month != m || dt.day != d) return null;
  return dt;
}

int? _monthFromWord(String word) {
  if (_months.containsKey(word)) return _months[word];
  if (word.length < 3) return null;
  for (final entry in _months.entries) {
    if (entry.key.startsWith(word)) return entry.value;
  }
  return null;
}

/// «7 de diciembre de 2026», «7 dic», «07/12/2026», «2026-12-07».
DateTime? parseImportDate(String raw, {DateTime? now}) {
  final n = normalizeImportText(raw);
  if (n.isEmpty) return null;
  final today = now ?? DateTime.now();
  int? y;
  int? m;
  int? d;

  RegExpMatch? hit = RegExp(r'(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(n);
  if (hit != null) {
    y = int.parse(hit.group(1)!);
    m = int.parse(hit.group(2)!);
    d = int.parse(hit.group(3)!);
  } else if ((hit = RegExp(r'(\d{1,2})[/.-](\d{1,2})(?:[/.-](\d{2,4}))?').firstMatch(n)) != null) {
    d = int.parse(hit!.group(1)!);
    m = int.parse(hit.group(2)!);
    y = hit.group(3) == null ? null : int.parse(hit.group(3)!);
  } else if ((hit = RegExp(r'(\d{1,2})\s*(?:de\s+)?([a-z]+)(?:\s*(?:de|del)?\s*(\d{4}))?').firstMatch(n)) !=
      null) {
    d = int.parse(hit!.group(1)!);
    m = _monthFromWord(hit.group(2)!);
    y = hit.group(3) == null ? null : int.parse(hit.group(3)!);
  }
  if (d == null || m == null) return null;
  if (y != null && y < 100) y += 2000;
  if (y == null) {
    // Sin año: el próximo que caiga (hoy incluido).
    y = today.year;
    final candidate = DateTime(y, m, d);
    if (candidate.isBefore(DateTime(today.year, today.month, today.day))) y += 1;
  }
  return _validDate(y, m, d);
}

/// Fecha simple o rango («del 5 al 8 de diciembre de 2026», «5-8 de diciembre»…).
(DateTime?, DateTime?) parseImportDateRange(String raw, {DateTime? now}) {
  final n = normalizeImportText(raw);
  if (n.isEmpty) return (null, null);
  final parts = n.split(
    RegExp(
      r'\s+(?:al|a|hasta(?:\s+el)?)\s+|\s+[-–—]\s+|(?<=^\D*\d{1,2})\s*[-–—]\s*(?=\d{1,2}\s+(?:de\s+)?[a-z])',
    ),
  );
  if (parts.length == 2) {
    final startRaw =
        parts[0].replaceFirst(RegExp(r'^(?:del|desde(?:\s+el)?|el|de)\s+'), '').trim();
    final end = parseImportDate(parts[1], now: now);
    if (end != null) {
      DateTime? start;
      final dayOnly = RegExp(r'^\D*(\d{1,2})\D*$').firstMatch(startRaw);
      if (dayOnly != null) {
        var y = end.year;
        var m = end.month;
        final d = int.parse(dayOnly.group(1)!);
        if (DateTime(y, m, d).isAfter(end)) {
          m -= 1;
          if (m == 0) {
            m = 12;
            y -= 1;
          }
        }
        start = _validDate(y, m, d);
      } else {
        final hasYear =
            RegExp(r'\d{4}|\d{1,2}[/.-]\d{1,2}[/.-]\d{2}').hasMatch(startRaw);
        start = parseImportDate(hasYear ? startRaw : '$startRaw de ${end.year}', now: now);
        if (start == null && !hasYear) {
          start = parseImportDate('$startRaw/${end.year}', now: now);
        }
        if (start != null && !hasYear && start.isAfter(end)) {
          start = DateTime(start.year - 1, start.month, start.day);
        }
      }
      if (start != null && !start.isAfter(end)) {
        return (start, start == end ? null : end);
      }
    }
  }
  return (parseImportDate(raw, now: now), null);
}

/// «20:30», «20.30 h», «20h», «de 18:00 a 21:00», «Por confirmar» → (inicio, fin).
(String, String) parseImportTimes(String raw) {
  final n = normalizeImportText(raw);
  if (isTbdImport(n)) return ('', '');
  final found = <String>[];
  final digitsOnly = n.replaceAll(RegExp(r'\D'), '');
  for (final hit in RegExp(r'(\d{1,2})(?:\s*[:.h]\s*(\d{2}))?\s*(?:h|horas|hrs)?\b').allMatches(n)) {
    if (found.length == 2) break;
    final h = int.parse(hit.group(1)!);
    final min = hit.group(2) == null ? 0 : int.parse(hit.group(2)!);
    if (h > 23 || min > 59) continue;
    if (hit.group(2) == null && !hit.group(0)!.contains('h') && digitsOnly != hit.group(1)) {
      continue;
    }
    found.add('${_pad(h)}:${_pad(min)}');
  }
  final start = found.isNotEmpty ? found[0] : '';
  final end = found.length > 1 && found[1].compareTo(start) > 0 ? found[1] : '';
  return (start, end);
}

String _pad(int n) => n.toString().padLeft(2, '0');

/// Instrucciones para ChatGPT. Mantener igual que `buildChatGptPrompt` (admin web).
String buildChatGptEventPrompt(List<String> hermandadNames, {DateTime? now}) {
  final t = now ?? DateTime.now();
  final today = '${t.year}-${_pad(t.month)}-${_pad(t.day)}';
  final types = EventType.values.map((e) => e.dbValue).join(', ');
  final names = {
    for (final n in hermandadNames)
      if (n.trim().isNotEmpty) n.trim(),
  }.toList()
    ..sort((a, b) => normalizeImportText(a).compareTo(normalizeImportText(b)));
  final list = names.isEmpty
      ? ''
      : '\nHermandades dadas de alta en Cofradeo. Si la del cartel es una de estas, escribe el nombre EXACTAMENTE así:\n${names.map((n) => '- $n').join('\n')}\n';
  return '''Te voy a pasar uno o varios carteles o textos de actos cofrades (cultos, besamanos, procesiones, conciertos, pregones…). Extrae TODOS los actos que aparezcan. Si un acto dura varios días seguidos (besamanos, besapiés, quinario, triduo, novena…), ponlo UNA sola vez con "fecha" y "fecha_fin"; los actos distintos (p. ej. la función principal tras un quinario) van por separado.

Hoy es $today. Si no se indica el año, usa la próxima fecha futura que corresponda.
$list
Devuélveme SOLO un bloque de código JSON (sin explicaciones) con un array, un objeto por acto, con estas claves:
- "titulo": nombre del acto, máximo 120 caracteres (obligatorio). Ej.: "Solemne Besamanos a Nuestra Señora del Carmen"
- "tipo": uno de estos valores exactos: $types. Si dudas, "culto" para actos religiosos y "evento" para el resto
- "hermandad": hermandad que lo organiza, o ""
- "titular": imagen titular a la que se dedica el acto, o ""
- "lugar": templo, capilla o sitio, o ""
- "fecha": AAAA-MM-DD (obligatorio)
- "fecha_fin": AAAA-MM-DD solo si dura varios días, si no ""
- "hora": HH:MM en 24 h, o "" si no aparece o está por confirmar
- "hora_fin": HH:MM o ""
- "descripcion": una o dos frases sobrias que expliquen el acto, sin inventar datos (máximo 600 caracteres)

No inventes datos: si algo no se lee bien, déjalo vacío "" para que yo lo revise.

Ejemplo de respuesta:
```json
[
  {"titulo": "Solemne Besamanos a Nuestra Señora del Carmen", "tipo": "besamanos", "hermandad": "Hermandad del Carmen", "titular": "Nuestra Señora del Carmen", "lugar": "Capilla del Carmen", "fecha": "2026-12-05", "fecha_fin": "2026-12-08", "hora": "10:00", "hora_fin": "14:00", "descripcion": "La hermandad celebra el tradicional besamanos de su titular mariana."}
]
```''';
}

// ── Repetidos ──────────────────────────────────────────────────────────────
// Misma regla que admin-web/src/app/pages/events/event-import.duplicates.ts.

/// Lo mínimo de un evento para comparar (existente o ficha del borrador).
class ImportDupCandidate {
  const ImportDupCandidate({
    required this.title,
    required this.typeDb,
    required this.organizer,
    required this.hermandadTopicId,
    required this.startDay,
    required this.endDay,
  });

  final String title;
  final String typeDb;
  final String organizer;
  final String? hermandadTopicId;
  final DateTime startDay;
  final DateTime endDay;
}

const _titleStopWords = {
  'a', 'al', 'de', 'del', 'la', 'las', 'el', 'los', 'y', 'e', 'en', 'con', 'por', 'para',
  'solemne', 'solemnes', 'tradicional', 'devoto', 'devota', 'piadoso', 'piadosa',
  'honor', 'gran', 'extraordinario', 'extraordinaria',
  'nuestra', 'nuestro', 'ntra', 'ntro', 'nra', 'senora', 'senor', 'sra', 'sr',
  'santa', 'santo', 'sta', 'sto', 'santisima', 'santisimo', 'stma', 'stmo',
  'maria', 'virgen', 'hermandad', 'hdad', 'cofradia',
};

Set<String> _titleTokens(String title) => normalizeImportText(title)
    .replaceAll(RegExp(r'[^a-z0-9ñ\s]'), ' ')
    .split(RegExp(r'\s+'))
    .where((w) => w.isNotEmpty && !_titleStopWords.contains(w))
    .toSet();

/// Títulos iguales o casi: mismas palabras clave, una contenida en la otra, o ≥ 75 % en común.
bool similarImportTitles(String a, String b) {
  final ta = _titleTokens(a);
  final tb = _titleTokens(b);
  if (ta.isEmpty || tb.isEmpty) return normalizeImportText(a) == normalizeImportText(b);
  final common = ta.intersection(tb).length;
  final smaller = ta.length < tb.length ? ta.length : tb.length;
  if (common == smaller && smaller >= 2) return true;
  if (common == ta.length && common == tb.length) return true;
  final union = ta.length + tb.length - common;
  return common / union >= 0.75;
}

bool _sameOrganizer(ImportDupCandidate a, ImportDupCandidate b, int Function(String, String) score) {
  final ta = a.hermandadTopicId?.trim() ?? '';
  final tb = b.hermandadTopicId?.trim() ?? '';
  if (ta.isNotEmpty && tb.isNotEmpty) return ta == tb;
  if (a.organizer.trim().isEmpty || b.organizer.trim().isEmpty) return false;
  return normalizeImportText(a.organizer) == normalizeImportText(b.organizer) ||
      score(a.organizer, b.organizer) > 0;
}

/// Se avisa como repetido si coinciden los días y además el título es igual o
/// muy parecido, o es de la misma hermandad (sea del tipo que sea).
/// `organizerScore` es `organizerMatchScore` (se pasa para no acoplar este
/// archivo a foros).
bool isSameImportEvent(
  ImportDupCandidate a,
  ImportDupCandidate b, {
  required int Function(String, String) organizerScore,
}) {
  final overlap = !a.startDay.isAfter(b.endDay) && !b.startDay.isAfter(a.endDay);
  if (!overlap) return false;
  if (similarImportTitles(a.title, b.title)) return true;
  return _sameOrganizer(a, b, organizerScore);
}

DateTime _localDay(DateTime d) {
  final local = d.isUtc ? d.toLocal() : d;
  return DateTime(local.year, local.month, local.day);
}

/// Un evento del calendario como candidato para comparar.
ImportDupCandidate importCandidateFromEvent(CalendarEvent e) {
  final start = _localDay(e.date);
  final span = e.spanUntil == null ? null : _localDay(e.spanUntil!);
  return ImportDupCandidate(
    title: e.title,
    typeDb: e.type.dbValue,
    organizer: e.organizerLabel ?? '',
    hermandadTopicId: e.hermandadTopicId,
    startDay: start,
    endDay: span != null && span.isAfter(start) ? span : start,
  );
}

/// Primer evento de [events] que se considera el mismo que [cand].
CalendarEvent? findDuplicateEvent(
  ImportDupCandidate cand,
  Iterable<CalendarEvent> events, {
  String? excludeId,
  required int Function(String, String) organizerScore,
}) {
  for (final e in events) {
    if (excludeId != null && e.id == excludeId) continue;
    if (isSameImportEvent(cand, importCandidateFromEvent(e), organizerScore: organizerScore)) {
      return e;
    }
  }
  return null;
}

/// «Ya existe «Título» el 05/12 a las 20:00 (pendiente de revisión).»
String duplicateEventLabel(CalendarEvent e) {
  final local = e.date.isUtc ? e.date.toLocal() : e.date;
  String two(int n) => n.toString().padLeft(2, '0');
  final pending = e.isPendingReview ? ' (pendiente de revisión)' : '';
  return 'Ya existe «${e.title}» el ${two(local.day)}/${two(local.month)}'
      ' a las ${two(local.hour)}:${two(local.minute)}$pending.';
}
