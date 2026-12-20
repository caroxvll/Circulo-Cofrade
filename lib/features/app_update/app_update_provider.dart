import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/supabase/supabase_bootstrap.dart';

/// Claves de `app_config` (ver supabase/app_update_config.sql).
/// Valores tipo `1.0.2` o `1.0.2+48` (el `+build` es opcional).
const appMinVersionKey = 'app_min_version';
const appLatestVersionKey = 'app_latest_version';
const appStoreUrlIosKey = 'app_store_url_ios';
const appStoreUrlAndroidKey = 'app_store_url_android';

const _defaultAndroidStoreUrl =
    'https://play.google.com/store/apps/details?id=com.cofradeo.cofradeo';

enum AppUpdateLevel {
  /// Al día (o no se pudo comprobar: nunca se bloquea por un fallo de red).
  none,

  /// Hay versión nueva: aviso que se puede cerrar.
  optional,

  /// Por debajo de la mínima: hay que actualizar para seguir.
  required,
}

class AppUpdateStatus {
  const AppUpdateStatus({
    required this.level,
    this.installed = '',
    this.latest = '',
    this.storeUrl,
  });

  static const upToDate = AppUpdateStatus(level: AppUpdateLevel.none);

  final AppUpdateLevel level;
  final String installed;

  /// Versión a la que invitamos (para recordar si ya se cerró el aviso).
  final String latest;
  final String? storeUrl;
}

/// `1.0.2+48` → [1, 0, 2, 48]. El build es null si no viene.
({List<int> semver, int? build})? parseAppVersion(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final plus = text.split('+');
  final parts = plus.first.split('.');
  final semver = <int>[];
  for (var i = 0; i < 3; i++) {
    final value = i < parts.length ? int.tryParse(parts[i].trim()) : 0;
    if (value == null) return null;
    semver.add(value);
  }
  final build = plus.length > 1 ? int.tryParse(plus[1].trim()) : null;
  return (semver: semver, build: build);
}

/// true si [installed] es más antigua que [target]. Si [target] no trae
/// build, solo se compara `x.y.z`.
@visibleForTesting
bool isOlderVersion({
  required String installedVersion,
  required int? installedBuild,
  required String target,
}) {
  final want = parseAppVersion(target);
  final have = parseAppVersion(installedVersion);
  if (want == null || have == null) return false;
  for (var i = 0; i < 3; i++) {
    if (have.semver[i] != want.semver[i]) {
      return have.semver[i] < want.semver[i];
    }
  }
  final wantBuild = want.build;
  if (wantBuild == null || installedBuild == null) return false;
  return installedBuild < wantBuild;
}

final appUpdateStatusProvider = FutureProvider<AppUpdateStatus>((ref) async {
  // La web siempre sirve la última versión.
  if (kIsWeb) return AppUpdateStatus.upToDate;
  final isIos = defaultTargetPlatform == TargetPlatform.iOS;
  final isAndroid = defaultTargetPlatform == TargetPlatform.android;
  if (!isIos && !isAndroid) return AppUpdateStatus.upToDate;

  final client = SupabaseBootstrap.client;
  if (client == null) return AppUpdateStatus.upToDate;

  try {
    final info = await PackageInfo.fromPlatform();
    final rows = await client
        .from('app_config')
        .select('key, value')
        .inFilter('key', [
          appMinVersionKey,
          appLatestVersionKey,
          appStoreUrlIosKey,
          appStoreUrlAndroidKey,
        ]);
    final config = <String, String>{
      for (final row in rows)
        if (row['key'] is String && row['value'] is String)
          row['key'] as String: (row['value'] as String).trim(),
    };

    final storeUrl = isIos
        ? config[appStoreUrlIosKey]
        : (config[appStoreUrlAndroidKey]?.isNotEmpty == true
              ? config[appStoreUrlAndroidKey]
              : _defaultAndroidStoreUrl);
    final build = int.tryParse(info.buildNumber);
    final min = config[appMinVersionKey] ?? '';
    final latest = config[appLatestVersionKey] ?? '';
    final installed = '${info.version}+${info.buildNumber}';

    if (min.isNotEmpty &&
        isOlderVersion(
          installedVersion: info.version,
          installedBuild: build,
          target: min,
        )) {
      return AppUpdateStatus(
        level: AppUpdateLevel.required,
        installed: installed,
        latest: latest.isNotEmpty ? latest : min,
        storeUrl: storeUrl,
      );
    }
    if (latest.isNotEmpty &&
        isOlderVersion(
          installedVersion: info.version,
          installedBuild: build,
          target: latest,
        )) {
      return AppUpdateStatus(
        level: AppUpdateLevel.optional,
        installed: installed,
        latest: latest,
        storeUrl: storeUrl,
      );
    }
    return AppUpdateStatus.upToDate;
  } catch (error) {
    debugPrint('Comprobación de versión: $error');
    return AppUpdateStatus.upToDate;
  }
});
