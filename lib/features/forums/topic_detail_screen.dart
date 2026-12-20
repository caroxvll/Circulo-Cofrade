import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:go_router/go_router.dart';

import '../../core/theme/app_colors.dart';

import '../../core/theme/app_typography.dart';

import '../../core/utils/forum_share_urls.dart';
import '../../core/utils/forum_text_format.dart';
import '../../core/widgets/calendar_quick_access_button.dart';
import '../../core/widgets/cofradeo_avatar.dart';
import '../../core/widgets/cofradeo_skeleton.dart';

import '../../shared/models/forum.dart';
import '../ads/models/sponsored_ad.dart';
import '../ads/utils/featured_topic_ads.dart';
import '../ads/widgets/sponsored_ad_card.dart';
import '../ads/widgets/sponsored_placement_slot.dart';
import '../auth/auth_provider.dart';
import '../auth/email_verification_gate.dart';
import '../permissions/permissions_provider.dart';
import '../profile/profile_provider.dart';
import '../profile/widgets/suspended_account_banner.dart';
import '../moderation/widgets/report_content_dialog.dart';
import 'data/hermandad_board_tab_store.dart';
import 'data/hermandad_board_seen_store.dart';
import 'data/mock_forums.dart';
import 'data/reply_likes_repository.dart';
import 'data/reply_moderation_exception.dart';
import 'forums_provider.dart';
import 'topic_replies_provider.dart';
import 'hermandad_scheduled_posts_provider.dart';
import 'utils/hermandad_board_display.dart';
import 'utils/official_post_categories.dart';
import 'utils/reply_reactions.dart';
import 'utils/reply_permissions.dart';
import 'utils/topic_permissions.dart';
import 'viewer_id_provider.dart';
import 'widgets/hermandad_board_tabs_header.dart';
import 'widgets/hermandad_owner_season_strips.dart';
import 'widgets/hermandad_season_acts_card.dart';
import 'widgets/hermandad_board_category_tabs.dart';
import 'widgets/hermandad_official_edit_sheet.dart';
import 'widgets/hermandad_official_confirm_dialogs.dart';
import 'widgets/hermandad_pinned_post_header.dart';
import 'widgets/hermandad_pending_posts_banner.dart';
import 'widgets/hermandad_comunicado_card.dart';
import 'widgets/reply_card.dart';
import 'widgets/reply_edit_sheet.dart';

import 'utils/forum_navigation.dart';
import 'utils/noticias_forum.dart';
import 'utils/reply_tree.dart';
import 'widgets/forum_editorial_title.dart';
import 'utils/season_hub_context.dart';

import 'widgets/replies_load_more_button.dart';

import 'widgets/reply_compose_sheet.dart';

import 'widgets/topic_edit_sheet.dart';
import 'widgets/topic_moderation_banner.dart';
import 'widgets/topic_moderation_sheet.dart';
import 'topic_detail_typography.dart';
import 'widgets/noticias_story_header.dart';
import 'widgets/topic_detail_header.dart';
import 'widgets/topic_poll_card.dart';
import 'widgets/topic_reactions_section.dart';
import 'widgets/topic_status_badge.dart';

class TopicDetailScreen extends ConsumerStatefulWidget {
  const TopicDetailScreen({
    super.key,

    required this.forumId,

    required this.topicId,

    this.highlightReplyId,

    this.embedded = false,
  });

  final String forumId;

  final String topicId;

  final String? highlightReplyId;

  /// Tablón como inicio de la hermandad: sin flecha de volver.
  final bool embedded;

  @override
  ConsumerState<TopicDetailScreen> createState() => _TopicDetailScreenState();
}

class _TopicDetailScreenState extends ConsumerState<TopicDetailScreen> {
  final _scrollController = ScrollController();
  final _replyAnchorKeys = <String, GlobalKey>{};
  var _didScrollToReply = false;
  var _didPublishDueHermandadPosts = false;
  String _hermandadCategoryFilter = HermandadBoardTabStore.defaultCategory;
  Map<String, DateTime> _hermandadSeenAt = {};
  /// Primera entrada a tamaño completo; el resto en carrusel (como Noticias).
  static const _hermandadFeedHeadCount = 1;

