import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/time_ago.dart';
import '../../../core/widgets/cofradeo_network_image.dart';
import '../../forums/forums_provider.dart';
import '../../forums/utils/editorial_post.dart';
import '../../forums/utils/forum_navigation.dart';
import '../models/ss_live_update.dart';
import '../semana_santa_provider.dart';
import '../semana_santa_season.dart';
import '../utils/semana_santa_topic.dart';
import '../utils/ss_informar_helpers.dart';
import 'ss_live_design.dart';

const _liveGreen = Color(0xFF7CFFB2);

void _openSemanaSantaHub(BuildContext context, WidgetRef ref) {
  prefetchForumTopic(ref, forumId: editorialForumId, topicId: semanaSantaTopicId);
  // ignore: unused_result
  ref.read(ssLiveRawFeedProvider.future);
  context.push(forumTopicLocation(editorialForumId, semanaSantaTopicId));
}

String _avisosLabel(int n) => n == 1 ? '1 aviso' : '$n avisos';

/// Último aviso del día y resumen (avisos, retrasos, hermandades en la calle).
({SsLiveUpdate? latest, String summary}) _todayDigest(WidgetRef ref) {
  final updates = ref.watch(ssLiveRawFeedProvider).value ?? const <SsLiveUpdate>[];
  final stats = ref.watch(ssLiveStatsProvider);
  final hermandades = ref.watch(ssDayHermandadesProvider).value ?? const [];
  final parts = <String>[
    if (hermandades.isNotEmpty)
      hermandades.length == 1 ? '1 hermandad' : '${hermandades.length} hermandades',
    if (stats.total > 0) _avisosLabel(stats.total),
    if (stats.retrasos > 0)
      stats.retrasos == 1 ? '1 retraso' : '${stats.retrasos} retrasos',
  ];
  return (
    latest: updates.isEmpty ? null : updates.first,
    summary: parts.isEmpty ? '' : 'Hoy: ${parts.join(' · ')}',
  );
}

/// Foros · lo primero de la pestaña desde el Viernes de Dolores hasta el
/// Domingo de Resurrección (sustituye a la tarjeta de Cuaresma).
class SemanaSantaSpotlightCard extends ConsumerWidget {
  const SemanaSantaSpotlightCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final season = ref.watch(semanaSantaSeasonProvider);
    if (!season.active) return const SizedBox.shrink();
    if (season.live) ref.watch(ssLiveRealtimeProvider);

    final digest = _todayDigest(ref);
    final latest = digest.latest;

    final hub = ref
        .watch(forumTopicProvider(
          const ForumTopicKey(forumId: editorialForumId, topicId: semanaSantaTopicId),
        ))
        .value;
    final image = [hub?.coverImageUrl, hub?.iconImageUrl]
        .map((u) => u?.trim() ?? '')
        .firstWhere((u) => u.startsWith('http'), orElse: () => '');

