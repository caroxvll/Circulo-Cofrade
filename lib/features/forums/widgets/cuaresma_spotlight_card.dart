import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/minute_clock.dart';
import '../../../core/widgets/cofradeo_network_image.dart';
import '../../calendar/utils/calendar_event_utils.dart';
import '../../calendar/utils/holy_week_countdown.dart';
import '../../cuaresma/cuaresma_ensayos_provider.dart';
import '../../cuaresma/utils/cuaresma_topic.dart';
import '../../semana_santa/semana_santa_season.dart';
import '../forums_provider.dart';
import '../season_hub_settings_provider.dart';
import '../utils/editorial_post.dart';
import '../utils/forum_navigation.dart';

/// Las igualás y los primeros ensayos empiezan bastante antes del Miércoles de
/// Ceniza: la tarjeta ya está activa desde aquí.
const _seasonStartDaysBeforeAsh = 75;

/// Foros · Cuaresma destacada encima de los foros, en modo activo e
/// informativo durante toda la temporada de igualás y ensayos (hasta el
/// Viernes de Dolores, cuando la sustituye [SemanaSantaSpotlightCard]).
/// Fuera de temporada, o cerrada en Junta → Temporada, no
/// se muestra; si la Junta la abre a mano, se muestra aunque no sea la fecha.
class CuaresmaSpotlightCard extends ConsumerWidget {
  const CuaresmaSpotlightCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = watchMinuteClock(ref);
    final settings =
        ref.watch(seasonHubSettingsProvider).asData?.value ?? const SeasonHubSettings();
    if (settings.cuaresma == SeasonHubMode.closed) return const SizedBox.shrink();

    final today = DateTime(now.year, now.month, now.day);
    var palm = palmSunday(today.year);
    if (today.isAfter(easterSunday(today.year))) palm = palmSunday(today.year + 1);
    final ash = addCalendarDays(palm, -39);
    final seasonStart = addCalendarDays(ash, -_seasonStartDaysBeforeAsh);

    // Desde el Viernes de Dolores manda Semana Santa: esta tarjeta cede el sitio.
    final dolores = addCalendarDays(palm, -2);
    if (ref.watch(semanaSantaSeasonProvider).active) return const SizedBox.shrink();

    final inSeason = !today.isBefore(seasonStart) && today.isBefore(dolores);
    final forcedOpen = settings.cuaresma == SeasonHubMode.open;
    if (!inSeason && !forcedOpen) return const SizedBox.shrink();

    final beforeAsh = today.isBefore(ash);
    final daysToAsh = calendarDaysBetween(today, ash);
    final daysToPalm = calendarDaysBetween(today, palm);
    final daysToDolores = calendarDaysBetween(today, dolores);

    // Lo de hoy (igualás, ensayos, traslados…) y cuántos están en directo.
    final agenda = ref.watch(todayCuaresmaAgendaProvider).asData?.value ?? const [];
    final liveCount = agenda
        .where((e) => calendarEventTiming(e, now: now)?.kind == CalendarEventTimingKind.inProgress)
        .length;

    // Portada del espacio de Cuaresma (la que pone la Junta), si tiene.
    final hub = ref
        .watch(forumTopicProvider(
          const ForumTopicKey(forumId: editorialForumId, topicId: cuaresmaTopicId),
        ))
        .asData
        ?.value;
    final image = [hub?.coverImageUrl, hub?.iconImageUrl]
        .map((u) => u?.trim() ?? '')
        .firstWhere((u) => u.startsWith('http'), orElse: () => '');

    // La última semana la cuenta atrás apunta a lo que viene: el Viernes de Dolores.
    final countdown = beforeAsh
        ? '${_daysLabel(daysToAsh)} para el Miércoles de Ceniza'
        : daysToDolores >= 0 && daysToDolores <= 7
            ? '${_daysLabel(daysToDolores)} para el Viernes de Dolores'
            : '${_daysLabel(daysToPalm)} para el Domingo de Ramos';
    final subtitle = beforeAsh
        ? 'Igualás y ensayos en marcha. $countdown.'
        : 'Ensayos, igualás y traslados en directo. $countdown.';

    void openHub() => context.push(forumTopicLocation(editorialForumId, cuaresmaTopicId));

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: openHub,
        borderRadius: BorderRadius.circular(18),
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppColors.burgundyDark, AppColors.burgundy],
            ),
            border: Border.all(color: AppColors.gold.withValues(alpha: 0.75), width: 1.2),
            boxShadow: [
              BoxShadow(
                color: AppColors.burgundyDark.withValues(alpha: 0.25),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
            child: Row(
              children: [
                _HubImage(url: image),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              'Cuaresma ${palm.year}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.newsHeadline(color: AppColors.goldPale)
                                  .copyWith(fontSize: 19, height: 1.05),
                            ),
                          ),
                          const SizedBox(width: 8),
                          const _Badge(label: 'EN CURSO'),
                        ],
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
                      if (agenda.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            if (liveCount > 0) ...[
                              const _LiveDot(),
                              const SizedBox(width: 5),
                            ],
                            Flexible(
                              child: Text(
                                'Hoy: ${agenda.length} ${agenda.length == 1 ? 'acto' : 'actos'}'
                                '${liveCount > 0 ? ' · $liveCount en directo' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.labelSmall(color: AppColors.gold)
                                    .copyWith(fontWeight: FontWeight.w800, fontSize: 11.5),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: AppColors.gold),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _daysLabel(int days) {
  if (days <= 0) return 'Hoy';
  if (days == 1) return 'Falta 1 día';
  return 'Faltan $days días';
}

/// Portada del espacio de Cuaresma o, si no hay, un icono dorado (nunca una
/// imagen rota).
class _HubImage extends StatelessWidget {
  const _HubImage({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    const size = 58.0;
    const fallback = ColoredBox(
      color: Color(0x33000000),
      child: Center(
        child: Icon(Icons.local_florist_outlined, color: AppColors.gold, size: 28),
      ),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.8)),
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

class _Badge extends StatelessWidget {
  const _Badge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.gold,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        style: AppTypography.labelSmall(color: AppColors.burgundyDark)
            .copyWith(fontWeight: FontWeight.w900, fontSize: 9, letterSpacing: 0.4),
      ),
    );
  }
}

class _LiveDot extends StatelessWidget {
  const _LiveDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 7,
      height: 7,
      decoration: const BoxDecoration(color: Color(0xFF66BB6A), shape: BoxShape.circle),
    );
  }
}
