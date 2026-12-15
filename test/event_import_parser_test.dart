import 'package:cofradeo/features/calendar/utils/event_import_parser.dart';
import 'package:cofradeo/features/forums/utils/hermandad_season_acts.dart';
import 'package:cofradeo/shared/models/calendar_event.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 3);

  group('parseImportText', () {
    test('formato «Campo: valor» con hora por confirmar', () {
      const text = '''Título: Salutación a Nuestra Señora de la Soledad

Descripción: La Hermandad de los Servitas celebra el acto de salutación.

Hermandad: Los Servitas

Titular: Nuestra Señora de la Soledad

Lugar: Capilla de los Dolores

Fecha: 7 de diciembre de 2026

Hora: Por confirmar.''';
      final events = parseImportText(text, now: now);
      expect(events, hasLength(1));
      final e = events.single;
      expect(e.title, 'Salutación a Nuestra Señora de la Soledad');
      expect(e.organizer, 'Los Servitas');
      expect(e.location, 'Capilla de los Dolores');
      expect(e.type, EventType.culto);
      expect(e.date, DateTime(2026, 12, 7));
      expect(e.endDate, isNull);
      expect(e.time, '');
    });

    test('JSON de ChatGPT envuelto en ```json con rango y horas', () {
      const text = 'Aquí tienes:\n```json\n['
          '{"titulo":"Solemne Besamanos a Nuestra Señora del Carmen","tipo":"besamanos",'
          '"hermandad":"Hermandad del Carmen del Puente","fecha":"2026-12-05",'
          '"fecha_fin":"2026-12-08","hora":"10:00","hora_fin":"14:00","descripcion":"x"},'
          '{"titulo":"Vía crucis","tipo":"via_crucis","fecha":"2026-12-10","hora":"","hora_fin":""}'
          ']\n```';
      final events = parseImportText(text, now: now);
      expect(events, hasLength(2));
      expect(events[0].type, EventType.besamanos);
      expect(events[0].date, DateTime(2026, 12, 5));
      expect(events[0].endDate, DateTime(2026, 12, 8));
      expect(events[0].time, '10:00');
      expect(events[0].endTime, '14:00');
      expect(events[1].type, EventType.viaCrucis);
      expect(events[1].time, '');
    });
  });

  group('parseImportDateRange', () {
    final cases = <String, (DateTime?, DateTime?)>{
      'Del 5 al 8 de diciembre de 2026': (DateTime(2026, 12, 5), DateTime(2026, 12, 8)),
      '5-8 de diciembre': (DateTime(2026, 12, 5), DateTime(2026, 12, 8)),
      'del 30 de noviembre al 2 de diciembre de 2026': (
        DateTime(2026, 11, 30),
        DateTime(2026, 12, 2),
      ),
      'del 28 de diciembre al 3 de enero de 2027': (
        DateTime(2026, 12, 28),
        DateTime(2027, 1, 3),
      ),
      '5/12/2026 - 8/12/2026': (DateTime(2026, 12, 5), DateTime(2026, 12, 8)),
      '7 dic 2026': (DateTime(2026, 12, 7), null),
      '3 de enero': (DateTime(2027, 1, 3), null),
      '31 de febrero de 2026': (null, null),
    };
    cases.forEach((raw, expected) {
      test(raw, () => expect(parseImportDateRange(raw, now: now), expected));
    });
  });

  group('parseImportTimes', () {
    final cases = <String, (String, String)>{
      '20h': ('20:00', ''),
      '20.30 h': ('20:30', ''),
      'de 10:00 a 14:00 horas': ('10:00', '14:00'),
      'a las 21:15': ('21:15', ''),
      'Por confirmar': ('', ''),
    };
    cases.forEach((raw, expected) {
      test(raw, () => expect(parseImportTimes(raw), expected));
    });
  });

  test('el prompt lleva fecha, tipos y hermandades', () {
    final prompt = buildChatGptEventPrompt(['Los Servitas', 'El Carmen'], now: now);
    expect(prompt, contains('Hoy es 2026-12-03'));
    expect(prompt, contains('via_crucis_consejo'));
    expect(prompt, contains('- El Carmen\n- Los Servitas'));
  });

  group('isSameImportEvent', () {
    ImportDupCandidate c({
      required String title,
      String type = 'besamanos',
      String organizer = '',
      String? topic,
      DateTime? start,
      DateTime? end,
    }) =>
        ImportDupCandidate(
          title: title,
          typeDb: type,
          organizer: organizer,
          hermandadTopicId: topic,
          startDay: start ?? DateTime(2026, 12, 5),
          endDay: end ?? DateTime(2026, 12, 8),
        );
    bool same(ImportDupCandidate a, ImportDupCandidate b) =>
        isSameImportEvent(a, b, organizerScore: organizerMatchScore);

    test('título casi igual en días que se solapan', () {
      expect(
        same(
          c(title: 'Besamanos de Nuestra Señora del Carmen'),
          c(
            title: 'Solemne Besamanos a Ntra. Sra. del Carmen',
            start: DateTime(2026, 12, 6),
            end: DateTime(2026, 12, 6),
          ),
        ),
        isTrue,
      );
    });
    test('otra virgen el mismo día no es el mismo', () {
      expect(
        same(
          c(title: 'Besamanos a Nuestra Señora del Carmen'),
          c(title: 'Besamanos a Nuestra Señora de la Soledad'),
        ),
        isFalse,
      );
    });
    test('misma hermandad y mismo tipo', () {
      expect(
        same(
          c(title: 'Besamanos', organizer: 'Hermandad del Carmen del Puente'),
          c(title: 'Devoto besamanos anual', organizer: 'Carmen del Puente'),
        ),
        isTrue,
      );
    });
    test('otro día no es el mismo', () {
      expect(
        same(
          c(title: 'Besamanos del Carmen'),
          c(
            title: 'Besamanos del Carmen',
            start: DateTime(2026, 12, 20),
            end: DateTime(2026, 12, 20),
          ),
        ),
        isFalse,
      );
    });
    test('misma hermandad el mismo día avisa aunque cambie el tipo', () {
      expect(
        same(
          c(title: 'Besamanos', topic: 'x'),
          c(title: 'Función principal', type: 'culto', topic: 'x'),
        ),
        isTrue,
      );
    });
    test('distinta hermandad y distinto título no avisa', () {
      expect(
        same(
          c(title: 'Besamanos del Carmen', topic: 'x'),
          c(title: 'Función principal de la Soledad', type: 'culto', topic: 'y'),
        ),
        isFalse,
      );
    });
  });

  test('cualquier tipo puede durar varios días', () {
    for (final t in EventType.values) {
      expect(t.allowsDateSpan, isTrue, reason: t.name);
    }
  });

  test('JSON con saltos de línea reales dentro de una cadena', () {
    const text = '```json\n[{"titulo":"Triduo","descripcion":"Línea 1\nLínea 2","fecha":"2026-12-05"}]\n```';
    final events = parseImportText(text, now: now);
    expect(events, hasLength(1));
    expect(events.single.description, 'Línea 1\nLínea 2');
  });
}
