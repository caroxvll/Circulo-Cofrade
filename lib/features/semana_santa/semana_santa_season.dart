import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/minute_clock.dart';
import '../calendar/utils/holy_week_countdown.dart';
import '../forums/season_hub_settings_provider.dart';
import 'data/ss_live_gate_repository.dart';

/// Viernes de Dolores = Domingo de Pascua − 9 días. Desde aquí la app pasa a
/// modo Semana Santa (sustituye a Cuaresma).
const semanaSantaStartOffsetFromEaster = -9;

/// Días de calendario de [from] a [to], sin el desfase del cambio de hora
/// (el último domingo de marzo un día local dura 23 h).
int calendarDaysBetween(DateTime from, DateTime to) =>
    DateTime.utc(to.year, to.month, to.day)
        .difference(DateTime.utc(from.year, from.month, from.day))
        .inDays;

/// Primer día de Semana Santa (Viernes de Dolores) del año litúrgico de [today]:
/// si ya pasó la Pascua de este año, el del año siguiente.
DateTime semanaSantaStart(DateTime today) {
  final day = DateTime(today.year, today.month, today.day);
  var easter = easterSunday(day.year);
  if (day.isAfter(easter)) easter = easterSunday(day.year + 1);
  return addCalendarDays(easter, semanaSantaStartOffsetFromEaster);
}

/// Nombre del día de Semana Santa por fecha (de Viernes de Dolores a
/// Resurrección). La Madrugá son las primeras horas del Viernes Santo.
String? holyWeekDayLabel(DateTime now) {
  final easter = easterSunday(now.year);
  final offset = calendarDaysBetween(easter, now);
  return switch (offset) {
    -9 => 'Viernes de Dolores',
    -8 => 'Sábado de Pasión',
    -7 => 'Domingo de Ramos',
    -6 => 'Lunes Santo',
    -5 => 'Martes Santo',
    -4 => 'Miércoles Santo',
    -3 => 'Jueves Santo',
    -2 => now.hour < 7 ? 'Madrugá' : 'Viernes Santo',
    -1 => 'Sábado Santo',
    0 => 'Domingo de Resurrección',
    _ => null,
  };
}

/// Estado de Semana Santa para toda la app (Foros, Para ti, barra inferior).
class SemanaSantaSeason {
  const SemanaSantaSeason({
    required this.active,
    required this.live,
    required this.year,
    this.dayLabel,
  });

  static const inactive = SemanaSantaSeason(active: false, live: false, year: 0);

  /// Toca mostrar Semana Santa como lo principal: de Viernes de Dolores a
  /// Resurrección, o forzada abierta desde Junta → Temporada.
  final bool active;

  /// El en directo admite avisos ahora mismo (jornada abierta).
  final bool live;

  /// Año de la Semana Santa (para «Semana Santa 2027»).
  final int year;

  /// «Martes Santo», «Madrugá»… `null` si no se sabe.
  final String? dayLabel;
}

/// Junta → Temporada manda: cerrada oculta todo; abierta lo muestra aunque no
/// sea la fecha. En automático, por fechas (o si una jornada está abierta).
SemanaSantaSeason resolveSemanaSantaSeason({
  required DateTime now,
  required SeasonHubSettings settings,
  SsLiveGateState? gate,
}) {
  if (settings.semanaSanta == SeasonHubMode.closed) {
    return SemanaSantaSeason.inactive;
  }

  final today = DateTime(now.year, now.month, now.day);
  final start = semanaSantaStart(today);
  final easter = addCalendarDays(start, -semanaSantaStartOffsetFromEaster);
  final inDates = !today.isBefore(start) && !today.isAfter(easter);

  // Sin el SQL de jornadas el gate responde «abierto» siempre: ahí solo vale
  // dentro de las fechas, para no encender Semana Santa en pleno verano.
  final gateOpen = gate?.isOpen == true && (gate!.settingsLoaded || inDates);
  final forced = settings.semanaSanta == SeasonHubMode.open;
  final active = forced || inDates || gateOpen;
  if (!active) return SemanaSantaSeason.inactive;

  final gateDay = gate?.activeDay?.label.trim();
  final dayLabel = (gateDay != null && gateDay.isNotEmpty)
      ? gateDay
      : forced
          ? settings.effectiveSemanaSantaDay(null)
          : holyWeekDayLabel(now);

  return SemanaSantaSeason(
    active: true,
    live: gateOpen,
    year: easter.year,
    dayLabel: dayLabel,
  );
}

final semanaSantaSeasonProvider = Provider.autoDispose<SemanaSantaSeason>((ref) {
  final now = ref.watch(minuteClockProvider).asData?.value ?? DateTime.now();
  final settings =
      ref.watch(seasonHubSettingsProvider).value ?? const SeasonHubSettings();
  // .value conserva el último estado mientras se recarga (sin parpadeos).
  final gate = ref.watch(ssLiveGateProvider).value;
  return resolveSemanaSantaSeason(now: now, settings: settings, gate: gate);
});
