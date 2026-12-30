import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_branding.dart';
import '../../core/supabase/supabase_bootstrap.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_logo.dart';
import 'app_update_provider.dart';

/// En la versión web abierta desde el MÓVIL (p. ej. un enlace compartido por
/// WhatsApp a alguien sin la app): tarjeta abajo para descargarla, con el botón
/// de la tienda que toca (App Store en iPhone, Google Play en Android).
/// Quien tiene la app ni la ve: el enlace le abre la app directamente.

const _dismissedAtKey = 'web_get_app_banner_dismissed_at';
const _hideFor = Duration(days: 3);
const _iosSearchFallback =
    'https://apps.apple.com/es/search?term=C%C3%ADrculo%20Cofrade';
const _androidFallback =
    'https://play.google.com/store/apps/details?id=com.cofradeo.cofradeo';

bool get _isMobileWeb =>
    kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android);

/// Enlace de la tienda de este móvil (de «Versión de la app» en la web de admin).
final webStoreUrlProvider = FutureProvider<String>((ref) async {
  final isIos = defaultTargetPlatform == TargetPlatform.iOS;
  final key = isIos ? appStoreUrlIosKey : appStoreUrlAndroidKey;
  final fallback = isIos ? _iosSearchFallback : _androidFallback;
  final client = SupabaseBootstrap.client;
  if (client == null) return fallback;
  try {
    final row = await client
        .from('app_config')
        .select('value')
        .eq('key', key)
        .maybeSingle();
    final url = (row?['value'] as String?)?.trim() ?? '';
    return url.startsWith('https://') ? url : fallback;
  } catch (_) {
    return fallback;
  }
});

class WebGetAppBanner extends ConsumerStatefulWidget {
  const WebGetAppBanner({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<WebGetAppBanner> createState() => _WebGetAppBannerState();
}

class _WebGetAppBannerState extends ConsumerState<WebGetAppBanner> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    if (_isMobileWeb) _decide();
  }

  Future<void> _decide() async {
    var show = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final at = prefs.getInt(_dismissedAtKey);
      if (at != null) {
        final since = DateTime.now().difference(
          DateTime.fromMillisecondsSinceEpoch(at),
        );
        show = since > _hideFor;
      }
    } catch (_) {}
    // Un respiro para que se vea antes el contenido compartido.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (mounted && show) setState(() => _visible = true);
  }

  Future<void> _dismiss() async {
    setState(() => _visible = false);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_dismissedAtKey, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}
  }

  Future<void> _openStore() async {
    final url = ref.read(webStoreUrlProvider).asData?.value ??
        (defaultTargetPlatform == TargetPlatform.iOS
            ? _iosSearchFallback
            : _androidFallback);
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    if (!_isMobileWeb) return widget.child;
    // Precarga el enlace de la tienda.
    ref.watch(webStoreUrlProvider);
    final isIos = defaultTargetPlatform == TargetPlatform.iOS;

    return Stack(
      children: [
        widget.child,
        AnimatedPositioned(
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          left: 12,
          right: 12,
          bottom: _visible ? MediaQuery.paddingOf(context).bottom + 12 : -220,
          child: Material(
            color: AppColors.surface,
            elevation: 10,
            shadowColor: AppColors.burgundyDark.withValues(alpha: 0.3),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: AppColors.gold.withValues(alpha: 0.6)),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
              child: Row(
                children: [
                  const AppLogo(size: 44, useIconVariant: true, circular: true),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppBranding.name,
                          style: AppTypography.titleLarge().copyWith(fontSize: 15),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Mejor en la app: avisos, directos y más.',
                          style: AppTypography.labelSmall(
                            color: AppColors.textSecondary,
                          ).copyWith(fontSize: 12, height: 1.25),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: _openStore,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.burgundy,
                      foregroundColor: AppColors.textOnDark,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: const StadiumBorder(),
                    ),
                    child: Text(isIos ? 'App Store' : 'Google Play'),
                  ),
                  // Sin `tooltip`: esta tarjeta va en MaterialApp.builder, por
                  // encima del Navigator, y ahí no hay Overlay (rompía la app).
                  Semantics(
                    button: true,
                    label: 'Ahora no',
                    child: IconButton(
                      onPressed: _dismiss,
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
          ),
        ),
      ],
    );
  }
}
