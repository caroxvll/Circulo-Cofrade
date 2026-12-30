import 'package:cofradeo/app.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Pruebas de humo de la app en modo sin backend (datos de ejemplo):
/// cada pestaña principal abre sin errores de pintado (desbordes, excepciones)
/// y enseña lo básico. Si una pantalla se rompe, salta aquí.

Future<void> _openApp(WidgetTester tester) async {
  await tester.pumpWidget(const ProviderScope(child: CofradeoApp()));
  await tester.pumpAndSettle();
}

/// Comunidad tiene animaciones continuas (punto «en directo», esqueletos de
/// carga): pumpAndSettle no terminaría nunca. Se espera un tiempo fijo.
Future<void> _tapTab(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).last);
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

/// Algunos widgets dejan temporizadores cortos (visibilidad, animaciones).
Future<void> _drainTimers(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 1500));
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await initializeDateFormatting('es', null);
  });

  testWidgets('Círculo Cofrade abre en Calendario con la barra de pestañas', (tester) async {
    await _openApp(tester);

    for (final tab in ['Calendario', 'Noticias', 'Comunidad', 'Notificaciones', 'Perfil']) {
      expect(find.text(tab), findsWidgets, reason: 'Falta la pestaña $tab');
    }
    await _drainTimers(tester);
  });

  testWidgets('Al pulsar un día muestra su evento', (tester) async {
    await _openApp(tester);

    // Con el dataset de ejemplo, el día 23 tiene eventos.
    await tester.tap(find.text('23').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Traslado del Cristo').first);
    await tester.pumpAndSettle();

    expect(find.text('Traslado del Cristo'), findsWidgets);
    await _drainTimers(tester);
  });

  testWidgets('Comunidad abre con Para ti, Siguiendo y Foros', (tester) async {
    await _openApp(tester);
    await _tapTab(tester, 'Comunidad');

    expect(find.text('Para ti'), findsWidgets);
    expect(find.text('Siguiendo'), findsWidgets);
    expect(find.text('Foros'), findsWidgets);
    await _drainTimers(tester);
  });

  testWidgets('Noticias abre sin errores', (tester) async {
    await _openApp(tester);
    await _tapTab(tester, 'Noticias');

    expect(find.text('Noticias'), findsWidgets);
    await _drainTimers(tester);
  });

  testWidgets('Notificaciones abre sin errores', (tester) async {
    await _openApp(tester);
    await _tapTab(tester, 'Notificaciones');

    expect(find.text('Notificaciones'), findsWidgets);
    await _drainTimers(tester);
  });

  testWidgets('Perfil sin sesión no muestra datos de ejemplo y ofrece entrar', (tester) async {
    await _openApp(tester);
    await _tapTab(tester, 'Perfil');

    expect(find.textContaining('INICIAR SESIÓN'), findsOneWidget);
    expect(find.text('Hermandad Sevilla'), findsNothing);
    await _drainTimers(tester);
  });

  testWidgets('Se puede ir y volver entre pestañas', (tester) async {
    await _openApp(tester);

    for (final tab in ['Comunidad', 'Noticias', 'Calendario', 'Notificaciones', 'Comunidad']) {
      await _tapTab(tester, tab);
    }
    expect(find.text('Para ti'), findsWidgets);
    await _drainTimers(tester);
  });
}
