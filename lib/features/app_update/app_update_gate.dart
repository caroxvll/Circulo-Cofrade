import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_branding.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_logo.dart';
import 'app_update_provider.dart';

const _dismissedKey = 'app_update_dismissed_version';
const _iosSearchFallback =
    'https://apps.apple.com/es/search?term=C%C3%ADrculo%20Cofrade';

/// Envuelve toda la app (MaterialApp.builder):
/// · versión por debajo de la mínima → pantalla «Actualiza para seguir»;
/// · hay una más nueva → aviso abajo que se puede cerrar (una vez por versión).
/// Se vuelve a comprobar al volver a la app desde segundo plano.
class AppUpdateGate extends ConsumerStatefulWidget {
  const AppUpdateGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppUpdateGate> createState() => _AppUpdateGateState();
}

class _AppUpdateGateState extends ConsumerState<AppUpdateGate> {
  late final AppLifecycleListener _lifecycle;
  String? _dismissedVersion;
  bool _prefsLoaded = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.invalidate(appUpdateStatusProvider),
    );
    _loadDismissed();
  }

  Future<void> _loadDismissed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _dismissedVersion = prefs.getString(_dismissedKey);
    } catch (_) {}
    if (mounted) setState(() => _prefsLoaded = true);
  }

  Future<void> _dismiss(String version) async {
    setState(() => _dismissedVersion = version);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_dismissedKey, version);
    } catch (_) {}
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status =
        ref.watch(appUpdateStatusProvider).asData?.value ??
        AppUpdateStatus.upToDate;

    if (status.level == AppUpdateLevel.required) {
      return _RequiredUpdateScreen(status: status);
    }

    final showBanner =
        status.level == AppUpdateLevel.optional &&
        _prefsLoaded &&
        _dismissedVersion != status.latest;

    return Stack(
      children: [
        widget.child,
        if (showBanner)
          Positioned(
            left: 12,
            right: 12,
            bottom: MediaQuery.paddingOf(context).bottom + 84,
            child: _OptionalUpdateBanner(
              status: status,
              onClose: () => _dismiss(status.latest),
            ),
          ),
      ],
    );
  }
}

Future<void> _openStore(String? url) async {
  final uri = Uri.tryParse(
    (url == null || url.isEmpty) ? _iosSearchFallback : url,
  );
  if (uri == null) return;
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

class _RequiredUpdateScreen extends StatelessWidget {
  const _RequiredUpdateScreen({required this.status});

  final AppUpdateStatus status;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.background,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const AppLogo(size: 84, useIconVariant: true, circular: true),
              const SizedBox(height: 28),
              Text(
                'Hay una versión nueva',
                textAlign: TextAlign.center,
                style: AppTypography.displaySmall(
                  color: AppColors.burgundyDark,
                ).copyWith(fontSize: 26, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              Text(
                'Para seguir usando ${AppBranding.name} necesitas actualizar '
                'la app. Solo tarda un momento.',
                textAlign: TextAlign.center,
                style: AppTypography.bodyMedium(
                  color: AppColors.textSecondary,
                ).copyWith(fontSize: 15, height: 1.45),
              ),
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => _openStore(status.storeUrl),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.burgundy,
                    foregroundColor: AppColors.textOnDark,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text('Actualizar ahora'),
                ),
              ),
              if (status.installed.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  'Tienes la versión ${status.installed}',
                  style: AppTypography.labelSmall(color: AppColors.textMuted),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _OptionalUpdateBanner extends StatelessWidget {
  const _OptionalUpdateBanner({required this.status, required this.onClose});

  final AppUpdateStatus status;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      elevation: 6,
      shadowColor: AppColors.goldDark.withValues(alpha: 0.25),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: AppColors.gold.withValues(alpha: 0.55)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        child: Row(
          children: [
            const Icon(
              Icons.system_update_rounded,
              color: AppColors.burgundy,
              size: 22,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Nueva versión disponible',
                    style: AppTypography.bodyMedium(
                      color: AppColors.textPrimary,
                    ).copyWith(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  Text(
                    'Con mejoras y novedades.',
                    style: AppTypography.labelSmall(
                      color: AppColors.textSecondary,
                    ).copyWith(fontSize: 12),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () {
                _openStore(status.storeUrl);
                onClose();
              },
              style: TextButton.styleFrom(foregroundColor: AppColors.burgundy),
              child: const Text('Actualizar'),
            ),
            // Sin `tooltip`: este aviso va en MaterialApp.builder, por encima
            // del Navigator, y ahí no hay Overlay (rompería la app).
            Semantics(
              button: true,
              label: 'Ahora no',
              child: IconButton(
                onPressed: onClose,
                icon: const Icon(
                  Icons.close_rounded,
                  size: 20,
                  color: AppColors.textMuted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