    final day = season.dayLabel?.trim();
    final subtitle = season.live
        ? 'Avisos, retrasos y recorridos de cada hermandad, al momento.'
        : 'El directo abre con la próxima jornada. Mientras, repasa lo de hoy.';

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _openSemanaSantaHub(context, ref),
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF2A0F17), AppColors.burgundyDark, AppColors.burgundy],
            ),
            border: Border.all(color: AppColors.gold.withValues(alpha: 0.85), width: 1.4),
            boxShadow: [
              BoxShadow(
                color: AppColors.burgundyDark.withValues(alpha: 0.32),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    _HubImage(url: image),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              _StateBadge(live: season.live),
                              if (day != null && day.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    day.toUpperCase(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTypography.labelSmall(color: AppColors.gold)
                                        .copyWith(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 11,
                                      letterSpacing: 0.8,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Semana Santa ${season.year}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.newsHeadline(color: AppColors.goldPale)
                                .copyWith(fontSize: 22, height: 1.05),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.bodyMedium(
                              color: AppColors.textOnDark.withValues(alpha: 0.86),
                            ).copyWith(fontSize: 12.5, height: 1.3),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (latest != null) ...[
                  const SizedBox(height: 12),
                  _LatestUpdate(update: latest),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        digest.summary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.labelSmall(color: AppColors.gold)
                            .copyWith(fontWeight: FontWeight.w800, fontSize: 11.5),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _EnterButton(live: season.live, onTap: () => _openSemanaSantaHub(context, ref)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Para ti · cabecera fija encima del feed mientras dura la Semana Santa:
/// el día, el último aviso y acceso directo al en directo.
class SemanaSantaParaTiHeader extends ConsumerWidget {
  const SemanaSantaParaTiHeader({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final season = ref.watch(semanaSantaSeasonProvider);
    if (!season.active) return const SizedBox.shrink();
    if (season.live) ref.watch(ssLiveRealtimeProvider);

    final digest = _todayDigest(ref);
    final latest = digest.latest;
    final day = season.dayLabel?.trim();
    final kicker = [
      // El punto verde ya dice «en directo»: así cabe el día entero.
      season.live ? 'SEMANA SANTA' : 'SEMANA SANTA ${season.year}',
      if (day != null && day.isNotEmpty) day.toUpperCase(),
    ].join(' · ');

    final String line;
    if (latest != null) {
      final who = latest.hermandadLabel?.trim();
      final prefix = (who != null && who.isNotEmpty) ? '$who: ' : '';
      line = '$prefix${latest.message.trim()} · ${formatTimeAgo(latest.createdAt)}';
    } else {
      line = season.live
          ? 'Entérate de todo lo que pasa en la calle, en directo.'
          : 'Avisos, retrasos y recorridos de cada hermandad.';
    }

    return Material(
      color: AppColors.burgundyDark,
      child: InkWell(
        onTap: () => _openSemanaSantaHub(context, ref),
        child: Container(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF2A0F17), AppColors.burgundyDark, AppColors.burgundy],
            ),
            border: Border(
              bottom: BorderSide(color: AppColors.gold.withValues(alpha: 0.7)),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          child: Row(
            children: [
              if (season.live) ...[
                const _PulseDot(),
                const SizedBox(width: 10),
              ] else ...[
                const Icon(Icons.church_outlined, color: AppColors.gold, size: 18),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      kicker,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.labelSmall(color: AppColors.gold).copyWith(
                        fontWeight: FontWeight.w900,
                        fontSize: 10.5,
                        letterSpacing: 0.7,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodyMedium(color: AppColors.textOnDark)
                          .copyWith(fontSize: 13, height: 1.2),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Text(
                season.live ? 'Directo' : 'Entrar',
                style: AppTypography.labelSmall(color: AppColors.goldPale)
                    .copyWith(fontWeight: FontWeight.w800, fontSize: 12),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppColors.gold),
            ],
          ),
        ),
      ),
    );
  }
}

class _LatestUpdate extends StatelessWidget {
  const _LatestUpdate({required this.update});

  final SsLiveUpdate update;

  @override
  Widget build(BuildContext context) {
    final who = update.hermandadLabel?.trim();
    final title = (who != null && who.isNotEmpty) ? who : update.authorHandle;
    final color = ssKindColor(update.kind);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.9),
              shape: BoxShape.circle,
            ),
            child: Icon(ssKindIcon(update.kind), color: Colors.white, size: 15),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${update.kind.label.toUpperCase()} · $title · ${formatTimeAgo(update.createdAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.labelSmall(
                    color: AppColors.goldPale.withValues(alpha: 0.9),
                  ).copyWith(fontWeight: FontWeight.w800, fontSize: 10.5, letterSpacing: 0.3),
                ),
                const SizedBox(height: 3),
                Text(
                  update.message.trim(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodyMedium(color: AppColors.textOnDark)
                      .copyWith(fontSize: 13, height: 1.3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StateBadge extends StatelessWidget {
  const _StateBadge({required this.live});

  final bool live;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 3, 8, 3),
      decoration: BoxDecoration(
        color: live ? AppColors.gold : Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (live) ...[
            Container(
              width: 6,
              height: 6,
              decoration: const BoxDecoration(
                color: AppColors.accentRed,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            live ? 'EN DIRECTO' : 'EN CURSO',
            style: AppTypography.labelSmall(
              color: live ? AppColors.burgundyDark : AppColors.goldPale,
            ).copyWith(fontWeight: FontWeight.w900, fontSize: 9, letterSpacing: 0.4),
          ),
        ],
      ),
    );
  }
}

class _EnterButton extends StatelessWidget {
  const _EnterButton({required this.live, required this.onTap});

  final bool live;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.gold,
        foregroundColor: AppColors.burgundyDark,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        minimumSize: const Size(0, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: AppTypography.labelSmall().copyWith(fontWeight: FontWeight.w900, fontSize: 12.5),
      ),
      icon: Icon(live ? Icons.sensors_rounded : Icons.arrow_forward_rounded, size: 17),
      label: Text(live ? 'Entrar al directo' : 'Entrar'),
    );
  }
}

/// Portada del espacio de Semana Santa o un icono dorado (nunca rota).
class _HubImage extends StatelessWidget {
  const _HubImage({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    const size = 64.0;
    const fallback = ColoredBox(
      color: Color(0x33000000),
      child: Center(child: Icon(Icons.church_outlined, color: AppColors.gold, size: 30)),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.85), width: 1.4),
      ),
      clipBehavior: Clip.antiAlias,
      child: url.isEmpty
          ? fallback
          : CofradeoNetworkImage(
              url: url,
              fit: BoxFit.cover,
              width: size,
              height: size,
              cacheSize: size,
              errorWidget: fallback,
            ),
    );
  }
}

/// Punto verde que late (en directo).
class _PulseDot extends StatefulWidget {
  const _PulseDot();

  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 16,
      height: 16,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = _controller.value;
          return Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 6 + 10 * t,
                height: 6 + 10 * t,
                decoration: BoxDecoration(
                  color: _liveGreen.withValues(alpha: 0.45 * (1 - t)),
                  shape: BoxShape.circle,
                ),
              ),
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(color: _liveGreen, shape: BoxShape.circle),
              ),
            ],
          );
        },
      ),
    );
  }
}
