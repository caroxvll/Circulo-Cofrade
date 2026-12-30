import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/minute_clock.dart';
import '../../../core/widgets/event_type_icon.dart';
import '../../../shared/models/calendar_event.dart';
import '../../calendar/calendar_provider.dart';
import '../../calendar/utils/calendar_event_utils.dart';
import '../../calendar/widgets/event_detail_sheet.dart';
import '../../forums/topic_detail_typography.dart';
import '../cuaresma_ensayos_provider.dart';
import '../utils/ensayos_day_groups.dart';
import 'cuaresma_hub_design.dart';
import 'ensayo_live_design.dart';
import '../../../core/widgets/cofradeo_skeleton.dart';

String cuaresmaHubEnsayoTimingLabel(CalendarEvent event, {DateTime? now}) {
  final timing = calendarEventTiming(event, now: now);
  if (timing == null) return ensayoStatusLabel(event, now: now);

  return switch (timing.kind) {
    CalendarEventTimingKind.inProgress => 'En curso',
    CalendarEventTimingKind.startsSoon => event.type == EventType.ensayo
        ? timing.label.replaceFirst('Empieza', 'Sale')
        : timing.label,
    CalendarEventTimingKind.scheduled => timing.label,
    CalendarEventTimingKind.finished => 'Finalizado',
  };
}

String cuaresmaHubAgendaLabel(
  List<CalendarEvent> events, {
  required int liveCount,
}) {
  if (events.isEmpty) return 'Sin citas hoy';
  if (events.every((event) => event.type == EventType.ensayo)) {
    if (liveCount > 0) {
      return liveCount == 1
          ? '1 ensayo en directo'
          : '$liveCount ensayos en directo';
    }
    return events.length == 1
        ? '1 ensayo hoy'
        : '${events.length} ensayos hoy';
  }

  final types = events.map((event) => event.type).toSet();
  if (types.length == 1) {
    final type = types.single;
    final count = liveCount > 0 ? liveCount : events.length;
    final noun = switch (type) {
      EventType.iguala => count == 1 ? 'igualá' : 'igualás',
      EventType.concierto => count == 1 ? 'concierto' : 'conciertos',
      _ => count == 1 ? 'cita' : 'citas',
    };
    if (liveCount > 0) {
      return count == 1 ? '1 $noun en directo' : '$count $noun en directo';
    }
    return count == 1 ? '1 $noun hoy' : '$count $noun hoy';
  }
  if (liveCount > 0) {
    return liveCount == 1 ? '1 en directo' : '$liveCount en directo';
  }
  return events.length == 1 ? '1 cita hoy' : '${events.length} citas hoy';
}

CalendarEvent? agendaEventById(EnsayosDayGroups groups, String? eventId) {
  if (eventId == null || eventId.isEmpty) return null;
  for (final event in [
    ...groups.live,
    ...groups.soon,
    ...groups.upcoming,
    ...groups.finished,
  ]) {
    if (event.id == eventId) return event;
  }
  return null;
}

CalendarEvent? pickFeaturedEnsayo(EnsayosDayGroups groups) {
  if (groups.live.isNotEmpty) return groups.live.first;
  if (groups.soon.isNotEmpty) return groups.soon.first;
  if (groups.upcoming.isNotEmpty) return groups.upcoming.first;
  return null;
}

List<CalendarEvent> pickOtherActiveEnsayos(
  EnsayosDayGroups groups, {
  CalendarEvent? featured,
}) {
  final featuredId = featured?.id;
  final list = <CalendarEvent>[
    ...groups.live,
    ...groups.soon,
    ...groups.upcoming,
  ];
  final seen = <String>{};
  final result = <CalendarEvent>[];
  for (final event in list) {
    final id = event.id;
    if (id == null || id == featuredId || seen.contains(id)) continue;
    seen.add(id);
    result.add(event);
  }
  return result;
}

List<CalendarEvent> pickFinishedEnsayos(
  EnsayosDayGroups groups, {
  CalendarEvent? featured,
}) {
  final featuredId = featured?.id;
  return groups.finished
      .where((event) => event.id != null && event.id != featuredId)
      .toList();
}

bool _onlyEnsayos(List<CalendarEvent> events) {
  return events.every((event) => event.type == EventType.ensayo);
}

String _activeTitle(List<CalendarEvent> events) {
  if (_onlyEnsayos(events)) return proximosEnsayosCardTitle(events);
  return 'También hoy';
}

