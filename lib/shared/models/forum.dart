import 'package:flutter/material.dart';

const _keepNewsGroup = Object();

enum TopicStatus { pending, published, rejected }

enum TopicCloseStatus { open, closeRequested, closed }

extension TopicCloseStatusX on TopicCloseStatus {
  static TopicCloseStatus fromDb(String? raw) => switch (raw) {
    'close_requested' => TopicCloseStatus.closeRequested,
    'closed' => TopicCloseStatus.closed,
    _ => TopicCloseStatus.open,
  };

  String get dbValue => switch (this) {
    TopicCloseStatus.open => 'open',
    TopicCloseStatus.closeRequested => 'close_requested',
    TopicCloseStatus.closed => 'closed',
  };
}

/// Pilar del foro (categoría raíz fija).
class ForumCategory {
  const ForumCategory({
    required this.id,
    required this.name,
    required this.description,
    required this.icon,
    required this.sortOrder,
    required this.topicCount,
    required this.messageCount,
    required this.lastMessageAgo,
    this.lastActivityAt,
    this.lastTopicId,
    this.lastTopicTitle,
    this.lastTopicExcerpt,
    this.isEnabled = true,
    this.isActive = false,
    this.lockedLabel,
    this.headerIcon = Icons.church,
    this.iconKey,
    this.iconImageUrl,
    this.coverImageUrl,
    this.aboutTagline,
    this.aboutBody,
    this.forumRules,
    this.createdAt,
  });

  final String id;
  final String name;
  final String description;
  final IconData icon;

  /// Menor número = más arriba en la lista.
  final int sortOrder;
  final int topicCount;
  final int messageCount;

  /// Texto relativo de la última actividad (tema o respuesta).
  final String lastMessageAgo;

  /// Momento real de esa actividad, para ordenar el feed.
  final DateTime? lastActivityAt;

  /// Hilo con actividad más reciente en este foro.
  final String? lastTopicId;
  final String? lastTopicTitle;

  /// Extracto / descripción del hilo más reciente.
  final String? lastTopicExcerpt;

  /// Si false, el pilar está oculto en FOROS (solo visible en Junta).
  final bool isEnabled;

  /// Badge «Activo» cuando la comunidad está muy viva.
  final bool isActive;

  /// Mensaje cuando está bloqueado, ej. «Se activará en Cuaresma».
  final String? lockedLabel;
  final IconData headerIcon;

  /// Clave Material (`icon_key` en Supabase) si no hay imagen.
  final String? iconKey;

  /// URL o asset remoto del icono del foro (prioridad sobre el asset empaquetado).
  final String? iconImageUrl;

  /// Portada del foro (tarjeta en la lista y hero del detalle).
  final String? coverImageUrl;

  /// Frase corta bajo el nombre en «Acerca del foro».
  final String? aboutTagline;

  /// Texto largo de presentación (si vacío, usa [description]).
  final String? aboutBody;

  /// Normas del foro, una por línea.
  final String? forumRules;

  final DateTime? createdAt;

  /// Apartado de publicaciones oficiales (no foro de debate).
  bool get isHermandadesChannel => id == 'hermandades';

  String get aboutTaglineDisplay {
    final t = aboutTagline?.trim();
    if (t != null && t.isNotEmpty) return t;
    if (isHermandadesChannel) {
      return 'Noticias, cultos, actos y patrimonio de las hermandades de Sevilla.';
    }
    final d = description.trim();
    if (d.isNotEmpty) return d;
    return 'El lugar de encuentro para todos los cofrades.';
  }

  String get aboutBodyDisplay {
    final b = aboutBody?.trim();
    if (b != null && b.isNotEmpty) return b;
    if (isHermandadesChannel) {
      return 'Este apartado no es un foro de debate. Aquí cada hermandad '
          'publica de forma oficial sus noticias, cultos, actos y patrimonio '
          'a través de su cuenta verificada.\n\n'
          'Los cofrades pueden consultar y seguir la actualidad, pero no es '
          'posible abrir temas ni comentar: el contenido lo gestionan '
          'exclusivamente las cuentas verificadas de cada hermandad.';
    }
    return description.trim();
  }

