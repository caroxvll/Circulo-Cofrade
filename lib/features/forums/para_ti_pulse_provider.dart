import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_bootstrap.dart';
import '../../core/utils/local_day.dart';
import '../../shared/models/forum.dart';
import '../cuaresma/cuaresma_ensayos_provider.dart';
import '../cuaresma/models/event_live_update.dart';
import '../cuaresma/utils/cuaresma_topic.dart';
import '../semana_santa/models/ss_live_update.dart';
import '../semana_santa/semana_santa_provider.dart';
import 'forums_provider.dart';

const _circuloForumId = 'foro-cofradiero';

/// Una pieza del río de Para ti.
/// El directo de hoy se corta en [paraTiRiverLimit]. Las de Círculo Cofrade se acumulan.
sealed class ParaTiRiverEntry {
  const ParaTiRiverEntry();

  DateTime get at;
}

class ParaTiCuaresmaTweet extends ParaTiRiverEntry {
  const ParaTiCuaresmaTweet(this.update);

  final EventLiveUpdate update;

  @override
  DateTime get at => update.featuredAt ?? update.createdAt;
}

class ParaTiSsLive extends ParaTiRiverEntry {
  const ParaTiSsLive(this.update);

  final SsLiveUpdate update;

  @override
  DateTime get at => update.createdAt;
}

class ParaTiHotTopic extends ParaTiRiverEntry {
  const ParaTiHotTopic({required this.topic, required this.activityAt});

  final ForumTopic topic;
  final DateTime activityAt;

  @override
  DateTime get at => activityAt;
}

class ParaTiEditorial extends ParaTiRiverEntry {
  const ParaTiEditorial(this.topic);

  final ForumTopic topic;

  @override
  DateTime get at => topic.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
}

class ParaTiRiver {
  const ParaTiRiver({
    required this.entries,
    required this.settled,
    this.hasMore = false,
    this.loadingMore = false,
    this.loadMoreFailed = false,
  });

  const ParaTiRiver.empty()
    : entries = const [],
      settled = false,
      hasMore = false,
      loadingMore = false,
      loadMoreFailed = false;

  final List<ParaTiRiverEntry> entries;

  /// Las fuentes ya respondieron, aunque el río esté vacío.
  final bool settled;

  /// Quedan publicaciones más antiguas por bajar (scroll infinito).
  final bool hasMore;
  final bool loadingMore;
  final bool loadMoreFailed;
}

final _hottestCuaresmaTopicProvider =
    FutureProvider.autoDispose<({ForumTopic topic, DateTime activityAt})?>((
      ref,
    ) async {
      ref.keepAlive();
      final topics = await ref.watch(
        forumTopicsProvider(_circuloForumId).future,
      );
      return ref.read(forumsRepositoryProvider).hottestSeasonTopic(
        cuaresmaCommunityTopics(topics),
      );
    });

/// Publicaciones por tanda en Para ti.
const paraTiPageSize = 20;

/// Publicaciones de Para ti ya cargadas y si quedan más por bajar.
class ParaTiEditorialFeed {
  const ParaTiEditorialFeed({
    required this.topics,
    required this.hasMore,
    this.loadingMore = false,
    this.loadMoreFailed = false,
  });

  final List<ForumTopic> topics;
  final bool hasMore;
  final bool loadingMore;

  /// La última tanda falló (sin red): se puede reintentar.
  final bool loadMoreFailed;

  ParaTiEditorialFeed copyWith({
    List<ForumTopic>? topics,
    bool? hasMore,
    bool? loadingMore,
    bool? loadMoreFailed,
  }) {
    return ParaTiEditorialFeed(
      topics: topics ?? this.topics,
      hasMore: hasMore ?? this.hasMore,
      loadingMore: loadingMore ?? this.loadingMore,
      loadMoreFailed: loadMoreFailed ?? this.loadMoreFailed,
    );
  }
}

/// Scroll infinito de Para ti: primera tanda al abrir y [loadMore] al
/// acercarse al final. `ref.invalidate` vuelve a empezar desde arriba.
class PublishedEditorialPostsNotifier
    extends AsyncNotifier<ParaTiEditorialFeed> {
  @override
  Future<ParaTiEditorialFeed> build() async {
    final page = await ref
        .read(forumsRepositoryProvider)
        .fetchPublishedEditorialPage(limit: paraTiPageSize);
    return ParaTiEditorialFeed(topics: page.topics, hasMore: page.hasMore);
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (current == null || !current.hasMore || current.loadingMore) return;
    final last = current.topics.lastOrNull?.createdAt;
    if (last == null) {
      state = AsyncData(current.copyWith(hasMore: false));
      return;
    }

    state = AsyncData(
      current.copyWith(loadingMore: true, loadMoreFailed: false),
    );
    try {
      final page = await ref
          .read(forumsRepositoryProvider)
          .fetchPublishedEditorialPage(limit: paraTiPageSize, before: last);
      // Si mientras tanto se refrescó, esta tanda ya no vale.
      final now = state.asData?.value;
      if (now == null || !identical(now.topics, current.topics)) return;
      final seen = {for (final topic in current.topics) topic.id};
      final fresh = [
        for (final topic in page.topics)
          if (seen.add(topic.id)) topic,
      ];
      state = AsyncData(
        ParaTiEditorialFeed(
          topics: [...current.topics, ...fresh],
          // Solo repetidas en una tanda llena: no avanzamos, paramos.
          hasMore: page.hasMore && fresh.isNotEmpty,
        ),
      );
    } catch (_) {
      final now = state.asData?.value;
      if (now == null || !identical(now.topics, current.topics)) return;
      state = AsyncData(
        current.copyWith(loadingMore: false, loadMoreFailed: true),
      );
    }
  }
}