String _finishedTitle(
  List<CalendarEvent> events, {
  required bool alongsideFeatured,
}) {
  if (_onlyEnsayos(events)) {
    if (!alongsideFeatured) {
      return events.length == 1 ? 'Ensayo de hoy' : 'Ensayos de hoy';
    }
    return events.length == 1 ? 'Ensayo finalizado' : 'Ensayos finalizados';
  }
  if (!alongsideFeatured) {
    return events.length == 1 ? 'Cita de hoy' : 'Citas de hoy';
  }
  return events.length == 1 ? 'Cita finalizada' : 'Citas finalizadas';
}

String _agendaTypeLabel(EventType type) {
  return switch (type) {
    EventType.ensayo => 'ENSAYO',
    EventType.iguala => 'IGUALÁ',
    EventType.concierto => 'CONCIERTO',
    _ => type.cellLabel.toUpperCase(),
  };
}

String proximosEnsayosCardTitle(List<CalendarEvent> events) {
  if (events.isEmpty) return 'Ensayos';
  final allFinished = events.every(
    (event) => ensayoStatusLabel(event) == 'Finalizado',
  );
  if (allFinished) {
    return events.length == 1 ? 'Ensayo de hoy' : 'Ensayos de hoy';
  }
  return events.length == 1 ? 'Próximo ensayo' : 'Próximos ensayos';
}

class CuaresmaHubLiveSection extends ConsumerWidget {
  const CuaresmaHubLiveSection({
    super.key,
    required this.forumId,
    required this.topicId,
    this.focusEventId,
  });

  final String forumId;
  final String topicId;
  final String? focusEventId;