  @override
  void initState() {
    super.initState();
    if (widget.forumId == 'hermandades') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _didPublishDueHermandadPosts) return;
        _didPublishDueHermandadPosts = true;
        ensureHermandadDuePostsPublished(
          ref,
          topicId: widget.topicId,
          forumId: widget.forumId,
        );
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _initHermandadBoardTab();
      });
    }
  }

  Future<void> _initHermandadBoardTab() async {
    final params = GoRouterState.of(context).uri.queryParameters;
    final hasSectionQuery = params.containsKey(hermandadSectionQueryKey);
    final queryFilter = hasSectionQuery
        ? parseHermandadSectionQuery(params[hermandadSectionQueryKey])
        : null;

    await HermandadBoardSeenStore.seedIfNeeded(widget.topicId);
    final seen = await HermandadBoardSeenStore.loadAll(widget.topicId);
    final filter = queryFilter ?? await HermandadBoardTabStore.load(widget.topicId);
    if (!mounted) return;
    setState(() {
      _hermandadSeenAt = seen;
      if (_hermandadCategoryFilter != filter) {
        _hermandadCategoryFilter = filter;
      }
    });
    await _markHermandadCategorySeen(filter);
  }

  void _syncHermandadSectionInUrl(String category) {
    final state = GoRouterState.of(context);
    final params = Map<String, String>.from(state.uri.queryParameters);
    params[hermandadSectionQueryKey] = hermandadSectionQueryValue(category);
    final path = forumTopicLocation(widget.forumId, widget.topicId);
    final nextUri = Uri(
      path: path,
      queryParameters: params.isEmpty ? null : params,
    );
    if (nextUri.toString() == state.uri.toString()) return;
    context.replace(nextUri.toString());
  }

  Future<void> _markHermandadCategorySeen(String category) async {
    final at = DateTime.now();
    await HermandadBoardSeenStore.markSeen(widget.topicId, category, at: at);
    if (!mounted) return;
    setState(() {
      _hermandadSeenAt = {..._hermandadSeenAt, category: at};
    });
  }

  void _onHermandadCategorySelected(String value) {
    setState(() {
      _hermandadCategoryFilter = value;
    });
    HermandadBoardTabStore.save(widget.topicId, value);
    _syncHermandadSectionInUrl(value);
    _markHermandadCategorySeen(value);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToHighlightedReply({List<ForumReply>? replies}) {
    final replyId = widget.highlightReplyId;
    if (replyId == null || replyId.isEmpty || _didScrollToReply) return;

    final nodes = replies == null
        ? null
        : buildReplyTree(
            widget.forumId == 'hermandades'
                ? _boardFeedReplies(
                    replies,
                    excludePinned: _pinnedHermandadReply(replies),
                  )
                : filterVisibleReplies(replies),
          );
    _scrollToReply(replyId, nodes: nodes);
    _didScrollToReply = true;
  }

  void _alignSectionForHighlightedReply(List<ForumReply> replies) {
    final replyId = widget.highlightReplyId;
    if (replyId == null ||
        replyId.isEmpty ||
        widget.forumId != 'hermandades') {
      return;
    }

    final params = GoRouterState.of(context).uri.queryParameters;
    if (params.containsKey(hermandadSectionQueryKey)) return;

    final normalized = replyId.toLowerCase();
    ForumReply? target;
    for (final reply in replies) {
      if (reply.id.toLowerCase() == normalized) {
        target = reply;
        break;
      }
    }
    final category = target?.officialCategory;
    if (category == null || _hermandadCategoryFilter == category) return;

    setState(() => _hermandadCategoryFilter = category);
    HermandadBoardTabStore.save(widget.topicId, category);
    _syncHermandadSectionInUrl(category);
    _markHermandadCategorySeen(category);
  }

  void _scrollToReply(String replyId, {List<ReplyTreeNode>? nodes}) {
    final normalized = replyId.toLowerCase();
    final rootIndex =
        nodes == null ? null : indexOfReplyRoot(nodes, normalized);

    void attempt(int n) {
      if (!mounted) return;
      final targetContext = _replyAnchorKeys[normalized]?.currentContext;
      if (targetContext != null) {
        Scrollable.ensureVisible(
          targetContext,
          duration: n == 0
              ? const Duration(milliseconds: 450)
              : const Duration(milliseconds: 280),
          curve: Curves.easeInOut,
          alignment: 0.12,
        );
        return;
      }
      if (n >= 18) return;

      // Con lista virtualizada el ítem puede no estar montado: acercamos el scroll.
      if (rootIndex != null && _scrollController.hasClients) {
        final max = _scrollController.position.maxScrollExtent;
        final estimated = (320.0 + rootIndex * 210.0).clamp(0.0, max);
        if (n == 0 || n == 2 || n == 5 || n == 9) {
          _scrollController.jumpTo(estimated);
        }
      }

      WidgetsBinding.instance.addPostFrameCallback((_) => attempt(n + 1));
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => attempt(0));
  }

  ForumTopicKey get _topicKey =>
      ForumTopicKey(forumId: widget.forumId, topicId: widget.topicId);

  void _onBack() => popForumTopic(context, forumId: widget.forumId);

  void _onReplyTap() {
    showReplyComposeSheet(
      context,
      ref,
      forumId: widget.forumId,
      topicId: widget.topicId,
      initialOfficialCategory: _hermandadCategoryFilter,
    );
  }

  Future<void> _reportTopic() async {
    final user = ref.read(currentUserProvider);
    if (user == null) {
      await context.push(
        '/login?redirect=${Uri.encodeComponent(forumTopicLocation(widget.forumId, widget.topicId))}',
      );
      return;
    }
    if (user.id ==
        ref.read(forumTopicProvider(_topicKey)).asData?.value?.authorId) {
      return;
    }
    await submitContentReport(
      context: context,
      ref: ref,
      reporterId: user.id,
      targetType: 'topic',
      targetId: widget.topicId,
      dialogTitle: 'Reportar tema',
    );
  }

  Future<void> _reportReply(ForumReply reply) async {
    final user = ref.read(currentUserProvider);
    if (user == null) {
      await context.push(
        '/login?redirect=${Uri.encodeComponent(forumTopicLocation(widget.forumId, widget.topicId))}',
      );
      return;
    }
    if (user.id == reply.authorId) return;
    await submitContentReport(
      context: context,
      ref: ref,
      reporterId: user.id,
      targetType: 'reply',
      targetId: reply.id,
      dialogTitle: 'Reportar respuesta',
    );
  }

  bool _canReportReply(ForumReply reply) {
    final user = ref.read(currentUserProvider);
    return user != null && user.id != reply.authorId && !reply.isDeleted;
  }

  bool _canModerateCurrentForum() {
    final isAdmin = ref.read(isAdminProvider);
    final moderatedForums =
        ref.read(moderatedForumIdsProvider).asData?.value ?? {};
    return canModerateForum(
      forumId: widget.forumId,
      isAdmin: isAdmin,
      moderatedForumIds: moderatedForums,
    );
  }

  Future<void> _banReplyAuthorFromForum(ForumReply reply) async {
    final authorId = reply.authorId;
    if (authorId == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Expulsar a ${reply.authorHandle}?'),
        content: const Text(
          'No podrá participar en este foro. No es una suspensión global de la app.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Expulsar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await ref.read(permissionsRepositoryProvider).banFromForum(
            profileId: authorId,
            forumId: widget.forumId,
            reason: 'Expulsión desde moderación de respuesta',
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${reply.authorHandle} expulsado del foro')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se pudo expulsar del foro')),
        );
      }
    }
  }

  ReplyManageOptions? _manageOptionsFor(
    ForumReply reply,
    List<ForumReply> allReplies,
    ForumTopic topic,
  ) {
    if (!ref.read(supabaseReadyProvider)) return null;

    final userId = ref.read(currentUserProvider)?.id;
    final profile = ref.read(currentUserProfileProvider).asData?.value;
    final hermandadTopics =
        ref.read(hermandadTopicIdsProvider).asData?.value ?? {};
    final isHermandadBoard = widget.forumId == 'hermandades';
    final canModerate = _canModerateCurrentForum();
    final hasChildren = replyHasChildReplies(reply, allReplies);
    final canEditOfficial = isHermandadBoard &&
        reply.isOfficial &&
        canEditOfficialHermandadPost(
          reply: reply,
          topicId: widget.topicId,
          userId: userId,
          isAdmin: profile?.isAdmin == true,
          isVerified: profile?.isVerified == true,
          hermandadTopicIds: hermandadTopics,
        );
    final canEdit = canEditOfficial ||
        canAuthorEditReply(
          reply,
          userId,
          hasChildReplies: hasChildren,
        );
    final canDelete = canAuthorDeleteReply(reply, userId) ||
        canForumModeratorDeleteReply(reply: reply, canModerate: canModerate);
    final canFeature = canFeatureReply(
      topic: topic,
      reply: reply,
      userId: userId,
      isAdmin: profile?.isAdmin == true,
      isVerified: profile?.isVerified == true,
      hermandadTopicIds: hermandadTopics,
    );
    final canBan = canModerate &&
        reply.authorId != null &&
        reply.authorId != userId &&
        !reply.isDeleted;

    if (!canEdit && !canDelete && !canFeature && !canBan) return null;

    return ReplyManageOptions(
      canEdit: canEdit,
      canDelete: canDelete,
      canFeature: canFeature,
      isFeatured: reply.isFeatured,
      pinOfficialStyle: isHermandadBoard && reply.isOfficial,
      canBanFromForum: canBan,
      onEdit: canEdit
          ? () => canEditOfficial
              ? showHermandadOfficialEditSheet(
                  context,
                  ref,
                  forumId: widget.forumId,
                  topicId: widget.topicId,
                  reply: reply,
                )
              : _editReply(reply)
          : null,
      onDelete: canDelete ? () => _deleteReply(reply) : null,
      onToggleFeature: canFeature ? () => _toggleFeatured(reply) : null,
      onBanFromForum: canBan ? () => _banReplyAuthorFromForum(reply) : null,
    );
  }

  Future<void> _toggleFeatured(ForumReply reply) async {
    final isOfficialPin =
        widget.forumId == 'hermandades' && reply.isOfficial;

    if (isOfficialPin) {
      if (reply.isFeatured) {
        final ok = await confirmUnpinOfficialPost(context);
        if (!ok || !mounted) return;
      } else {
        final ok = await confirmPinOfficialPost(context);
        if (!ok || !mounted) return;
      }
    }

    try {
      await ref.read(forumsRepositoryProvider).setReplyFeatured(
            replyId: reply.id,
            featured: !reply.isFeatured,
            officialHermandadPin: isOfficialPin,
          );
      await refreshTopicReplies(ref, widget.topicId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isOfficialPin
                  ? reply.isFeatured
                      ? 'Comunicado ya no está fijado'
                      : 'Comunicado fijado arriba del tablón'
                  : reply.isFeatured
                      ? 'Respuesta ya no está destacada'
                      : 'Respuesta destacada',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isOfficialPin
                  ? 'No se pudo fijar. ¿Ejecutaste hermandad_official_edit.sql?'
                  : 'No se pudo destacar la respuesta',
            ),
          ),
        );
      }
    }
  }

  Future<void> _requestTopicClose(ForumTopic topic) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Solicitar cierre del hilo?'),
        content: const Text(
          'La Junta revisará tu solicitud. Si se aprueba, el tema quedará cerrado.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Enviar solicitud'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await ref.read(forumsRepositoryProvider).requestTopicClose(topic.id);
      invalidateTopicData(
        ref,
        forumId: widget.forumId,
        topicId: widget.topicId,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Solicitud de cierre enviada a la Junta')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se pudo enviar. ¿Ejecutaste roles_v2.sql?'),
          ),
        );
      }
    }
  }

  Future<void> _editReply(ForumReply reply) async {
    await showReplyEditSheet(
      context,
      ref,
      forumId: widget.forumId,
      topicId: widget.topicId,
      reply: reply,
    );
  }

  Future<void> _deleteReply(ForumReply reply) async {
    final confirmed = await confirmSoftDeleteReply(context);
    if (confirmed != true || !mounted) return;

    try {
      await ref
          .read(
            replyEditControllerProvider(
              ReplyEditTarget(
                forumId: widget.forumId,
                topicId: widget.topicId,
                replyId: reply.id,
              ),
            ),
          )
          .softDelete();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Comentario eliminado. Queda registrado para moderación.',
            ),
          ),
        );
      }
    } on ReplyModerationException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.userMessage)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No se pudo eliminar. ¿Ejecutaste forum_reply_edit_delete.sql?',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final topicKey = _topicKey;

    final supabaseReady = ref.watch(supabaseReadyProvider);

    final forum =
        ref.watch(forumPillarProvider(widget.forumId)).asData?.value ??
        (supabaseReady ? null : forumById(widget.forumId));

    final topicAsync = ref.watch(forumTopicProvider(topicKey));

    final topic =
        topicAsync.asData?.value ??
        (supabaseReady ? null : topicById(widget.forumId, widget.topicId));

    final repliesState = ref.watch(topicRepliesStateProvider(widget.topicId));

    final userReactionsAsync =
        ref.watch(replyUserReactionsProvider(widget.topicId));
    final reactionCountsAsync =
        ref.watch(replyReactionCountsProvider(widget.topicId));

    if (supabaseReady) {
      ref.watch(topicThreadRealtimeProvider(topicKey));
    }

    if (supabaseReady && topic != null && topic.isPublished) {
      ref.watch(topicViewTrackerProvider(topicKey));
      ref.watch(topicReplyReactionsRealtimeProvider(widget.topicId));
      ref.watch(topicReactionsRealtimeProvider(widget.topicId));
    }

    if (topic == null) {
      if (supabaseReady && topicAsync.isLoading) {
        return Scaffold(
          appBar: AppBar(
            leading: IconButton(
              onPressed: _onBack,

              icon: const Icon(Icons.chevron_left),
            ),

            title: const Text('Foro'),
          ),

          body: const TopicDetailSkeleton(),
        );
      }

      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            onPressed: _onBack,

            icon: const Icon(Icons.chevron_left),
          ),

          title: const Text('Foro'),
        ),

        body: Center(
          child: Text('Tema no encontrado', style: AppTypography.bodyLarge()),
        ),
      );
    }

    final displayCommentCount = topic.commentCount;

    final displayViewCount = topicAsync.when(
      data: (t) => t?.viewCount ?? topic.viewCount,

      loading: () => topic.viewCount,

      error: (_, _) => topic.viewCount,
    );

    final userReactions = userReactionsAsync.value ?? const <String, String>{};
    final reactionCountsByReply =
        reactionCountsAsync.value ?? const <String, Map<String, int>>{};

    final showPublishedConfirmation =
        GoRouterState.of(context).uri.queryParameters['aprobado'] == '1';

    if (widget.highlightReplyId != null && topic.isPublished) {
      ref.listen(topicRepliesStateProvider(widget.topicId), (previous, next) {
        if (!next.isLoading && next.replies.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _alignSectionForHighlightedReply(next.replies);
            _scrollToHighlightedReply(replies: next.replies);
          });
        }
      });
    }

    Future<void> onReaction(ForumReply reply, String? reaction) async {
      if (!supabaseReady) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Conecta Supabase para reaccionar.')),
          );
        }
        throw const ReplyReactionCancelled();
      }

      final user = ref.read(currentUserProvider);
      if (user == null) {
        await context.push(
          '/login?redirect=${Uri.encodeComponent(forumTopicLocation(widget.forumId, widget.topicId))}',
        );
        throw const ReplyReactionCancelled();
      }

      if (!await ensureEmailVerifiedForEngage(context, ref)) {
        throw const ReplyReactionCancelled();
      }

      if (ref.read(isCurrentUserSuspendedProvider) && reaction != null) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Tu cuenta está suspendida. No puedes reaccionar.',
              ),
            ),
          );
        }
        throw const ReplyReactionCancelled();
      }

      try {
        await ref.read(replyLikesRepositoryProvider).setReaction(
              userId: user.id,
              replyId: reply.id,
              reaction: reaction,
              topicId: widget.topicId,
            );
        // Optimistic + realtime; invalidar vaciaba contadores y parecía fallar.
      } on ReplyLikesUnavailableException {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No se pudo guardar la reacción.')),
          );
        }
        rethrow;
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(replyReactionSaveErrorMessage(e))),
          );
        }
        rethrow;
      }
    }

    final isHermandadBoard = widget.forumId == 'hermandades';
    final allBoardReplies = supabaseReady
        ? repliesState.replies
        : repliesForTopic(widget.topicId);
    final pinnedHermandadReply = isHermandadBoard
        ? _pinnedHermandadReply(allBoardReplies)
        : null;
    final filteredBoardReplies = _boardFeedReplies(
      allBoardReplies,
      excludePinned: pinnedHermandadReply,
    );
    final officialCategoryNewCounts = isHermandadBoard
        ? _officialCategoryNewCounts(allBoardReplies)
        : const <String, int>{};
    final boardOfficialReplyIds = isHermandadBoard
        ? allBoardReplies
            .where((r) => r.isOfficial && !r.isDeleted)
            .map((r) => r.id)
        : const Iterable<String>.empty();
    final threadReplyIds = allBoardReplies
        .where((r) => !r.isDeleted)
        .map((r) => r.id);
    final boardTotalReactions = isHermandadBoard
        ? sumReplyReactionTotals(reactionCountsByReply, boardOfficialReplyIds)
        : sumReplyReactionTotals(reactionCountsByReply, threadReplyIds);
    final boardReactionBreakdown = isHermandadBoard
        ? mergeReactionCounts(
            boardOfficialReplyIds.map(
              (id) => reactionCountsByReply[id.toLowerCase()] ?? const {},
            ),
          )
        : mergeReactionCounts(
            threadReplyIds.map(
              (id) => reactionCountsByReply[id.toLowerCase()] ?? const {},
            ),
          );

    final profile = ref.watch(currentUserProfileProvider).asData?.value;
    final hermandadTopics =
        ref.watch(hermandadTopicIdsProvider).asData?.value ?? {};
    final canPublishOfficial = profile?.isAdmin == true ||
        (profile?.isVerified == true &&
            hermandadTopics.contains(widget.topicId));
    final pendingForTopic = canPublishOfficial && isHermandadBoard
        ? ref.watch(myHermandadPendingPostsProvider).asData?.value
        : null;
    final pendingDraftCount = pendingForTopic?.drafts
            .where((p) => p.topicId == widget.topicId)
            .length ??
        0;
    final pendingScheduledCount = pendingForTopic?.scheduled
            .where((p) => p.topicId == widget.topicId)
            .length ??
        0;

    ReplyThreadList buildReplyThreadList(
      List<ForumReply> replies, {
      required List<ForumReply> manageContext,
      bool sliver = false,
    }) {
      return ReplyThreadList(
        sliver: sliver,
        officialChannelStyle: isHermandadBoard,
        boardTopic: isHermandadBoard ? topic : null,
        nodes: buildReplyTree(replies),
        topicAuthorId: topic.authorId,
        highlightReplyId: widget.highlightReplyId,
        replyAnchorKeys: _replyAnchorKeys,
        onOfficialOpen: isHermandadBoard
            ? (r) => _openHermandadComunicadoSheet(
                  r,
                  manageContext: manageContext,
                )
            : null,
        onAuthorTap: (r) {
          if (r.authorId != null) {
            context.push('/perfil/usuario/${r.authorId}');
          }
        },
        onReplyTap: isHermandadBoard
            ? null
            : (r) => showReplyComposeSheet(
                  context,
                  ref,
                  forumId: widget.forumId,
                  topicId: widget.topicId,
                  mentionHandle: r.authorHandle,
                  parentReplyId: r.id,
                ),
        reactionCountsFor: (r) {
          final fromDb = reactionCountsByReply[r.id.toLowerCase()];
          if (fromDb != null && fromDb.isNotEmpty) {
            return normalizeReactionCounts(fromDb);
          }
          if (r.likeCount > 0) return {'❤️': r.likeCount};
          return const {};
        },
        userReactionFor: (r) => userReactions[r.id.toLowerCase()],
        onReactionChanged: onReaction,
        showReport: _canReportReply,
        onReportTap: _reportReply,
        onShareTap: topic.isPublished
            ? (r) => shareForumReplyLink(
                  context,
                  forumId: widget.forumId,
                  topicId: widget.topicId,
                  replyId: r.id,
                  section: r.officialCategory,
                  excerpt: plainTextForExcerpt(r.content, maxLength: 90),
                  authorHandle: r.authorHandle,
                )
            : null,
        manageOptionsFor: (r) => _manageOptionsFor(r, manageContext, topic),
      );
    }

    final repliesPadding = EdgeInsets.fromLTRB(
      16,
      isHermandadBoard ? 4 : 8,
      16,
      16,
    );

    List<Widget> buildHermandadFeedSlivers(
      List<ForumReply> replies, {
      required List<ForumReply> manageContext,
      bool hasMoreRemote = false,
      bool isLoadingMore = false,
    }) {
      final head = replies.take(_hermandadFeedHeadCount).toList();
      final rest = replies.length > _hermandadFeedHeadCount
          ? replies.skip(_hermandadFeedHeadCount).toList()
          : const <ForumReply>[];

      return [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          sliver: buildReplyThreadList(
            head,
            manageContext: manageContext,
            sliver: true,
          ),
        ),
        if (rest.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
              child: Text(
                'ANTERIORES EN ESTA SECCIÓN',
                style: AppTypography.labelSmall(
                  color: AppColors.textMuted,
                ).copyWith(
                  fontWeight: FontWeight.w800,
                  fontSize: 11.5,
                  letterSpacing: 1.15,
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 262,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                itemCount: rest.length + (isLoadingMore ? 1 : 0),
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, index) {
                  if (index >= rest.length) {
                      return const SizedBox(
                      width: 72,
                      height: 262,
                      child: Center(
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    );
                  }
                  final reply = rest[index];
                  return HermandadComunicadoRailCard(
                    key: ValueKey('rail_${reply.id}'),
                    reply: reply,
                    boardTopic: topic,
                    onTap: () => _openHermandadComunicadoSheet(
                      reply,
                      manageContext: manageContext,
                    ),
                  );
                },
              ),
            ),
          ),
        ] else
          const SliverToBoxAdapter(child: SizedBox(height: 4)),
      ];
    }

    List<Widget> buildRepliesSlivers() {
      SliverPadding statusSliver(Widget child) {
        return SliverPadding(
          padding: repliesPadding,
          sliver: SliverToBoxAdapter(child: child),
        );
      }

      if (!topic.isPublished) {
        return [
          statusSliver(
            Text(
              topic.isPending
                  ? 'Las respuestas se abrirán cuando la Junta apruebe el tema.'
                  : 'Este tema no admite respuestas.',
              style: AppTypography.bodyMedium(color: AppColors.textMuted),
            ),
          ),
        ];
      }

      if (!supabaseReady) {
        final replies = filteredBoardReplies;
        if (isHermandadBoard &&
            replies.isEmpty &&
            pinnedHermandadReply == null) {
          return [
            statusSliver(
              _HermandadBoardEmptyState(category: _hermandadCategoryFilter),
            ),
          ];
        }
        if (replies.isEmpty) {
          return const [SliverToBoxAdapter(child: SizedBox.shrink())];
        }
        if (isHermandadBoard) {
          return buildHermandadFeedSlivers(
            replies,
            manageContext: _visibleRepliesForBoard(allBoardReplies),
          );
        }
        return [
          SliverPadding(
            padding: repliesPadding,
            sliver: buildReplyThreadList(
              replies,
              manageContext: _visibleRepliesForBoard(allBoardReplies),
              sliver: true,
            ),
          ),
        ];
      }

      final page = repliesState;

      if (page.isLoading) {
        return [const TopicRepliesSkeleton()];
      }

      final visibleReplies = filteredBoardReplies;

      if (visibleReplies.isEmpty) {
        if (isHermandadBoard) {
          if (pinnedHermandadReply != null) {
            return const [SliverToBoxAdapter(child: SizedBox.shrink())];
          }
          return [
            statusSliver(
              _HermandadBoardEmptyState(category: _hermandadCategoryFilter),
            ),
          ];
        }

        return [
          statusSliver(
            Text(
              'Sé el primero en responder.',
              style: AppTypography.bodyMedium(color: AppColors.textMuted),
            ),
          ),
        ];
      }

      if (isHermandadBoard) {
        return buildHermandadFeedSlivers(
          visibleReplies,
          manageContext: _visibleRepliesForBoard(page.replies),
          hasMoreRemote: page.hasMore,
          isLoadingMore: page.isLoadingMore,
        );
      }

      return [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          sliver: buildReplyThreadList(
            visibleReplies,
            manageContext: _visibleRepliesForBoard(page.replies),
            sliver: true,
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          sliver: SliverToBoxAdapter(
            child: RepliesLoadMoreButton(
              loadedCount: visibleReplies.length,
              totalCount: topic.commentCount,
              isLoading: page.isLoadingMore,
              hasMore: page.hasMore,
              onLoadMore: () => loadMoreTopicReplies(ref, widget.topicId),
            ),
          ),
        ),
      ];
    }

    final isSuspended = ref.watch(isCurrentUserSuspendedProvider);
    final userId = profile?.id;
    final forumBanAsync = userId == null
        ? null
        : ref.watch(
            isForumBannedProvider((userId: userId, forumId: widget.forumId)),
          );
    final isForumBanned = forumBanAsync?.asData?.value ?? false;
    final isNoticias = isNoticiasForum(widget.forumId);
    final canReply =
        topic.acceptsReplies &&
        !isNoticias &&
        !isSuspended &&
        !isForumBanned &&
        (!isHermandadBoard || canPublishOfficial);

    return Scaffold(
      backgroundColor: AppColors.background,

      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        leading: widget.embedded
            ? const SizedBox(width: 8)
            : IconButton(
                onPressed: _onBack,
                icon: const Icon(Icons.chevron_left, color: AppColors.burgundy),
              ),

        title: _TopicDetailAppBarTitle(
          isHermandadBoard: isHermandadBoard,
          topic: topic,
          forumName: forum?.name,
        ),

        centerTitle: true,

        actions: [
          if (topic.isPublished)
            IconButton(
              onPressed: () => shareForumTopicLink(
                context,
                forumId: widget.forumId,
                topicId: widget.topicId,
                label: isHermandadBoard
                    ? parseHermandadTopicTitle(topic.title).hermandadName
                    : topic.title,
              ),
              icon: const Icon(Icons.share_outlined, color: AppColors.burgundy),
              tooltip: 'Compartir',
            ),
          const CalendarQuickAccessButton(),
          _TopicDetailOverflowMenu(
            isHermandadBoard: isHermandadBoard,
            canPublishOfficial: canPublishOfficial,
            canEditTopic: canEditTopicAsOwner(
              topic,
              ref.read(currentUserProvider)?.id,
            ),
            canModerate: _canModerateCurrentForum() && topic.isPublished,
            canDeleteTopic:
                _canModerateCurrentForum() && topic.isPublished && !topic.isSystem,
            canRequestClose: canRequestTopicClose(
              topic,
              ref.read(currentUserProvider)?.id,
            ),
            canReport: ref.watch(currentUserProvider) != null &&
                ref.watch(currentUserProvider)!.id != topic.authorId,
            onScheduledPosts: () =>
                context.push('/perfil/publicaciones-programadas'),
            onEditTopic: () => showTopicEditSheet(
              context,
              ref,
              forumId: widget.forumId,
              topic: topic,
            ),
            onModerate: () => showTopicModerationSheet(
              context,
              ref,
              forumId: widget.forumId,
              topic: topic,
            ),
            onDeleteTopic: () async {
              final deleted = await confirmAndDeleteForumTopic(
                context,
                ref,
                topic: topic,
                forumId: widget.forumId,
              );
              if (deleted && context.mounted) {
                popForumTopic(context, forumId: widget.forumId);
              }
            },
            onRequestClose: () => _requestTopicClose(topic),
            onReport: _reportTopic,
          ),
          const SizedBox(width: 4),
        ],
      ),

      body: Column(
        children: [
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                invalidateTopicData(
                  ref,

                  forumId: widget.forumId,

                  topicId: widget.topicId,
                );

                await ref.read(forumTopicProvider(topicKey).future);

                if (topic.isPublished) {
                  await refreshTopicReplies(ref, widget.topicId);
                }
              },

              child: CustomScrollView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (isHermandadBoard) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                              child: Column(
                                children: [
                                  TopicModerationBanner(
                                    status: topic.status,
                                    showPublishedConfirmation:
                                        showPublishedConfirmation,
                                  ),
                                  if (topic.isCloseRequested) ...[
                                    const SizedBox(height: 10),
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 10,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.backgroundElevated,
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: AppColors.border,
                                        ),
                                      ),
                                      child: Text(
                                        'Cierre solicitado — la Junta está revisando este hilo.',
                                        style: TopicDetailTypography.meta(
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                  if (topic.isClosed) ...[
                                    const SizedBox(height: 10),
                                    TopicClosedBanner(topic: topic),
                                  ],
                                  if (canPublishOfficial)
                                    HermandadPendingPostsBanner(
                                      draftCount: pendingDraftCount,
                                      scheduledCount: pendingScheduledCount,
                                    ),
                                ],
                              ),
                            ),
                            TopicDetailHeader(
                              topic: topic,
                              forumId: widget.forumId,
                              topicId: widget.topicId,
                              isHermandadBoard: isHermandadBoard,
                              displayCommentCount: displayCommentCount,
                              displayViewCount: displayViewCount,
                              displayTotalReactions: boardTotalReactions,
                              reactionBreakdown: boardReactionBreakdown,
                            ),
                            if (isHermandadBoard)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                                child: HermandadSeasonActsCard(
                                  topicId: widget.topicId,
                                  topicTitle: topic.title,
                                  forumId: widget.forumId,
                                  canPublish: canPublishOfficial,
                                ),
                              ),
                            if (canPublishOfficial)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                                child: HermandadOwnerSeasonStrips(topic: topic),
                              ),
                            const SizedBox(height: 8),
                          ],
                        ),
                      ),
                    ),
                  ] else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      sliver: SliverList(
                        delegate: SliverChildListDelegate([
                          TopicModerationBanner(
                            status: topic.status,
                            showPublishedConfirmation:
                                showPublishedConfirmation,
                          ),
                          if (topic.isCloseRequested) ...[
                            const SizedBox(height: 10),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.backgroundElevated,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Text(
                                'Cierre solicitado — la Junta está revisando este hilo.',
                                style: TopicDetailTypography.meta(
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          ],
                          if (topic.isClosed) ...[
                            const SizedBox(height: 10),
                            TopicClosedBanner(topic: topic),
                          ],
                        ]),
                      ),
                    ),
                  if (!isHermandadBoard)
                    SliverToBoxAdapter(
                      child: isNoticias
                          ? NoticiasStoryHeader(
                              topic: topic,
                              forumId: widget.forumId,
                              displayViewCount: displayViewCount,
                            )
                          : TopicDetailHeader(
                              topic: topic,
                              forumId: widget.forumId,
                              topicId: widget.topicId,
                              isHermandadBoard: isHermandadBoard,
                              displayCommentCount: displayCommentCount,
                              displayViewCount: displayViewCount,
                              displayTotalReactions: boardTotalReactions,
                              reactionBreakdown: boardReactionBreakdown,
                            ),
                    ),
                  if (!isHermandadBoard && !isNoticias)
                    SliverToBoxAdapter(
                      child: TopicPollCard(
                        forumId: widget.forumId,
                        topicId: widget.topicId,
                      ),
                    ),
                  if (!isHermandadBoard &&
                      !isNoticias &&
                      topic.isPublished)
                    SliverToBoxAdapter(
                      child: TopicReactionsSection(
                        topicId: widget.topicId,
                        enabled: !topic.isClosed,
                      ),
                    ),
                  if (!isHermandadBoard && topicAcceptsFeaturedAds(topic))
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      sliver: SliverToBoxAdapter(
                        child: SponsoredPlacementSlot(
                          placement: AdPlacement.featuredTopic,
                          topicId: widget.topicId,
                          style: SponsoredAdCardStyle.banner,
                          compact: true,
                          sectionLabel: 'Publicidad',
                        ),
                      ),
                    ),
                  if (!isHermandadBoard && !isNoticias && !topic.isFromX)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                      sliver: SliverToBoxAdapter(
                        child: TopicDetailRepliesHeader(
                          isHermandadBoard: false,
                          commentCount: displayCommentCount,
                          isNoticias: false,
                        ),
                      ),
                    ),
                  if (isHermandadBoard)
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: HermandadBoardTabsDelegate(
                        selected: _hermandadCategoryFilter,
                        newCounts: officialCategoryNewCounts,
                        onSelected: _onHermandadCategorySelected,
                        boardSubtitle: hermandadBoardSectionSubtitle(
                          selectedCategory: _hermandadCategoryFilter,
                          visibleCount:
                              _visibleRepliesForBoard(allBoardReplies).length,
                        ),
                      ),
                    ),
                  if (isHermandadBoard && pinnedHermandadReply != null)
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: HermandadPinnedPostDelegate(
                        reply: pinnedHermandadReply,
                        onTap: () => _scrollToReply(pinnedHermandadReply.id),
                      ),
                    ),
                  if (isHermandadBoard && pinnedHermandadReply != null)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      sliver: SliverToBoxAdapter(
                        child: buildReplyThreadList(
                          [pinnedHermandadReply],
                          manageContext: _visibleRepliesForBoard(allBoardReplies),
                        ),
                      ),
                    ),
                  // Post de una hermandad traído de X: solo reacciones.
                  if (!isNoticias && !topic.isFromX) ...buildRepliesSlivers(),
                  if (topic.isFromX)
                    const SliverToBoxAdapter(child: _XReactionsOnlyNote()),
                ],
              ),
            ),
          ),

          if (topic.isPublished && isSuspended)
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: SuspendedAccountBanner(compact: true),
            ),

          if (topic.isPublished && isForumBanned && !isSuspended)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.backgroundElevated,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.accentRed),
                ),
                child: Text(
                  'No puedes participar en este foro.',
                  style: AppTypography.bodyMedium(color: AppColors.accentRed),
                ),
              ),
            ),

          if (canReply)
            _ReplyInputBar(
              onTap: _onReplyTap,
              hint: isHermandadBoard
                  ? 'Publicar información oficial…'
                  : 'Escribe una respuesta…',
            ),
        ],
      ),
    );
  }

  Future<void> _openHermandadComunicadoSheet(
    ForumReply reply, {
    required List<ForumReply> manageContext,
  }) async {
    final topic = ref.read(forumTopicProvider(_topicKey)).asData?.value ??
        topicById(widget.forumId, widget.topicId);
    if (!mounted || topic == null) return;

    var displayReply = reply;
    if (reply.isOfficial && !reply.isDeleted) {
      try {
        final viewerId = ref.read(viewerIdProvider);
        final count = await ref
            .read(forumsRepositoryProvider)
            .incrementOfficialReplyView(reply.id, viewerId: viewerId);
        if (count != null && count > reply.viewCount) {
          displayReply = reply.copyWith(viewCount: count);
        }
      } catch (_) {}
    }

    if (!mounted) return;

    final manage = _manageOptionsFor(displayReply, manageContext, topic);
    final reactionCountsByReply =
        ref.read(replyReactionCountsProvider(widget.topicId)).asData?.value ??
            {};
    final userReactions =
        ref.read(replyUserReactionsProvider(widget.topicId)).asData?.value ??
            {};
    final fromDb = reactionCountsByReply[displayReply.id.toLowerCase()];
    final reactionCounts = (fromDb != null && fromDb.isNotEmpty)
        ? normalizeReactionCounts(fromDb)
        : (displayReply.likeCount > 0
            ? {'❤️': displayReply.likeCount}
            : const <String, int>{});

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        final maxH = MediaQuery.sizeOf(ctx).height * 0.94;
        return SizedBox(
          height: maxH,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              10,
              16,
              12 + MediaQuery.paddingOf(ctx).bottom,
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    const SizedBox(width: 40),
                    Expanded(
                      child: Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: AppColors.border,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      tooltip: 'Cerrar',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 22,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: SingleChildScrollView(
                    child: HermandadComunicadoCard(
                      reply: displayReply,
                      detailView: true,
                      boardTopic: topic,
                      manageOptions: manage,
                      reactionCounts: reactionCounts,
                      userReaction:
                          userReactions[displayReply.id.toLowerCase()],
                      onShareTap: topic.isPublished
                          ? () => shareForumReplyLink(
                                context,
                                forumId: widget.forumId,
                                topicId: widget.topicId,
                                replyId: displayReply.id,
                                section: displayReply.officialCategory,
                                excerpt: plainTextForExcerpt(
                                  displayReply.content,
                                  maxLength: 90,
                                ),
                                authorHandle: displayReply.authorHandle,
                              )
                          : null,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  ForumReply? _pinnedHermandadReply(List<ForumReply> replies) {
    if (widget.forumId != 'hermandades') return null;
    for (final reply in _visibleRepliesForBoard(replies)) {
      if (reply.isFeatured && !reply.isDeleted) return reply;
    }
    return null;
  }

  List<ForumReply> _boardFeedReplies(
    List<ForumReply> replies, {
    ForumReply? excludePinned,
  }) {
    final visible = _visibleRepliesForBoard(replies);
    if (excludePinned == null) return visible;
    final pinnedId = excludePinned.id.toLowerCase();
    return [
      for (final reply in visible)
        if (reply.id.toLowerCase() != pinnedId) reply,
    ];
  }

  List<ForumReply> _officialReplies(List<ForumReply> replies) {
    return [
      for (final reply in replies)
        if (reply.isOfficial && !reply.isDeleted) reply,
    ];
  }

  Map<String, int> _officialCategoryNewCounts(List<ForumReply> replies) {
    final counts = <String, int>{};
    for (final reply in _officialReplies(replies)) {
      if (reply.isDeleted) continue;
      final category = reply.officialCategory;
      if (category == null) continue;
      // La sección abierta no muestra badge: ya la estás viendo.
      if (category == _hermandadCategoryFilter) continue;
      final createdAt = reply.createdAt;
      if (createdAt == null) continue;
      final seenAt = _hermandadSeenAt[category];
      if (seenAt != null && !createdAt.isAfter(seenAt)) continue;
      counts[category] = (counts[category] ?? 0) + 1;
    }
    return counts;
  }

  List<ForumReply> _visibleRepliesForBoard(List<ForumReply> replies) {
    if (widget.forumId != 'hermandades') {
      return [for (final r in replies) if (!r.isDeleted) r];
    }

    final official = _officialReplies(replies);
    final filter = _hermandadCategoryFilter;
    final filtered = [
      for (final reply in official)
        if (reply.officialCategory == filter) reply,
    ];
    filtered.sort(_compareOfficialReplies);
    return filtered;
  }

  int _compareOfficialReplies(ForumReply a, ForumReply b) {
    if (a.isFeatured != b.isFeatured) {
      return a.isFeatured ? -1 : 1;
    }
    final aTime = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
    final bTime = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
    return bTime.compareTo(aTime);
  }
}

class _TopicDetailAppBarTitle extends StatelessWidget {
  const _TopicDetailAppBarTitle({
    required this.isHermandadBoard,
    required this.topic,
    required this.forumName,
  });

  final bool isHermandadBoard;
  final ForumTopic topic;
  final String? forumName;

  @override
  Widget build(BuildContext context) {
    if (isHermandadBoard) {
      return ForumEditorialTitle(
        title: parseHermandadTopicTitle(topic.title).hermandadName,
        forumId: 'hermandades',
        kicker: 'CANAL OFICIAL',
      );
    }

    final season = seasonHubLabel(topic.seasonKey);
    if (season != null && isSeasonCommunityTopicDetail(topic)) {
      return ForumEditorialTitle(
        title: season,
        forumId: topic.forumId,
        kicker: 'TEMA · ${(forumName ?? 'Foro').toUpperCase()}',
      );
    }

    return ForumEditorialTitle(
      title: forumName ?? 'Foro',
      forumId: topic.forumId,
    );
  }
}

class _HermandadBoardEmptyState extends StatelessWidget {
  const _HermandadBoardEmptyState({this.category});

  final String? category;

  @override
  Widget build(BuildContext context) {
    final section = category == null
        ? null
        : officialCategoryLabel(category!);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border.withValues(alpha: 0.7)),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.goldPale.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              category == null
                  ? Icons.campaign_outlined
                  : officialPostCategories
                      .firstWhere(
                        (item) => item.value == category,
                        orElse: () => officialPostCategories.first,
                      )
                      .icon,
              color: AppColors.burgundy,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  section == null
                      ? 'Aún no hay comunicados'
                      : 'Sin publicaciones en $section',
                  style: AppTypography.hermandadName().copyWith(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  section == null
                      ? 'Cuando la hermandad publique, aparecerán aquí.'
                      : 'Prueba otra sección o publica la primera entrada.',
                  style: AppTypography.labelSmall(
                    color: AppColors.textMuted,
                  ).copyWith(fontSize: 11.5, height: 1.25),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReplyInputBar extends ConsumerWidget {
  const _ReplyInputBar({required this.onTap, required this.hint});

  final VoidCallback onTap;
  final String hint;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentUserProfileProvider).asData?.value;

    return Material(
      color: AppColors.surface,
      elevation: 0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border(
            top: BorderSide(color: AppColors.border.withValues(alpha: 0.9)),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 10,
              offset: const Offset(0, -2),
            ),
          ],
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
            child: Row(
              children: [
                if (profile != null) ...[
                  CofradeoAvatar(
                    imageUrl: profile.avatarUrl,
                    icon: profile.avatarIcon,
                    size: 30,
                    backgroundColor: AppColors.backgroundElevated,
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: GestureDetector(
                    onTap: onTap,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.backgroundElevated,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: AppColors.border.withValues(alpha: 0.85),
                        ),
                      ),
                      child: Text(
                        hint,
                        style: TopicDetailTypography.meta(
                          color: AppColors.textMuted,
                        ).copyWith(fontSize: 12.5),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _TopicOverflowAction {
  scheduledPosts,
  editTopic,
  moderate,
  deleteTopic,
  requestClose,
  report,
}

class _TopicDetailOverflowMenu extends StatelessWidget {
  const _TopicDetailOverflowMenu({
    required this.isHermandadBoard,
    required this.canPublishOfficial,
    required this.canEditTopic,
    required this.canModerate,
    required this.canDeleteTopic,
    required this.canRequestClose,
    required this.canReport,
    required this.onScheduledPosts,
    required this.onEditTopic,
    required this.onModerate,
    required this.onDeleteTopic,
    required this.onRequestClose,
    required this.onReport,
  });

  final bool isHermandadBoard;
  final bool canPublishOfficial;
  final bool canEditTopic;
  final bool canModerate;
  final bool canDeleteTopic;
  final bool canRequestClose;
  final bool canReport;
  final VoidCallback onScheduledPosts;
  final VoidCallback onEditTopic;
  final VoidCallback onModerate;
  final VoidCallback onDeleteTopic;
  final VoidCallback onRequestClose;
  final VoidCallback onReport;

  bool get _hasItems =>
      (isHermandadBoard && canPublishOfficial) ||
      canEditTopic ||
      canModerate ||
      canDeleteTopic ||
      canRequestClose ||
      canReport;

  @override
  Widget build(BuildContext context) {
    if (!_hasItems) return const SizedBox.shrink();

    return PopupMenuButton<_TopicOverflowAction>(
      icon: const Icon(Icons.more_vert, color: AppColors.burgundy),
      tooltip: 'Más opciones',
      onSelected: (action) {
        switch (action) {
          case _TopicOverflowAction.scheduledPosts:
            onScheduledPosts();
          case _TopicOverflowAction.editTopic:
            onEditTopic();
          case _TopicOverflowAction.moderate:
            onModerate();
          case _TopicOverflowAction.deleteTopic:
            onDeleteTopic();
          case _TopicOverflowAction.requestClose:
            onRequestClose();
          case _TopicOverflowAction.report:
            onReport();
        }
      },
      itemBuilder: (context) => [
        if (isHermandadBoard && canPublishOfficial)
          const PopupMenuItem(
            value: _TopicOverflowAction.scheduledPosts,
            child: Text('Borradores y programadas'),
          ),
        if (canEditTopic)
          const PopupMenuItem(
            value: _TopicOverflowAction.editTopic,
            child: Text('Editar tema'),
          ),
        if (canModerate)
          const PopupMenuItem(
            value: _TopicOverflowAction.moderate,
            child: Text('Moderar tema'),
          ),
        if (canDeleteTopic)
          const PopupMenuItem(
            value: _TopicOverflowAction.deleteTopic,
            child: Text('Eliminar tema'),
          ),
        if (canRequestClose)
          const PopupMenuItem(
            value: _TopicOverflowAction.requestClose,
            child: Text('Solicitar cierre del hilo'),
          ),
        if (canReport)
          const PopupMenuItem(
            value: _TopicOverflowAction.report,
            child: Text('Reportar tema'),
          ),
      ],
    );
  }
}

/// Bajo las reacciones de un post de hermandad traído de X.
class _XReactionsOnlyNote extends StatelessWidget {
  const _XReactionsOnlyNote();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
      child: Row(
        children: [
          Icon(
            Icons.forum_outlined,
            size: 15,
            color: AppColors.textMuted.withValues(alpha: 0.9),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Publicación de la hermandad en X: aquí solo se reacciona, sin comentarios.',
              style: AppTypography.bodyMedium(
                color: AppColors.textMuted,
              ).copyWith(fontSize: 13, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}