  List<String> get forumRulesList {
    final raw = forumRules?.trim();
    if (raw == null || raw.isEmpty) {
      return isHermandadesChannel
          ? defaultHermandadesRules
          : defaultForumRules;
    }
    return raw
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
  }

  static const defaultForumRules = [
    'Respeta a todos los miembros.',
    'No difundir mensajes ofensivos.',
    'No enviar spam ni publicidad.',
    'Mantén los temas dentro del ámbito del foro.',
    'Protege la privacidad de otros usuarios.',
  ];

  static const defaultHermandadesRules = [
    'Solo las hermandades con cuenta verificada pueden publicar.',
    'No está permitido abrir temas ni comentar en este apartado.',
    'El contenido es informativo: noticias, cultos, actos y patrimonio.',
    'Cada publicación es responsabilidad de la hermandad que la emite.',
    'Para dudas concretas, contacta con la hermandad por sus canales oficiales.',
  ];

  bool get isLocked => !isEnabled;
}

/// `text[]` de Postgres (o null si la columna aún no está).
List<String> parseGalleryImageUrls(Object? raw) {
  if (raw is! List) return const [];
  final urls = <String>[];
  for (final item in raw) {
    final url = item is String ? item.trim() : '';
    if (url.isEmpty) continue;
    urls.add(url);
  }
  return urls;
}

/// Origen externo de una publicación de Para ti (hoy: post de una hermandad
/// en X). Sale de las columnas `source_*` de `forum_topics`.
class TopicSource {
  const TopicSource({
    required this.kind,
    this.topicId,
    this.forumId,
    this.name,
    this.avatarUrl,
    this.handle,
    this.url,
  });

  /// `x`.
  final String kind;

  /// Tablón de la hermandad (escudo, enlace).
  final String? topicId;
  final String? forumId;

  /// Título del tablón («Domingo de Ramos · Hdad. de la Hiniesta»).
  final String? name;
  final String? avatarUrl;

  /// Sin «@».
  final String? handle;

  /// Post original.
  final String? url;

  bool get isX => kind == 'x';

  String get atHandle {
    final raw = handle?.trim() ?? '';
    if (raw.isEmpty) return '';
    return raw.startsWith('@') ? raw : '@$raw';
  }

  static String? _clean(Object? raw) {
    if (raw is! String) return null;
    final value = raw.trim();
    return value.isEmpty ? null : value;
  }

  /// Null si la fila no tiene origen (o la columna aún no existe).
  static TopicSource? fromRow(Map<String, dynamic> row) {
    final kind = _clean(row['source_kind']);
    if (kind == null) return null;
    final handle = _clean(row['source_handle']);
    return TopicSource(
      kind: kind,
      topicId: _clean(row['source_topic_id']),
      forumId: _clean(row['source_forum_id']),
      name: _clean(row['source_name']),
      avatarUrl: _clean(row['source_avatar_url']),
      handle: handle?.replaceFirst(RegExp('^@'), ''),
      url: _clean(row['source_url']),
    );
  }
}

class ForumTopic {
  const ForumTopic({
    required this.id,
    required this.forumId,
    required this.title,
    required this.excerpt,
    required this.body,
    required this.authorHandle,
    this.authorDisplayName,
    required this.timeAgo,
    required this.commentCount,
    required this.viewCount,
    this.isResolved = false,
    this.avatarIcon = Icons.face_3,
    this.authorId,
    this.authorAvatarUrl,
    this.authorVerified = false,
    this.authorTrophyPoints = 0,
    this.status = TopicStatus.published,
    this.isPinned = false,
    this.pinSortOrder = 0,
    this.isSystem = false,
    this.isEditorial = false,
    this.viaAuthorId,
    this.viaAuthorHandle,
    this.seasonKey,
    this.iconKey,
    this.iconImageUrl,
    this.coverImageUrl,
    this.coverImageCredit,
    this.galleryImageUrls = const [],
    this.videoUrl,
    this.videoPosterUrl,
    this.videoStatus,
    this.videoProvider,
    this.videoExternalId,
    this.showHubTitle = true,
    this.isListed = true,
    this.createdAt,
    this.closeStatus = TopicCloseStatus.open,
    this.isClosed = false,
    this.editedAt,
    this.rejectionReason,
    this.rejectedAt,
    this.relatedForumId,
    this.newsGroupId,
    this.calendarEventId,
    this.source,
  });