  void _openEvent(BuildContext context, CalendarEvent event) {
    final eventId = event.id;
    if (eventId == null || eventId.isEmpty) return;
    if (event.type.opensCuaresmaLive) {
      context.push('/foros/$forumId/tema/$topicId/ensayo/$eventId');
      return;
    }
    context.replace('/foros/$forumId/tema/$topicId?cita=$eventId');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = watchMinuteClock(ref);
    final agendaAsync = ref.watch(todayCuaresmaAgendaProvider);

    return agendaAsync.when(
      skipLoadingOnReload: true,
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: HubSectionListSkeleton(),
      ),
      error: (_, _) => CuaresmaHubElevatedCard(
        child: Text(
          'No se pudieron cargar las citas de hoy.',
          style: TopicDetailTypography.meta(color: AppColors.textSecondary),
        ),
      ),
      data: (agenda) {
        final groups = groupTodayEnsayos(agenda, now: now);
        final featured =
            agendaEventById(groups, focusEventId) ?? pickFeaturedEnsayo(groups);
        final activeOthers =
            pickOtherActiveEnsayos(groups, featured: featured);
        final finishedToday =
            pickFinishedEnsayos(groups, featured: featured);
        final hasToday = groups.total > 0;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (featured != null)
              _CuaresmaFeaturedLiveCard(
                event: featured,
                onOpen: featured.type.opensCuaresmaLive
                    ? () => _openEvent(context, featured)
                    : null,
              )
            else if (!hasToday)
              const _CuaresmaNoLiveHint()
            else if (finishedToday.isNotEmpty)
              _CuaresmaEnsayosListCard(
                title: _finishedTitle(
                  finishedToday,
                  alongsideFeatured: false,
                ),
                events: finishedToday,
                onTap: (event) => _openEvent(context, event),
                initiallyExpanded: finishedToday.length <= 3,
              ),
            if (activeOthers.isNotEmpty) ...[
              const SizedBox(height: 12),
              _CuaresmaEnsayosListCard(
                title: _activeTitle(activeOthers),
                events: activeOthers,
                onTap: (event) => _openEvent(context, event),
                initiallyExpanded: activeOthers.length <= 3,
              ),
            ],
            if (featured != null && finishedToday.isNotEmpty) ...[
              const SizedBox(height: 12),
              _CuaresmaEnsayosListCard(
                title: _finishedTitle(
                  finishedToday,
                  alongsideFeatured: true,
                ),
                events: finishedToday,
                onTap: (event) => _openEvent(context, event),
                initiallyExpanded: finishedToday.length <= 3,
              ),
            ],
            // Lo que viene: así el espacio tiene vida aunque hoy no haya nada.
            _CuaresmaUpcomingSection(
              onTap: (event) => showEventDetailSheet(
                context,
                ref,
                event: event,
                focusedMonth: DateTime(event.date.year, event.date.month),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CuaresmaFeaturedLiveCard extends ConsumerWidget {
  const _CuaresmaFeaturedLiveCard({
    required this.event,
    required this.onOpen,
  });

  final CalendarEvent event;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timing = calendarEventTiming(event);
    final isLive = timing?.kind == CalendarEventTimingKind.inProgress;
    final timingColor = isLive ? AppColors.liveGreen : AppColors.burgundy;
    final opensLive = event.type.opensCuaresmaLive;
    final logos = ref.watch(organizerLogosMapProvider).asData?.value;
    final shieldUrl = resolvedOrganizerShieldUrl(logos, event);
    final updatesAsync = !opensLive || event.id == null
        ? null
        : ref.watch(eventLiveUpdatesProvider(event.id!));
    final followers = updatesAsync?.asData?.value
            .map((update) => update.userId)
            .toSet()
            .length ??
        0;

    final location = event.location?.trim();
    final organizer = event.organizerLabel?.trim();
    final subtitle = (organizer != null && organizer.isNotEmpty)
        ? organizer
        : event.title;

    return CuaresmaHubElevatedCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isLive) ...[
            const CuaresmaHubLiveBadge(compact: true),
            const SizedBox(height: 8),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              EventTypeIcon(
                type: event.type,
                size: 40,
                customIconUrl: shieldUrl,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (event.type != EventType.ensayo) ...[
                      Text(
                        _agendaTypeLabel(event.type),
                        style: TopicDetailTypography.meta(
                          color: AppColors.burgundy,
                          fontWeight: FontWeight.w800,
                        ).copyWith(fontSize: 10, letterSpacing: 0.8),
                      ),
                      const SizedBox(height: 2),
                    ],
                    Text(
                      subtitle,
                      style: TopicDetailTypography.body().copyWith(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (location != null && location.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        location,
                        style: TopicDetailTypography.meta(
                          color: AppColors.textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                          Icons.schedule_rounded,
                          size: 13,
                          color: timingColor.withValues(alpha: 0.9),
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            cuaresmaHubEnsayoTimingLabel(event),
                            style: TopicDetailTypography.meta(
                              color: timingColor,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (onOpen != null) ...[
                          const SizedBox(width: 8),
                          CuaresmaHubPrimaryPillButton(
                            label: event.type.isOpinionThread
                                ? 'Opinar'
                                : 'Seguir recorrido',
                            compact: true,
                            onPressed: onOpen!,
                          ),
                        ],
                      ],
                    ),
                    if (followers > 0) ...[
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Icon(
                            Icons.people_outline_rounded,
                            size: 13,
                            color: AppColors.textMuted,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            followers == 1
                                ? '1 persona siguiendo'
                                : '$followers personas siguiendo',
                            style: TopicDetailTypography.meta(
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// «Próximos días»: los actos de la semana que viene, agrupados por día, con
/// una etiqueta de qué se podrá hacer en cada uno (directo, opiniones o info).
class _CuaresmaUpcomingSection extends ConsumerWidget {
  const _CuaresmaUpcomingSection({required this.onTap});

  final ValueChanged<CalendarEvent> onTap;

  static const _weekdays = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
  static const _months = [
    'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
    'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
  ];

  String _dayTitle(DateTime day, DateTime today) {
    final diff = DateTime(day.year, day.month, day.day).difference(today).inDays;
    final base = '${_weekdays[day.weekday - 1]} ${day.day} de ${_months[day.month - 1]}';
    return (diff == 1 ? 'Mañana · $base' : base).toUpperCase();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final events = ref.watch(upcomingCuaresmaAgendaProvider).asData?.value ?? const [];
    if (events.isEmpty) return const SizedBox.shrink();

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final byDay = <DateTime, List<CalendarEvent>>{};
    for (final event in events) {
      final day = DateTime(event.date.year, event.date.month, event.date.day);
      byDay.putIfAbsent(day, () => []).add(event);
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: CuaresmaHubElevatedCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'PRÓXIMOS DÍAS',
              style: TopicDetailTypography.meta(
                color: AppColors.burgundy,
                fontWeight: FontWeight.w800,
              ).copyWith(fontSize: 10, letterSpacing: 1),
            ),
            for (final entry in byDay.entries) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  Text(
                    _dayTitle(entry.key, today),
                    style: TopicDetailTypography.meta(
                      color: AppColors.goldDark,
                      fontWeight: FontWeight.w800,
                    ).copyWith(fontSize: 10.5, letterSpacing: 0.9),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Container(
                      height: 1,
                      color: AppColors.gold.withValues(alpha: 0.3),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              for (final event in entry.value)
                _UpcomingRow(event: event, onTap: () => onTap(event)),
            ],
          ],
        ),
      ),
    );
  }
}

class _UpcomingRow extends ConsumerWidget {
  const _UpcomingRow({required this.event, required this.onTap});

  final CalendarEvent event;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final logos = ref.watch(organizerLogosMapProvider).asData?.value;
    final shieldUrl = resolvedOrganizerShieldUrl(logos, event);
    final organizer = event.organizerLabel?.trim();
    final name = (organizer != null && organizer.isNotEmpty) ? organizer : event.title;
    final time = event.time?.trim();
    // Qué se podrá hacer dentro, en palabras (los informativos no dicen nada).
    final hint = switch (event.type.engagement) {
      EventEngagement.live => (Icons.place_outlined, 'Recorrido en directo', AppColors.liveGreen),
      EventEngagement.opinions => (Icons.chat_bubble_outline_rounded, 'Podrás opinar', AppColors.burgundy),
      EventEngagement.info => null,
    };
    final typeLabel = event.type.cellLabel;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Hora, como en las tarjetas del calendario: «12:00 h».
            SizedBox(
              width: 54,
              child: time != null && time.isNotEmpty
                  ? Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: time,
                            style: TopicDetailTypography.body().copyWith(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                              color: AppColors.burgundyDark,
                              height: 1,
                            ),
                          ),
                          TextSpan(
                            text: ' h',
                            style: TopicDetailTypography.meta(
                              color: AppColors.goldDark,
                              fontWeight: FontWeight.w600,
                            ).copyWith(fontSize: 10.5),
                          ),
                        ],
                      ),
                    )
                  : Text(
                      'Todo el día',
                      style: TopicDetailTypography.meta(color: AppColors.textMuted)
                          .copyWith(fontSize: 10.5),
                    ),
            ),
            EventTypeIcon(type: event.type, size: 32, customIconUrl: shieldUrl),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TopicDetailTypography.body().copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Text(
                        typeLabel,
                        style: TopicDetailTypography.meta(color: AppColors.textSecondary)
                            .copyWith(fontSize: 11.5),
                      ),
                      if (hint != null) ...[
                        Text(
                          '  ·  ',
                          style: TopicDetailTypography.meta(color: AppColors.textMuted)
                              .copyWith(fontSize: 11.5),
                        ),
                        Icon(hint.$1, size: 12, color: hint.$3),
                        const SizedBox(width: 3),
                        Flexible(
                          child: Text(
                            hint.$2,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TopicDetailTypography.meta(
                              color: hint.$3,
                              fontWeight: FontWeight.w600,
                            ).copyWith(fontSize: 11.5),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: AppColors.textMuted.withValues(alpha: 0.7),
            ),
          ],
        ),
      ),
    );
  }
}

class _CuaresmaNoLiveHint extends StatelessWidget {
  const _CuaresmaNoLiveHint();

  @override
  Widget build(BuildContext context) {
    return CuaresmaHubElevatedCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.goldPale.withValues(alpha: 0.7),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.event_available_outlined,
              size: 18,
              color: AppColors.burgundy,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'HOY',
                  style: TopicDetailTypography.meta(
                    color: AppColors.burgundy,
                    fontWeight: FontWeight.w800,
                  ).copyWith(fontSize: 10, letterSpacing: 1),
                ),
                const SizedBox(height: 3),
                Text(
                  'Hoy no hay citas en el calendario. Mira debajo lo que viene en los próximos días.',
                  style: TopicDetailTypography.meta(
                    color: AppColors.textSecondary,
                  ).copyWith(fontSize: 12.5, height: 1.3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CuaresmaEnsayosListCard extends StatefulWidget {
  const _CuaresmaEnsayosListCard({
    required this.title,
    required this.events,
    required this.onTap,
    this.initiallyExpanded = false,
  });

  final String title;
  final List<CalendarEvent> events;
  final ValueChanged<CalendarEvent> onTap;
  final bool initiallyExpanded;

  @override
  State<_CuaresmaEnsayosListCard> createState() =>
      _CuaresmaEnsayosListCardState();
}

class _CuaresmaEnsayosListCardState extends State<_CuaresmaEnsayosListCard> {
  late var _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final count = widget.events.length;

    return CuaresmaHubElevatedCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    Icons.calendar_month_outlined,
                    size: 20,
                    color: AppColors.burgundy.withValues(alpha: 0.85),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: TopicDetailTypography.body().copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    '$count',
                    style: TopicDetailTypography.meta(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    color: AppColors.textMuted,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            const Divider(height: 1),
            ...widget.events.map(
              (event) => EnsayoPremiumRow(
                event: event,
                muted: ensayoStatusLabel(event) == 'Finalizado',
                showChevron: true,
                onTap: () => widget.onTap(event),
              ),
            ),
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }
}
