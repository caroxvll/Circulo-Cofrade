/// Informes de fallos (Sentry) vía `--dart-define-from-file=env.json`.
/// Sin `SENTRY_DSN` la app arranca igual y no envía nada.
abstract final class SentryConfig {
  static const dsn = String.fromEnvironment('SENTRY_DSN', defaultValue: '');

  /// `production` (PROD) o `pre`. Separa los fallos de cada entorno.
  static const environment = String.fromEnvironment(
    'SENTRY_ENVIRONMENT',
    defaultValue: 'production',
  );

  static bool get isConfigured => dsn.trim().isNotEmpty;
}
