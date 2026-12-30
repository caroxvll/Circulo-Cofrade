import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// Registra un error que la app ha capturado y gestionado (el usuario ve un
/// «No se pudo…»), para enterarnos del motivo real en Sentry.
///
/// No hace nada visible ni lanza nada. Sin Sentry activo (local, sin DSN)
/// solo lo escribe en la consola de depuración.
void reportError(Object error, StackTrace? stack, {required String where}) {
  debugPrint('[$where] $error');
  if (kDebugMode) return;
  // Si Sentry no está iniciado, esta llamada no hace nada.
  Sentry.captureException(
    error,
    stackTrace: stack,
    withScope: (scope) => scope.setTag('where', where),
  );
}