  final String id;
  final String forumId;
  final String title;
  final String excerpt;
  final String body;
  final String authorHandle;
  final String? authorDisplayName;
  final String timeAgo;
  final int commentCount;
  final int viewCount;
  final bool isResolved;
  final IconData avatarIcon;
  final String? authorId;
  final String? authorAvatarUrl;
  final bool authorVerified;
  final int authorTrophyPoints;
  final TopicStatus status;
  final bool isPinned;
  final int pinSortOrder;
  final bool isSystem;

  /// Publicación oficial de Círculo Cofrade (Para ti).
  final bool isEditorial;

  /// Redactor humano; la marca pública es Círculo Cofrade.
  final String? viaAuthorId;
  final String? viaAuthorHandle;

  /// `cuaresma`, `semana_santa` o `glorias` para reorden estacional.
  final String? seasonKey;
  final String? iconKey;

  /// Escudo / icono remoto (p. ej. tablones de hermandad).
  final String? iconImageUrl;
  final String? coverImageUrl;

  /// Origen de la portada (archivo, fotógrafo, web) para el copyright.
  final String? coverImageCredit;

  /// Fotos detrás de la portada, en orden. La de delante es [coverImageUrl].
  final List<String> galleryImageUrls;

  /// Vídeo editorial (HLS Stream o MP4 R2). Solo publicaciones oficiales.
  final String? videoUrl;
  final String? videoPosterUrl;

  /// `uploading` | `processing` | `ready` | `failed`.
  final String? videoStatus;

  /// `r2` | `stream`.
  final String? videoProvider;
  final String? videoExternalId;

  /// En hubs estacionales: mostrar icono + título sobre la portada.
  final bool showHubTitle;
  final bool isListed;
  final DateTime? createdAt;
  final TopicCloseStatus closeStatus;
  final bool isClosed;
  final DateTime? editedAt;
  final String? rejectionReason;
  final DateTime? rejectedAt;

  /// Foro etiquetado en noticias (p. ej. `pentagrama-cofrade`). No duplica el tema.
  final String? relatedForumId;

  /// Noticias unificadas a mano. Null = ficha suelta.
  final String? newsGroupId;

  /// Evento de Cuaresma del que sale esta noticia. Null si es suelta.
  final String? calendarEventId;

  /// Publicación de Para ti que viene de fuera (post de una hermandad en X).
  final TopicSource? source;

  /// Editorial traída de X: se pinta con el escudo de la hermandad.
  bool get isFromX => isEditorial && (source?.isX ?? false);

  bool get isPublished => status == TopicStatus.published;
  bool get isPending => status == TopicStatus.pending;
  bool get isRejected => status == TopicStatus.rejected;
  bool get isCloseRequested => closeStatus == TopicCloseStatus.closeRequested;

  /// Vídeo listo para reproducir (no rota «último comentario» en Para ti).
  bool get hasReadyEditorialVideo {
    final url = videoUrl?.trim();
    return isEditorial &&
        videoStatus == 'ready' &&
        url != null &&
        url.isNotEmpty;
  }

  /// Subido a Stream y aún transcodificando (HLS).
  bool get hasProcessingEditorialVideo =>
      isEditorial && videoStatus == 'processing';

  /// Hay pieza de vídeo (lista o en proceso) para UI de feed.
  bool get hasEditorialVideoMedia =>
      hasReadyEditorialVideo || hasProcessingEditorialVideo;

  String? get editorialPosterUrl {
    final poster = videoPosterUrl?.trim();
    if (poster != null && poster.isNotEmpty) return poster;
    final cover = coverImageUrl?.trim();
    if (cover != null && cover.isNotEmpty) return cover;
    return null;
  }

