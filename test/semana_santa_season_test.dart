import 'package:cofradeo/features/forums/season_hub_settings_provider.dart';
import 'package:cofradeo/features/semana_santa/data/ss_live_gate_repository.dart';
import 'package:cofradeo/features/semana_santa/semana_santa_season.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Pascua 2027: 28 de marzo → Viernes de Dolores 19, Ramos 21.
  const auto = SeasonHubSettings();

  SemanaSantaSeason at(
    DateTime now, {
    SeasonHubSettings settings = auto,
    SsLiveGateState? gate,
  }) =>
      resolveSemanaSantaSeason(now: now, settings: settings, gate: gate);

  test('Viernes de Dolores calculado desde Pascua', () {
    expect(semanaSantaStart(DateTime(2027, 1, 10)), DateTime(2027, 3, 19));
    // Pasada la Pascua, la del año siguiente (Pascua 2028: 16 de abril).
    expect(semanaSantaStart(DateTime(2027, 4, 2)), DateTime(2028, 4, 7));
  });

  test('nombre del día por fecha', () {
    expect(holyWeekDayLabel(DateTime(2027, 3, 18)), isNull);
    expect(holyWeekDayLabel(DateTime(2027, 3, 19, 12)), 'Viernes de Dolores');
    expect(holyWeekDayLabel(DateTime(2027, 3, 21, 12)), 'Domingo de Ramos');
    expect(holyWeekDayLabel(DateTime(2027, 3, 26, 3)), 'Madrugá');
    expect(holyWeekDayLabel(DateTime(2027, 3, 26, 18)), 'Viernes Santo');
    expect(holyWeekDayLabel(DateTime(2027, 3, 28, 10)), 'Domingo de Resurrección');
    expect(holyWeekDayLabel(DateTime(2027, 3, 29)), isNull);
  });

  test('automático: activa de Viernes de Dolores a Resurrección', () {
    expect(at(DateTime(2027, 3, 18, 23)).active, isFalse);
    final dolores = at(DateTime(2027, 3, 19, 9));
    expect(dolores.active, isTrue);
    expect(dolores.year, 2027);
    expect(dolores.dayLabel, 'Viernes de Dolores');
    expect(dolores.live, isFalse);
    expect(at(DateTime(2027, 3, 28, 22)).active, isTrue);
    expect(at(DateTime(2027, 3, 29, 9)).active, isFalse);
  });

  test('jornada abierta: en directo y con su nombre', () {
    final gate = SsLiveGateState(
      isOpen: true,
      activeDay: SsLiturgicalDay(
        dayKey: 'martes-santo',
        label: 'Martes Santo',
        year: 2027,
        startsAt: DateTime(2027, 3, 23, 12),
        endsAt: DateTime(2027, 3, 24, 3),
        forceState: 'auto',
        isOpen: true,
      ),
    );
    final s = at(DateTime(2027, 3, 23, 18), gate: gate);
    expect(s.live, isTrue);
    expect(s.dayLabel, 'Martes Santo');
  });

  test('sin SQL de jornadas (gate «abierto» por defecto) no enciende en verano', () {
    const fallback = SsLiveGateState(isOpen: true, settingsLoaded: false);
    expect(at(DateTime(2027, 7, 1), gate: fallback).active, isFalse);
    expect(at(DateTime(2027, 3, 22, 18), gate: fallback).live, isTrue);
  });

  test('Junta: cerrada oculta, abierta fuerza con el día manual', () {
    const closed = SeasonHubSettings(semanaSanta: SeasonHubMode.closed);
    expect(at(DateTime(2027, 3, 23, 18), settings: closed).active, isFalse);

    const open = SeasonHubSettings(
      semanaSanta: SeasonHubMode.open,
      semanaSantaManualDay: 'Jueves Santo',
    );
    final forced = at(DateTime(2027, 1, 10), settings: open);
    expect(forced.active, isTrue);
    expect(forced.dayLabel, 'Jueves Santo');
    expect(forced.year, 2027);
  });
}
