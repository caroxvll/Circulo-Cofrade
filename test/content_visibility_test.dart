import 'package:cofradeo/features/moderation/content_visibility.dart';
import 'package:cofradeo/shared/models/app_notification.dart';
import 'package:cofradeo/shared/models/forum.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const me = 'me';
  const blocked = 'blocked';
  const stranger = 'stranger';
  const followed = 'followed';

  const visibility = ContentVisibility(
    viewerId: me,
    blockedIds: {blocked},
    privateIds: {stranger, followed, me},
    followingIds: {followed},
  );

  ForumTopic topic(String authorId, {bool system = false, bool editorial = false}) {
    return ForumTopic(
      id: authorId,
      forumId: 'foro',
      title: 'Tema',
      excerpt: '',
      body: '',
      authorHandle: '@$authorId',
      timeAgo: 'ahora',
      commentCount: 0,
      viewCount: 0,
      authorId: authorId,
      isSystem: system,
      isEditorial: editorial,
    );
  }

  AppNotification notice(AppNotificationKind kind, String profileId) {
    return AppNotification(
      id: '$kind-$profileId',
      title: 'Aviso',
      subtitle: '',
      timeAgo: 'ahora',
      kind: kind,
      profileId: profileId,
    );
  }

  test('el bloqueo oculta su contenido y deja los tablones oficiales', () {
    expect(visibility.hidesAuthor(blocked), isTrue);
    expect(visibility.hidesCommunityTopic(topic(blocked)), isTrue);
    expect(
      visibility.hidesCommunityTopic(topic(blocked, system: true)),
      isFalse,
    );
    expect(
      visibility.hidesNotification(
        notice(AppNotificationKind.userPost, blocked),
      ),
      isTrue,
    );
    expect(
      visibility.hidesNotification(
        notice(AppNotificationKind.newsPublished, blocked),
      ),
      isFalse,
    );
  });

  test('un perfil privado solo se ve si ya lo sigues o es el tuyo', () {
    expect(visibility.hidesAuthor(stranger), isTrue);
    expect(visibility.hidesAuthor(followed), isFalse);
    expect(visibility.hidesAuthor(me), isFalse);
    expect(visibility.hidesCommunityTopic(topic(stranger)), isTrue);
    expect(
      visibility.hidesCommunityTopic(topic(stranger, editorial: true)),
      isFalse,
    );
    expect(
      visibility.hidesNotification(
        notice(AppNotificationKind.followRequest, stranger),
      ),
      isFalse,
    );
  });
}