  /// Portada delante y el resto detrás, sin repetir ni usar un asset.
  List<String> get editorialImageUrls {
    final urls = <String>[];
    final cover = coverImageUrl?.trim();
    if (cover != null && cover.isNotEmpty && !cover.startsWith('assets/')) {
      urls.add(cover);
    }
    for (final extra in galleryImageUrls) {
      final url = extra.trim();
      if (url.isEmpty || urls.contains(url)) continue;
      urls.add(url);
    }
    return urls;
  }
  /// Noticias es solo lectura editorial: sin comentarios. Los posts de
  /// hermandades traídos de X tampoco: solo reacciones.
  bool get acceptsReplies =>
      isPublished && !isClosed && forumId != 'noticias' && !isFromX;

  int get sortTimestamp => createdAt?.millisecondsSinceEpoch ?? 0;

  ForumTopic copyWith({
    String? id,
    String? forumId,
    String? title,
    String? excerpt,
    String? body,
    String? authorHandle,
    String? authorDisplayName,
    String? timeAgo,
    int? commentCount,
    int? viewCount,
    bool? isResolved,
    IconData? avatarIcon,
    String? authorId,
    String? authorAvatarUrl,
    bool? authorVerified,
    int? authorTrophyPoints,
    TopicStatus? status,
    bool? isPinned,
    int? pinSortOrder,
    bool? isSystem,
    bool? isEditorial,
    String? viaAuthorId,
    String? viaAuthorHandle,
    String? seasonKey,
    String? iconKey,
    String? iconImageUrl,
    String? coverImageUrl,
    String? coverImageCredit,
    List<String>? galleryImageUrls,
    String? videoUrl,
    String? videoPosterUrl,
    String? videoStatus,
    String? videoProvider,
    String? videoExternalId,
    bool? showHubTitle,
    bool? isListed,
    DateTime? createdAt,
    TopicCloseStatus? closeStatus,
    bool? isClosed,
    DateTime? editedAt,
    String? rejectionReason,
    DateTime? rejectedAt,
    String? relatedForumId,
    Object? newsGroupId = _keepNewsGroup,
    String? calendarEventId,
    TopicSource? source,
  }) {
    return ForumTopic(
      id: id ?? this.id,
      forumId: forumId ?? this.forumId,
      title: title ?? this.title,
      excerpt: excerpt ?? this.excerpt,
      body: body ?? this.body,
      authorHandle: authorHandle ?? this.authorHandle,
      authorDisplayName: authorDisplayName ?? this.authorDisplayName,
      timeAgo: timeAgo ?? this.timeAgo,
      commentCount: commentCount ?? this.commentCount,
      viewCount: viewCount ?? this.viewCount,
      isResolved: isResolved ?? this.isResolved,
      avatarIcon: avatarIcon ?? this.avatarIcon,
      authorId: authorId ?? this.authorId,
      authorAvatarUrl: authorAvatarUrl ?? this.authorAvatarUrl,
      authorVerified: authorVerified ?? this.authorVerified,
      authorTrophyPoints: authorTrophyPoints ?? this.authorTrophyPoints,
      status: status ?? this.status,
      isPinned: isPinned ?? this.isPinned,
      pinSortOrder: pinSortOrder ?? this.pinSortOrder,
      isSystem: isSystem ?? this.isSystem,
      isEditorial: isEditorial ?? this.isEditorial,
      viaAuthorId: viaAuthorId ?? this.viaAuthorId,
      viaAuthorHandle: viaAuthorHandle ?? this.viaAuthorHandle,
      seasonKey: seasonKey ?? this.seasonKey,
      iconKey: iconKey ?? this.iconKey,
      iconImageUrl: iconImageUrl ?? this.iconImageUrl,
      coverImageUrl: coverImageUrl ?? this.coverImageUrl,
      coverImageCredit: coverImageCredit ?? this.coverImageCredit,
      galleryImageUrls: galleryImageUrls ?? this.galleryImageUrls,
      videoUrl: videoUrl ?? this.videoUrl,
      videoPosterUrl: videoPosterUrl ?? this.videoPosterUrl,
      videoStatus: videoStatus ?? this.videoStatus,
      videoProvider: videoProvider ?? this.videoProvider,
      videoExternalId: videoExternalId ?? this.videoExternalId,
      showHubTitle: showHubTitle ?? this.showHubTitle,
      isListed: isListed ?? this.isListed,
      createdAt: createdAt ?? this.createdAt,
      closeStatus: closeStatus ?? this.closeStatus,
      isClosed: isClosed ?? this.isClosed,
      editedAt: editedAt ?? this.editedAt,
      rejectionReason: rejectionReason ?? this.rejectionReason,
      rejectedAt: rejectedAt ?? this.rejectedAt,
      relatedForumId: relatedForumId ?? this.relatedForumId,
      newsGroupId: identical(newsGroupId, _keepNewsGroup)
          ? this.newsGroupId
          : newsGroupId as String?,
      calendarEventId: calendarEventId ?? this.calendarEventId,
      source: source ?? this.source,
    );
  }
}

