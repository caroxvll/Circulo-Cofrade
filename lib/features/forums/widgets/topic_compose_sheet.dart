import 'package:flutter/material.dart';

import '../../../core/errors/report_error.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../admin/admin_provider.dart';
import '../../calendar/calendar_contributors_provider.dart';
import '../../auth/auth_provider.dart';
import '../../auth/email_verification_gate.dart';
import '../../permissions/permissions_provider.dart';
import '../../profile/profile_provider.dart';
import '../constants/topic_moderation_copy.dart';
import '../data/forums_repository.dart';
import '../forums_provider.dart';
import '../topic_detail_typography.dart';
import '../utils/forum_navigation.dart';
import '../news_publishers_provider.dart';
import '../utils/noticias_forum.dart';
import '../utils/topic_permissions.dart';
import 'forum_compose_field.dart';
import 'forum_compose_sheet_header.dart';
import 'forum_compose_sheet_layout.dart';
import '../../../core/widgets/image_source_credit.dart';
import 'topic_photos_picker.dart';
import 'topic_poll_compose_section.dart';

Future<void> showTopicComposeSheet(
  BuildContext context,
  WidgetRef ref, {
  required String forumId,
  String? seasonKey,
}) async {
  final isAuth = ref.read(isAuthenticatedProvider);
  if (!isAuth) {
    final redirect = forumListLocation(forumId);
    if (context.mounted) {
      await context.push('/login?redirect=${Uri.encodeComponent(redirect)}');
    }
    return;
  }

  if (!await ensureEmailVerifiedForEngage(context, ref)) return;

  if (ref.read(isCurrentUserSuspendedProvider)) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tu cuenta está suspendida. No puedes crear temas.'),
        ),
      );
    }
    return;
  }

  final isAdmin = ref.read(isAdminProvider);
  final moderatedForumIds =
      ref.read(moderatedForumIdsProvider).asData?.value ?? const <String>{};
  final userId = ref.read(currentUserProvider)?.id;
  final isNewsPublisher = userId == null
      ? false
      : await ref.read(isNewsPublisherProvider(userId).future);
  final isCalendarContributor = userId == null
      ? false
      : await ref.read(isCalendarContributorProvider(userId).future);
  if (!canCreateTopicInForum(
    forumId: forumId,
    isAdmin: isAdmin,
    moderatedForumIds: moderatedForumIds,
    isNewsPublisher: isNewsPublisher,
    isCalendarContributor: isCalendarContributor,
  )) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isNoticiasForum(forumId)
                ? 'Solo moderadores, o cuentas con acceso a noticias o al calendario, pueden publicar noticias.'
                : 'No puedes crear temas en este foro.',
          ),
        ),
      );
    }
    return;
  }

  if (!ref.read(supabaseReadyProvider)) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Conecta Supabase (env.json) para crear temas reales.',
          ),
        ),
      );
    }
    return;
  }

  if (!context.mounted) return;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: true,
    enableDrag: true,
    backgroundColor: AppColors.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (sheetContext) {
      return _TopicComposeSheet(forumId: forumId, seasonKey: seasonKey);
    },
  );
}

class _TopicComposeSheet extends ConsumerStatefulWidget {
  const _TopicComposeSheet({
    required this.forumId,
    this.seasonKey,
  });

  final String forumId;
  final String? seasonKey;

  @override
  ConsumerState<_TopicComposeSheet> createState() => _TopicComposeSheetState();
}

class _TopicComposeSheetState extends ConsumerState<_TopicComposeSheet> {
  final _titleController = TextEditingController();
  final _bodyController = TextEditingController();
  final _pollQuestionController = TextEditingController();
  final List<TextEditingController> _pollOptionControllers = [
    TextEditingController(),
    TextEditingController(),
  ];
  List<TopicPhoto> _photos = const [];
  final _coverCreditController = TextEditingController();
  String? _relatedForumId;
  bool _pollEnabled = false;
  bool _submitting = false;
  String? _error;

