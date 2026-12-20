import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../shared/models/forum.dart';
import '../../profile/hermandad_following_provider.dart';
import '../utils/forum_navigation.dart';
import '../utils/hermandad_board_display.dart';
import 'topic_card.dart';

/// Publicaciones de Para ti traídas de X: escudo de la hermandad, insignia
/// de X y enlace al post. Las de Círculo Cofrade siguen con su logo.

const _xLogoSvg =
    '<svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
    '<path fill="#FFFFFF" d="M18.244 2.25h3.308l-7.227 8.26 8.502 11.24H16.17'
    'l-5.214-6.817L4.99 21.75H1.68l7.73-8.835L1.254 2.25H8.08l4.713 6.231z'
    'm-1.161 17.52h1.833L7.084 4.126H5.117z"/></svg>';

/// Logo de X en un círculo negro.
class XLogoBadge extends StatelessWidget {
  const XLogoBadge({super.key, this.size = 16, this.ring = AppColors.surface});

  final double size;

  /// Aro que lo separa del escudo.
  final Color? ring;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFF0F0F0F),
        shape: BoxShape.circle,
        border: ring == null ? null : Border.all(color: ring!, width: 1.5),
      ),
      alignment: Alignment.center,
      child: SvgPicture.string(
        _xLogoSvg,
        width: size * 0.5,
        height: size * 0.5,
        excludeFromSemantics: true,
      ),
    );
  }
}

/// Nombre a mostrar: «Hdad. de la Hiniesta» (sin el día del tablón).
String xSourceDisplayName(TopicSource source) {
  final raw = source.name?.trim() ?? '';
  if (raw.isNotEmpty) {
    final name = parseHermandadTopicTitle(raw).hermandadName.trim();
    if (name.isNotEmpty) return name;
    return raw;
  }
  final handle = source.atHandle;
  return handle.isEmpty ? 'Hermandad' : handle;
}

/// «@hdadhiniesta · vía X»
String xSourceViaLine(TopicSource source) {
  final handle = source.atHandle;
  return handle.isEmpty ? 'vía X' : '$handle · vía X';
}

/// Escudo de la hermandad (remoto o local) con la insignia de X.
class XSourceCrest extends StatelessWidget {
  const XSourceCrest({super.key, required this.source, this.size = 40});

  final TopicSource source;
  final double size;

  @override
  Widget build(BuildContext context) {
    // El mismo escudo que en los tablones: remoto o del catálogo local.
    final board = ForumTopic(
      id: source.topicId ?? 'x-${source.handle ?? ''}',
      forumId: source.forumId ?? '',
      title: source.name ?? source.atHandle,
      excerpt: '',
      body: '',
      authorHandle: source.handle ?? '',
      timeAgo: '',
      commentCount: 0,
      viewCount: 0,
      iconImageUrl: source.avatarUrl,
      avatarIcon: Icons.church_outlined,
    );
    final badge = (size * 0.42).clamp(14.0, 20.0);
    return SizedBox(
      width: size + 2,
      height: size + 2,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          PinnedTopicMark(topic: board, size: size, circular: true),
          Positioned(
            right: -2,
            bottom: -2,
            child: XLogoBadge(size: badge),
          ),
        ],
      ),
    );
  }
}

/// Abre el tablón de la hermandad (si se sabe cuál es).
void openXSourceBoard(BuildContext context, TopicSource source) {
  final topicId = source.topicId;
  final forumId = source.forumId;
  if (topicId == null || forumId == null) return;
  context.push(forumTopicLocation(forumId, topicId));
}

/// Hace pulsable [child] para ir al tablón de la hermandad, solo si la Junta
/// tiene activado «Tu hermandad en el perfil». Si no, no reacciona al toque
/// (y el toque sigue al padre, p. ej. abrir la publicación).
class XSourceBoardTap extends ConsumerWidget {
  const XSourceBoardTap({
    super.key,
    required this.source,
    required this.child,
    this.borderRadius,
  });

  final TopicSource source;
  final Widget child;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled =
        ref.watch(hermandadFollowingEnabledProvider).asData?.value ?? false;
    final hasBoard = source.topicId != null && source.forumId != null;
    if (!enabled || !hasBoard) return child;
    return InkWell(
      onTap: () => openXSourceBoard(context, source),
      borderRadius: borderRadius,
      child: child,
    );
  }
}

Future<void> openXSourcePost(BuildContext context, TopicSource source) async {
  final uri = Uri.tryParse(source.url ?? '');
  if (uri == null || !uri.hasScheme) return;
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('No se pudo abrir el post en X')),
    );
  }
}

/// Botón «Ver en X ↗».
class OpenOnXButton extends StatelessWidget {
  const OpenOnXButton({super.key, required this.source, this.compact = false});

  final TopicSource source;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if ((source.url ?? '').isEmpty) return const SizedBox.shrink();
    return Material(
      color: AppColors.surface,
      shape: StadiumBorder(
        side: BorderSide(color: AppColors.textPrimary.withValues(alpha: 0.18)),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () => openXSourcePost(context, source),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 9 : 12,
            vertical: compact ? 5 : 7,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              XLogoBadge(size: compact ? 14 : 16, ring: null),
              const SizedBox(width: 6),
              Text(
                'Ver en X',
                style: AppTypography.labelSmall(
                  color: AppColors.textPrimary,
                ).copyWith(
                  fontWeight: FontWeight.w700,
                  fontSize: compact ? 11 : 12,
                  height: 1,
                ),
              ),
              const SizedBox(width: 3),
              Icon(
                Icons.north_east_rounded,
                size: compact ? 12 : 14,
                color: AppColors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