class ForumReply {
  const ForumReply({
    required this.id,
    required this.topicId,
    required this.authorHandle,
    required this.timeAgo,
    required this.content,
    required this.commentCount,
    required this.likeCount,
    this.avatarIcon = Icons.church,
    this.authorId,
    this.authorAvatarUrl,
    this.authorVerified = false,
    this.authorTrophyPoints = 0,
    this.isOfficial = false,
    this.officialCategory,
    this.parentReplyId,
    this.createdAt,
    this.editedAt,
    this.deletedAt,
    this.isFeatured = false,
    this.imageUrl,
    this.viewCount = 0,
  });

  final String id;
  final String topicId;
  final String authorHandle;
  final String timeAgo;
  final String content;
  final int commentCount;
  final int likeCount;
  final IconData avatarIcon;
  final String? authorId;
  final String? authorAvatarUrl;
  final bool authorVerified;
  final int authorTrophyPoints;
  final bool isOfficial;
  final String? officialCategory;
  final String? parentReplyId;
  final DateTime? createdAt;
  final DateTime? editedAt;
  final DateTime? deletedAt;
  final bool isFeatured;
  final String? imageUrl;
  /// Visitas deduplicadas del comunicado oficial (1 por viewer/día).
  final int viewCount;

  bool get isDeleted => deletedAt != null;
  bool get isEdited => editedAt != null && !isDeleted;

  /// Texto visible en el hilo (el contenido real se conserva en BD).
  String get displayContent =>
      isDeleted ? 'Comentario eliminado por el autor.' : content;

  ForumReply copyWith({
    String? id,
    String? topicId,
    String? authorHandle,
    String? timeAgo,
    String? content,
    int? commentCount,
    int? likeCount,
    IconData? avatarIcon,
    String? authorId,
    String? authorAvatarUrl,
    bool? authorVerified,
    int? authorTrophyPoints,
    bool? isOfficial,
    String? officialCategory,
    bool clearOfficialCategory = false,
    String? parentReplyId,
    DateTime? createdAt,
    DateTime? editedAt,
    DateTime? deletedAt,
    bool? isFeatured,
    String? imageUrl,
    bool clearImageUrl = false,
    int? viewCount,
  }) {
    return ForumReply(
      id: id ?? this.id,
      topicId: topicId ?? this.topicId,
      authorHandle: authorHandle ?? this.authorHandle,
      timeAgo: timeAgo ?? this.timeAgo,
      content: content ?? this.content,
      commentCount: commentCount ?? this.commentCount,
      likeCount: likeCount ?? this.likeCount,
      avatarIcon: avatarIcon ?? this.avatarIcon,
      authorId: authorId ?? this.authorId,
      authorAvatarUrl: authorAvatarUrl ?? this.authorAvatarUrl,
      authorVerified: authorVerified ?? this.authorVerified,
      authorTrophyPoints: authorTrophyPoints ?? this.authorTrophyPoints,
      isOfficial: isOfficial ?? this.isOfficial,
      officialCategory: clearOfficialCategory
          ? null
          : (officialCategory ?? this.officialCategory),
      parentReplyId: parentReplyId ?? this.parentReplyId,
      createdAt: createdAt ?? this.createdAt,
      editedAt: editedAt ?? this.editedAt,
      deletedAt: deletedAt ?? this.deletedAt,
      isFeatured: isFeatured ?? this.isFeatured,
      imageUrl: clearImageUrl ? null : (imageUrl ?? this.imageUrl),
      viewCount: viewCount ?? this.viewCount,
    );
  }
}
