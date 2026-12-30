import 'package:cofradeo/features/cuaresma/utils/live_act_copy.dart';
import 'package:cofradeo/features/forums/utils/hermandad_season_profile.dart';
import 'package:cofradeo/shared/models/calendar_event.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const base = HermandadSeasonProfile.defaults; // Cristo y Virgen · 1 ensayo

  test('un 3º ensayo amplía el número de ensayos', () {
    final w = base.widenedFor(typeDb: 'ensayo', paso: SeasonPaso.ambos, seasonN: 3);
    expect(w?.ensayoCount, 3);
    expect(w?.ensayoSplit, isFalse);
  });

  test('un ensayo solo de la Virgen separa los ensayos por paso', () {
    final w = base.widenedFor(typeDb: 'ensayo', paso: SeasonPaso.virgen, seasonN: 1);
    expect(w?.ensayoSplit, isTrue);
  });

  test('una igualá solo del Cristo separa las igualás', () {
    final w = base.widenedFor(typeDb: 'iguala', paso: SeasonPaso.cristo);
    expect(w?.igualaSplit, isTrue);
  });

  test('si ya cuadra, no cambia nada', () {
    expect(base.widenedFor(typeDb: 'ensayo', paso: SeasonPaso.ambos, seasonN: 1), isNull);
    expect(base.widenedFor(typeDb: 'muda', paso: SeasonPaso.virgen), isNull);
  });

  test('solo Cristo y aparece la Virgen → Cristo y Virgen', () {
    const soloCristo = HermandadSeasonProfile(pasosLayout: HermandadPasosLayout.cristo);
    final w = soloCristo.widenedFor(typeDb: 'ensayo', paso: SeasonPaso.virgen, seasonN: 1);
    expect(w?.pasosLayout, HermandadPasosLayout.cristoVirgen);
    expect(w?.ensayoSplit, isTrue);
  });

  test('textos del directo según el acto', () {
    expect(liveActCopy(EventType.procesion).composeHint, '¿Por dónde va ahora la procesión?');
    expect(liveActCopy(EventType.besamanos).composeHint, '¿Cómo está el besamanos? Ambiente, colas…');
    expect(liveActCopy(EventType.procesion).finished, 'Procesión finalizada');
    expect(liveActCopy(EventType.triduo).finished, 'Triduo finalizado');
  });
}