final publishedEditorialPostsProvider =
    AsyncNotifierProvider<PublishedEditorialPostsNotifier, ParaTiEditorialFeed>(
      PublishedEditorialPostsNotifier.new,
    );

/// Stream tarda minutos en un vídeo grande. Mientras haya uno «OPTIMIZANDO»,
/// preguntamos si ya está listo y refrescamos Para ti.
final editorialProcessingSyncProvider = Provider<void>((ref) {
  final posts =
      ref.watch(publishedEditorialPostsProvider).asData?.value.topics ??
      const <ForumTopic>[];
  final ids = [
    for (final topic in posts)
      if (topic.hasProcessingEditorialVideo) topic.id,
  ];
  if (ids.isEmpty) return;

  var cancelled = false;
  Future<void> tick() async {
    if (cancelled) return;
    final client = SupabaseBootstrap.client;
    if (client == null) return;
    var ready = false;
    for (final id in ids) {
      try {
        final response = await client.functions.invoke(
          'editorial-video-finalize',
          body: {'topicId': id},
        );
        final data = response.data;
        if (data is Map && data['ready'] == true) ready = true;
      } catch (_) {}
    }
    if (ready && !cancelled) {
      ref.invalidate(publishedEditorialPostsProvider);
    }
  }

  unawaited(tick());
  final timer = Timer.periodic(const Duration(seconds: 15), (_) {
    unawaited(tick());
  });
  ref.onDispose(() {
    cancelled = true;
    timer.cancel();
  });
});

/// Noticias de Círculo Cofrade ligadas a un evento. Siguen ahí al cerrar el directo.
final eventEditorialPostsProvider = FutureProvider.autoDispose
    .family<List<ForumTopic>, String>((ref, eventId) async {
  return ref
      .watch(forumsRepositoryProvider)
      .fetchPublishedEditorialsForEvent(eventId);
});

/// Río de Para ti: avisos de hoy, directo de Semana Santa y el tema que se mueve.
final paraTiRiverProvider = Provider<ParaTiRiver>((ref) {
  ref.watch(ssLiveRealtimeProvider);
  ref.watch(editorialProcessingSyncProvider);

  final tweets = ref.watch(todayCuaresmaLiveTweetsProvider);
  final gate = ref.watch(ssLiveGateProvider);
  final feed = ref.watch(ssLiveRawFeedProvider);
  final hot = ref.watch(_hottestCuaresmaTopicProvider);
  final editorials = ref.watch(publishedEditorialPostsProvider);

  final gateOpen = gate.asData?.value.isOpen == true;
  final settled = (tweets.hasValue || tweets.hasError) &&
      (gate.hasValue || gate.hasError) &&
      (!gateOpen || feed.hasValue || feed.hasError) &&
      (hot.hasValue || hot.hasError) &&
      (editorials.hasValue || editorials.hasError);

  final pulse = <ParaTiRiverEntry>[
    for (final update in tweets.asData?.value ?? const <EventLiveUpdate>[])
      ParaTiCuaresmaTweet(update),
    if (gateOpen)
      for (final update in feed.asData?.value ?? const <SsLiveUpdate>[])
        ParaTiSsLive(update),
    if (hot.asData?.value case final topic?)
      ParaTiHotTopic(topic: topic.topic, activityAt: topic.activityAt),
  ]..sort((a, b) => b.at.compareTo(a.at));

  final entries = <ParaTiRiverEntry>[
    ...pulse.take(paraTiRiverLimit),
    for (final topic in editorials.asData?.value.topics ?? const <ForumTopic>[])
      ParaTiEditorial(topic),
  ]..sort((a, b) => b.at.compareTo(a.at));

  final editorialFeed = editorials.asData?.value;
  return ParaTiRiver(
    entries: entries,
    settled: settled,
    hasMore: editorialFeed?.hasMore ?? false,
    loadingMore: editorialFeed?.loadingMore ?? false,
    loadMoreFailed: editorialFeed?.loadMoreFailed ?? false,
  );
});

/// Última respuesta de un tema, para el deslizamiento del feed.
///
/// Incluye respuestas a un comentario: se queda la más nueva y se refresca
/// en cuanto entra otra en ese hilo.
final latestTopicReplyProvider = StreamProvider.autoDispose
    .family<ForumReply?, String>((ref, topicId) async* {
      final repo = ref.watch(forumsRepositoryProvider);

      Future<ForumReply?> load() async {
        final replies = await repo.fetchReplies(topicId, limit: 1);
        if (replies.isEmpty || replies.first.isDeleted) return null;
        final text = replies.first.content.trim();
        final image = replies.first.imageUrl?.trim() ?? '';
        if (text.isEmpty && image.isEmpty) return null;
        return replies.first;
      }

      yield await load();

      final client = SupabaseBootstrap.client;
      if (client == null) return;

      final updates = StreamController<ForumReply?>();
      final channel = client
          .channel('para-ti-reply-$topicId')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'forum_replies',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'topic_id',
              value: topicId,
            ),
            callback: (_) async {
              if (updates.isClosed) return;
              updates.add(await load());
              ref.invalidate(forumPillarsProvider);
            },
          )
          .subscribe();

      ref.onDispose(() {
        updates.close();
        client.removeChannel(channel);
      });

      yield* updates.stream;
    });