  bool get _isHermandades => widget.forumId == 'hermandades';
  bool get _isNoticias => isNoticiasForum(widget.forumId);
  bool get _supportsPoll => !_isHermandades && !_isNoticias;

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    _coverCreditController.dispose();
    _pollQuestionController.dispose();
    for (final c in _pollOptionControllers) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final title = _titleController.text.trim();
    final body = _bodyController.text.trim();

    if (title.length < 5) {
      setState(() => _error = 'El título debe tener al menos 5 caracteres.');
      return;
    }
    if (body.length < 10) {
      setState(() => _error = 'El mensaje debe tener al menos 10 caracteres.');
      return;
    }

    final pollCheck = TopicPollComposeSection.validate(
      active: _supportsPoll && _pollEnabled,
      question: _pollQuestionController.text,
      options: _pollOptionControllers.map((c) => c.text).toList(),
    );
    if (pollCheck.error != null) {
      setState(() => _error = pollCheck.error);
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final topic = await ref
          .read(topicControllerProvider(widget.forumId))
          .submit(
            title: title,
            body: body,
            seasonKey: widget.seasonKey,
            photos: [
              for (final photo in _photos)
                if (photo.bytes != null) photo.bytes!,
            ],
            coverImageCredit: sanitizeImageCredit(_coverCreditController.text),
            relatedForumId: _relatedForumId,
            poll: pollCheck.draft,
          );

      if (mounted) {
        Navigator.pop(context);
        final isAdmin = ref.read(isAdminProvider);
        final publishedNow = _isNoticias && isAdmin && topic.isPublished;
        ref.invalidate(pendingTopicsProvider);
        final messenger = ScaffoldMessenger.of(context);
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              publishedNow
                  ? 'Noticia publicada. Los cofrades ya pueden leerla y opinar.'
                  : TopicModerationCopy.submitSuccess,
            ),
            duration: const Duration(seconds: 5),
            persist: false,
            showCloseIcon: !publishedNow,
            action: publishedNow
                ? null
                : SnackBarAction(
                    label: 'Mi perfil',
                    onPressed: () => context.go('/perfil'),
                  ),
          ),
        );
        context.push(forumTopicLocation(widget.forumId, topic.id));
      }
    } on ForumsRemoteUnavailableException {
      setState(() => _error = 'Supabase no disponible.');
    } on TopicCoverTooLargeException {
      setState(
        () => _error =
            'La imagen es demasiado grande. Prueba con otra más ligera.',
      );
    } on NoticiasStaffRequiredException {
      setState(() => _error = 'Solo la Junta puede publicar noticias.');
    } catch (e, stack) {
      reportError(e, stack, where: 'topic_compose_sheet');
      final message = e.toString().toLowerCase();
      if (message.contains('solo la junta puede publicar noticias')) {
        setState(() => _error = 'Solo la Junta puede publicar noticias.');
      } else if (message.contains('related') ||
          message.contains('asoci')) {
        setState(
          () => _error =
              'No se pudo asociar el foro. ¿Ejecutaste noticias_related_forum.sql?',
        );
      } else {
        setState(() => _error = 'No se pudo crear el tema.');
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  List<({String id, String label})> _noticiasCategoryOptions() =>
      noticiasCategoryOptions;

  @override
  Widget build(BuildContext context) {
    final isAdmin = ref.watch(isAdminProvider);
    final publishDirect = _isNoticias && isAdmin;
    final relatedOptions =
        _isNoticias ? _noticiasCategoryOptions() : const <({String id, String label})>[];

    return ForumComposeSheetLayout(
      header: ForumComposeSheetTitleBar(
        closeEnabled: !_submitting,
        title: Text(
          _isNoticias ? 'Nueva noticia' : 'Nuevo tema',
          style: TopicDetailTypography.title(),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _titleController,
            autofocus: true,
            decoration: InputDecoration(
              hintText: _isNoticias
                  ? 'Titular de la noticia'
                  : 'Título del tema',
              labelText: 'Título',
            ),
          ),
          const SizedBox(height: 12),
          ForumComposeField(
            controller: _bodyController,
            maxLines: 8,
            minLines: 5,
            toolbar: _isHermandades || _isNoticias
                ? ForumComposeToolbar.editorial
                : ForumComposeToolbar.standard,
            hintText: _isNoticias
                ? 'Redacta la noticia con párrafos claros…'
                : _isHermandades
                    ? 'Redacta la publicación oficial con párrafos claros…'
                    : 'Redacta tu mensaje con párrafos claros…',
          ),
          if (_isNoticias && relatedOptions.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              'TIPO DE NOTICIA',
              style: AppTypography.labelSmall(
                color: AppColors.textMuted,
              ).copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Opcional · ayuda a clasificar la pieza para el lector',
              style: AppTypography.bodyMedium(
                color: AppColors.textMuted,
              ).copyWith(fontSize: 12.5, height: 1.25),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Sin etiqueta'),
                  selected: _relatedForumId == null,
                  onSelected: _submitting
                      ? null
                      : (_) => setState(() => _relatedForumId = null),
                  selectedColor: AppColors.burgundy.withValues(alpha: 0.14),
                  labelStyle: AppTypography.labelSmall(
                    color: _relatedForumId == null
                        ? AppColors.burgundyDark
                        : AppColors.textSecondary,
                  ).copyWith(fontWeight: FontWeight.w600),
                  side: BorderSide(
                    color: _relatedForumId == null
                        ? AppColors.burgundy.withValues(alpha: 0.35)
                        : AppColors.border,
                  ),
                  showCheckmark: false,
                ),
                for (final cat in relatedOptions)
                  ChoiceChip(
                    label: Text(cat.label),
                    selected: _relatedForumId == cat.id,
                    onSelected: _submitting
                        ? null
                        : (selected) => setState(
                              () => _relatedForumId =
                                  selected ? cat.id : null,
                            ),
                    selectedColor: AppColors.burgundy.withValues(alpha: 0.14),
                    labelStyle: AppTypography.labelSmall(
                      color: _relatedForumId == cat.id
                          ? AppColors.burgundyDark
                          : AppColors.textSecondary,
                    ).copyWith(fontWeight: FontWeight.w600),
                    side: BorderSide(
                      color: _relatedForumId == cat.id
                          ? AppColors.burgundy.withValues(alpha: 0.35)
                          : AppColors.border,
                    ),
                    showCheckmark: false,
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          TopicPhotosPicker(
            enabled: !_submitting,
            photos: _photos,
            maxPhotos: ForumsRepository.maxTopicPhotos,
            subtitle: _isNoticias
                ? 'Opcional · fotos o cartel de la noticia. La primera es la portada.'
                : 'Opcional · cartel, fotos… La primera es la portada.',
            onChanged: (photos) => setState(() => _photos = photos),
          ),
          if (_photos.isNotEmpty) ...[
            const SizedBox(height: 8),
            ImageSourceCreditField(
              controller: _coverCreditController,
              enabled: !_submitting,
            ),
          ],
          if (_supportsPoll) ...[
            const SizedBox(height: 8),
            TopicPollComposeSection(
              enabled: !_submitting,
              active: _pollEnabled,
              questionController: _pollQuestionController,
              optionControllers: _pollOptionControllers,
              onToggle: (v) => setState(() => _pollEnabled = v),
              onAddOption: () {
                if (_pollOptionControllers.length >=
                    TopicPollComposeSection.maxOptions) {
                  return;
                }
                setState(
                  () => _pollOptionControllers.add(TextEditingController()),
                );
              },
              onRemoveOption: (index) {
                if (_pollOptionControllers.length <=
                    TopicPollComposeSection.minOptions) {
                  return;
                }
                setState(() {
                  final c = _pollOptionControllers.removeAt(index);
                  c.dispose();
                });
              },
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: AppTypography.bodyMedium(color: AppColors.accentRed),
            ),
          ],
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _submitting ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.burgundy,
              foregroundColor: AppColors.textOnDark,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: _submitting
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    publishDirect ? 'Publicar noticia' : 'Enviar a la Junta',
                  ),
          ),
        ],
      ),
    );
  }
}
