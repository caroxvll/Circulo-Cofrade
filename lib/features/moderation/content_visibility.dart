import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/models/app_notification.dart';
import '../../shared/models/forum.dart';
import '../auth/auth_provider.dart';
import '../profile/profile_provider.dart';
import '../search/data/follows_repository.dart';
import 'moderation_provider.dart';

/// Qué contenido ajeno puede ver la sesión actual.
///
/// Bloquear oculta temas, respuestas, crónicas y avisos de esa persona.
/// Un perfil privado solo enseña eso a quien ya le sigue. Los tablones
/// oficiales y las noticias de Círculo Cofrade se quedan.
class ContentVisibility {
  const ContentVisibility({
    required this.viewerId,
    required this.blockedIds,
    required this.privateIds,
    required this.followingIds,
  });

  static const empty = ContentVisibility(
    viewerId: null,
    blockedIds: {},
    privateIds: {},
    followingIds: {},
  );

  final String? viewerId;
  final Set<String> blockedIds;
  final Set<String> privateIds;
  final Set<String> followingIds;

  bool hidesAuthor(String? authorId) {
    if (authorId == null || authorId.isEmpty) return false;
    if (authorId == viewerId) return false;
    if (blockedIds.contains(authorId)) return true;
    if (!privateIds.contains(authorId)) return false;
    return !followingIds.contains(authorId);
  }

  bool hidesCommunityTopic(ForumTopic topic) {
    if (topic.isSystem || topic.isEditorial) return false;
    return hidesAuthor(topic.authorId);
  }

  bool hidesNotification(AppNotification notification) {
    final authorId = notification.profileId;
    if (authorId == null || authorId.isEmpty || authorId == viewerId) {
      return false;
    }
    if (blockedIds.contains(authorId)) {
      return switch (notification.kind) {
        AppNotificationKind.userPost ||
        AppNotificationKind.mention ||
        AppNotificationKind.topicActivity ||
        AppNotificationKind.hashtagActivity ||
        AppNotificationKind.replyReaction ||
        AppNotificationKind.newFollower ||
        AppNotificationKind.followRequest ||
        AppNotificationKind.followAccepted => true,
        _ => false,
      };
    }
    if (!hidesAuthor(authorId)) return false;
    return switch (notification.kind) {
      AppNotificationKind.userPost ||
      AppNotificationKind.mention ||
      AppNotificationKind.topicActivity ||
      AppNotificationKind.replyReaction => true,
      _ => false,
    };
  }
}

final privateProfileIdsProvider = FutureProvider<Set<String>>((ref) async {
  final repo = ref.watch(profileRepositoryProvider);
  if (!repo.isAvailable) return {};
  return repo.fetchPrivateProfileIds();
});

final contentVisibilityProvider = FutureProvider<ContentVisibility>((ref) async {
  final viewerId = ref.watch(currentUserProvider)?.id;
  final blockedFuture = ref.watch(blockedUserIdsProvider.future);
  final privateFuture = ref.watch(privateProfileIdsProvider.future);
  final blocked = await blockedFuture;
  final privateIds = await privateFuture;

  var following = const <String>{};
  if (viewerId != null) {
    final follows = createFollowsRepository();
    if (follows.isAvailable) {
      following = await follows.fetchFollowedProfiles(viewerId);
    }
  }

  return ContentVisibility(
    viewerId: viewerId,
    blockedIds: blocked,
    privateIds: privateIds,
    followingIds: following,
  );
});
