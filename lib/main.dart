import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'app.dart';
import 'core/config/sentry_config.dart';
import 'core/firebase/firebase_bootstrap.dart';
import 'core/supabase/supabase_bootstrap.dart';
import 'core/theme/app_colors.dart';
import 'core/web/url_strategy.dart';
import 'features/forums/utils/hermandad_local_assets.dart';
import 'features/forums/viewer_id_provider.dart';

Future<void> main() async {
  // Sin SENTRY_DSN (local, PRE sin configurar…) se arranca como siempre.
  if (!SentryConfig.isConfigured || kDebugMode) {
    await _bootstrapAndRun();
    return;
  }

  // Sentry primero: así también se informa de lo que falle al arrancar.
  await SentryFlutter.init((options) {
    options.dsn = SentryConfig.dsn;
    options.environment = SentryConfig.environment;
    // Solo fallos: sin medir rendimiento (ahorra cuota del plan gratis).
    options.tracesSampleRate = 0;
    // Nada de datos personales: ni IP, ni email, ni capturas de pantalla.
    options.sendDefaultPii = false;
    options.attachScreenshot = false;
    options.attachViewHierarchy = false;
  }, appRunner: _bootstrapAndRun);
}

Future<void> _bootstrapAndRun() async {
  WidgetsFlutterBinding.ensureInitialized();
  configureAppUrlStrategy();
  await initializeDateFormatting('es', null);
  await SupabaseBootstrap.initialize();
  await FirebaseBootstrap.initialize();
  // Escudos/fondos locales listos antes de abrir perfil / hermandades.
  await HermandadLocalAssets.ensureLoaded();
  // Viewer anónimo estable entre reinicios (dedupe ads).
  await ensureAnonymousViewerIdReady();

  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: AppColors.navBarBackground,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );

  runApp(
    const ProviderScope(
      child: CofradeoApp(),
    ),
  );
}
