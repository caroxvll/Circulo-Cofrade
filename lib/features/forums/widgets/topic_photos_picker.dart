import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/cofradeo_network_image.dart';

/// Una foto del tema: ya subida ([url]) o recién elegida ([bytes]).
class TopicPhoto {
  const TopicPhoto.remote(String this.url) : bytes = null;
  const TopicPhoto.local(Uint8List this.bytes) : url = null;

  final String? url;
  final Uint8List? bytes;

  bool get isLocal => bytes != null;
}

/// Varias fotos para un tema de foro. La primera es la portada; las demás se
/// ven detrás, en montón, y se abren en galería.
class TopicPhotosPicker extends StatelessWidget {
  const TopicPhotosPicker({
    super.key,
    required this.photos,
    required this.onChanged,
    required this.maxPhotos,
    this.enabled = true,
    this.subtitle = 'Opcional · la primera es la portada',
  });

  final List<TopicPhoto> photos;
  final ValueChanged<List<TopicPhoto>> onChanged;
  final int maxPhotos;
  final bool enabled;
  final String subtitle;

  Future<void> _add(BuildContext context) async {
    final remaining = maxPhotos - photos.length;
    if (remaining <= 0) return;
    final picker = ImagePicker();
    final files = remaining == 1
        ? [
            ?await picker.pickImage(
              source: ImageSource.gallery,
              imageQuality: 85,
              maxWidth: 1800,
            ),
          ]
        : await picker.pickMultiImage(
            imageQuality: 85,
            maxWidth: 1800,
            limit: remaining,
          );
    if (files.isEmpty) return;
    final added = <TopicPhoto>[];
    for (final file in files.take(remaining)) {
      added.add(TopicPhoto.local(await file.readAsBytes()));
    }
    onChanged([...photos, ...added]);
    if (files.length > remaining && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Caben $maxPhotos fotos por tema.')),
      );
    }
  }

  void _remove(int index) {
    onChanged([...photos]..removeAt(index));
  }

  void _makeCover(int index) {
    final next = [...photos];
    final photo = next.removeAt(index);
    onChanged([photo, ...next]);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'FOTOS',
                style: AppTypography.labelSmall(color: AppColors.textMuted)
                    .copyWith(fontWeight: FontWeight.w700, letterSpacing: 0.6),
              ),
            ),
            Text(
              '${photos.length}/$maxPhotos',
              style: AppTypography.labelSmall(color: AppColors.textMuted),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          photos.length > 1
              ? 'Toca una foto para ponerla de portada.'
              : subtitle,
          style: AppTypography.bodyMedium(color: AppColors.textMuted)
              .copyWith(fontSize: 12.5, height: 1.25),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 92,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: photos.length + (photos.length < maxPhotos ? 1 : 0),
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              if (index == photos.length) {
                return _AddTile(
                  enabled: enabled,
                  empty: photos.isEmpty,
                  onTap: () => _add(context),
                );
              }
              return _PhotoTile(
                photo: photos[index],
                isCover: index == 0,
                enabled: enabled,
                onTap: index == 0 ? null : () => _makeCover(index),
                onRemove: () => _remove(index),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _AddTile extends StatelessWidget {
  const _AddTile({required this.enabled, required this.empty, required this.onTap});

  final bool enabled;
  final bool empty;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: empty ? 140 : 92,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.add_photo_alternate_outlined, color: AppColors.burgundy),
            const SizedBox(height: 4),
            Text(
              empty ? 'Añadir fotos' : 'Añadir',
              style: AppTypography.labelSmall(color: AppColors.burgundy)
                  .copyWith(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

class _PhotoTile extends StatelessWidget {
  const _PhotoTile({
    required this.photo,
    required this.isCover,
    required this.enabled,
    required this.onTap,
    required this.onRemove,
  });

  final TopicPhoto photo;
  final bool isCover;
  final bool enabled;
  final VoidCallback? onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final image = photo.isLocal
        ? Image.memory(photo.bytes!, fit: BoxFit.cover, width: 92, height: 92)
        : CofradeoNetworkImage(url: photo.url!, fit: BoxFit.cover, width: 92, height: 92);
    return SizedBox(
      width: 92,
      height: 92,
      child: Stack(
        children: [
          Positioned.fill(
            child: InkWell(
              onTap: enabled ? onTap : null,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isCover ? AppColors.gold : AppColors.border,
                    width: isCover ? 2 : 1,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: image,
              ),
            ),
          ),
          if (isCover)
            Positioned(
              left: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.burgundy,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  'PORTADA',
                  style: AppTypography.labelSmall(color: AppColors.textOnDark)
                      .copyWith(fontSize: 8.5, fontWeight: FontWeight.w800),
                ),
              ),
            ),
          Positioned(
            top: 3,
            right: 3,
            child: Material(
              color: Colors.black54,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: enabled ? onRemove : null,
                child: const Padding(
                  padding: EdgeInsets.all(3),
                  child: Icon(Icons.close, size: 14, color: Colors.white),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Sube las fotos nuevas y devuelve las URL en el mismo orden.
Future<List<String>> resolveTopicPhotoUrls(
  List<TopicPhoto> photos,
  Future<String> Function(Uint8List bytes) upload,
) async {
  final urls = <String>[];
  for (final photo in photos) {
    if (photo.isLocal) {
      urls.add(await upload(photo.bytes!));
    } else if (photo.url != null && photo.url!.trim().isNotEmpty) {
      urls.add(photo.url!.trim());
    }
  }
  return urls;
}
