import 'package:flutter/material.dart';

import '../../../core/constants/app_assets.dart';
import '../../../shared/models/forum.dart';
import 'forum_icons.dart';

/// Imagen empaquetada en la app para un tema fijo (si existe).
///
/// Cuaresma, Semana Santa y Glorias no tienen imagen empaquetada (los
/// archivos `assets/icons/*.JPG` nunca se añadieron y salía una imagen rota):
/// usan la portada que pone la Junta o, si no hay, su icono.
String? topicBundledIconAsset(ForumTopic topic) {
  return switch (topic.id) {
    'martillo-cambio-capataces' => AppAssets.forumMartilloIcon,
    _ => null,
  };
}

IconData topicDisplayIcon(ForumTopic topic) {
  return forumIconFromKey(topic.iconKey, fallback: topic.avatarIcon);
}

/// URL remota o ruta `assets/...` para la portada del tema.
String? topicCoverImageSource(ForumTopic topic) {
  final cover = topic.coverImageUrl?.trim();
  if (cover != null && cover.isNotEmpty) return cover;
  return topicBundledIconAsset(topic);
}

bool topicCoverIsAsset(String source) => source.startsWith('assets/');
