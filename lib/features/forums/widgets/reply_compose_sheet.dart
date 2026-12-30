import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/report_error.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/image_upload_compress.dart';
import '../../../core/widgets/cofradeo_avatar.dart';
import '../../auth/auth_provider.dart';
import '../../auth/email_verification_gate.dart';
import '../../../shared/models/calendar_event.dart';
import '../../calendar/calendar_provider.dart';
import '../../permissions/permissions_provider.dart';
import '../../profile/profile_provider.dart';
import '../data/forums_repository.dart';
import '../data/hermandad_scheduled_posts_repository.dart';
import '../forums_provider.dart';
import '../hermandad_scheduled_posts_provider.dart';
import '../hermandad_scheduled_posts_screen.dart';
import '../utils/forum_navigation.dart';
import '../utils/hermandad_board_display.dart';
import '../hermandad_season_acts_provider.dart';
import '../utils/hermandad_publish_kinds.dart';
import '../utils/hermandad_season_profile.dart';
import '../utils/official_post_categories.dart';
import '../topic_detail_typography.dart';
import 'forum_compose_field.dart';
import 'forum_compose_sheet_header.dart';
import 'forum_compose_sheet_layout.dart';
import '../utils/official_post_content.dart';
import 'hermandad_official_compose_header.dart';
import 'hermandad_official_title_field.dart';
import 'hermandad_official_post_preview.dart';
import 'hermandad_post_image_picker.dart';
import 'hermandad_publish_mode_picker.dart';
import 'hermandad_publish_kind_picker.dart';
import '../topic_replies_provider.dart';
import 'scheduled_post_datetime_picker.dart';

Future<void> showReplyComposeSheet(
  BuildContext context,
  WidgetRef ref, {
  required String forumId,
  required String topicId,
  String? mentionHandle,
  String? parentReplyId,
  String? initialOfficialCategory,
}) async {
  final isAuth = ref.read(isAuthenticatedProvider);
  if (!isAuth) {
    final redirect = forumTopicLocation(forumId, topicId);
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
          content: Text('Tu cuenta está suspendida. No puedes responder.'),
        ),
      );
    }
    return;
  }

  final userId = ref.read(currentUserProvider)?.id;
  if (userId != null) {
    final banned = await ref.read(
      isForumBannedProvider((userId: userId, forumId: forumId)).future,
    );
    if (banned) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No puedes participar en este foro. Contacta con la moderación si crees que es un error.',
            ),
          ),
        );
      }
      return;
    }
  }

  if (!ref.read(supabaseReadyProvider)) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Conecta Supabase (env.json) para publicar respuestas reales.',
          ),
        ),
      );
    }
    return;
  }

  if (forumId == 'noticias') {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Las noticias no admiten comentarios.'),
        ),
      );
    }
    return;
  }

  if (forumId == 'hermandades') {
    final profile = ref.read(currentUserProfileProvider).asData?.value;
    final hermandadTopics = await ref.read(hermandadTopicIdsProvider.future);
    final canPostOfficial = profile?.isAdmin == true ||
        (profile?.isVerified == true &&
            hermandadTopics.contains(topicId));
    if (!canPostOfficial) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Solo la cuenta oficial de la hermandad puede publicar aquí.',
            ),
          ),
        );
      }
      return;
    }
  }

  if (!context.mounted) return;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: true,
    enableDrag: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (sheetContext) {
      return _ReplyComposeSheet(
        forumId: forumId,
        topicId: topicId,
        mentionHandle: mentionHandle,
        parentReplyId: parentReplyId,
        initialOfficialCategory: initialOfficialCategory,
      );
    },
  );
}

class _ReplyComposeSheet extends ConsumerStatefulWidget {
  const _ReplyComposeSheet({
    required this.forumId,
    required this.topicId,
    this.mentionHandle,
    this.parentReplyId,
    this.initialOfficialCategory,
  });

  final String forumId;
  final String topicId;
  final String? mentionHandle;
  final String? parentReplyId;
  final String? initialOfficialCategory;

  @override
  ConsumerState<_ReplyComposeSheet> createState() => _ReplyComposeSheetState();
}

class _ReplyComposeSheetState extends ConsumerState<_ReplyComposeSheet> {
  final _controller = TextEditingController();
  final _titleController = TextEditingController();
  bool _submitting = false;
  String _kindId = 'noticia';
  String _officialCategory = 'noticia';
  bool _alsoCalendar = false;
  SeasonPaso _paso = SeasonPaso.ambos;
  int _ensayoN = 1;
  bool _withRetranqueo = false;
  late DateTime _eventStartsAt;
  final _locationController = TextEditingController();
  String? _error;
  HermandadPublishMode _publishMode = HermandadPublishMode.now;
  late DateTime _scheduledAt;
  Uint8List? _imageBytes;
  String? _imageMime;
  String? _imageUrl;

  @override
  void initState() {
    super.initState();
    _scheduledAt = defaultHermandadScheduleTime();
    _eventStartsAt = defaultHermandadScheduleTime();
    final kind = hermandadPublishKindForSection(widget.initialOfficialCategory);
    _kindId = kind.id;
    _officialCategory = kind.officialCategory;
    _alsoCalendar = kind.canCalendar;
    final handle = widget.mentionHandle;
    if (handle != null && handle.isNotEmpty) {
      final mention = handle.startsWith('@') ? handle : '@$handle';
      _controller.text = '$mention ';
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _titleController.dispose();
    _locationController.dispose();
    super.dispose();
  }

  Future<String?> _resolveImageUrl() async {
    if (_imageBytes == null) return _imageUrl;

    final repo = ref.read(forumsRepositoryProvider);
    return repo.uploadOfficialPostImage(
      topicId: widget.topicId,
      bytes: _imageBytes!,
      mimeType: _imageMime ?? 'image/jpeg',
    );
  }

  Future<void> _submitNow(String text, {String? imageUrl}) async {
    final isOfficial = widget.forumId == 'hermandades' && _canPostOfficialNow();
    final reply = await ref
        .read(
          replyControllerProvider(
            ReplyTarget(
              forumId: widget.forumId,
              topicId: widget.topicId,
              parentReplyId: widget.parentReplyId,
              isOfficial: isOfficial,
              officialCategory: isOfficial ? _officialCategory : null,
            ),
          ),
        )
        .submit(text, imageUrl: imageUrl);

    if (isOfficial && _wantsCalendar && reply != null) {
      try {
        await _createCalendarEvent(replyId: reply.id, imageUrl: imageUrl);
      } catch (_) {
        await ref.read(forumsRepositoryProvider).softDeleteReply(reply.id);
        await refreshTopicReplies(ref, widget.topicId);
        throw const HermandadCalendarPublishException();
      }
    }

    if (mounted) Navigator.pop(context);
  }

  Future<void> _submitDraft(String text, {String? imageUrl}) async {
    await ref.read(hermandadScheduledPostControllerProvider).saveDraft(
          topicId: widget.topicId,
          forumId: widget.forumId,
          content: text,
          officialCategory: _officialCategory,
          imageUrl: imageUrl,
          calendar: _scheduledCalendar(imageUrl: imageUrl),
        );

    if (mounted) Navigator.pop(context);
  }

  Future<void> _submitScheduled(String text, {String? imageUrl}) async {
    if (!isValidHermandadScheduleTime(_scheduledAt)) {
      setState(
        () => _error = 'La fecha debe ser al menos 5 minutos en el futuro.',
      );
      return;
    }

    await ref.read(hermandadScheduledPostControllerProvider).schedule(
          topicId: widget.topicId,
          forumId: widget.forumId,
          content: text,
          officialCategory: _officialCategory,
          scheduledAt: _scheduledAt,
          imageUrl: imageUrl,
          calendar: _scheduledCalendar(imageUrl: imageUrl),
        );

    if (mounted) Navigator.pop(context);
  }

  bool get _wantsCalendar =>
      _alsoCalendar && hermandadPublishKindById(_kindId).canCalendar;

  SeasonPaso get _resolvedPaso {
    final profile = ref
            .read(hermandadSeasonProfileProvider(widget.topicId))
            .asData
            ?.value ??
        HermandadSeasonProfile.defaults;
    return profile.pasosLayout.resolvedEventPaso(_paso);
  }

  HermandadScheduledCalendar? _scheduledCalendar({String? imageUrl}) {
    if (!_wantsCalendar) return null;
    final place = _calendarPlace();
    final type = hermandadPublishKindById(_kindId).calendarEventType!;
    return HermandadScheduledCalendar(
      eventType: type,
      startsAt: _eventStartsAt,
      location: _locationController.text.trim(),
      title: place.title,
      coverImageUrl: imageUrl,
      customIconUrl: place.iconUrl,
      organizerLabel: place.organizer,
      paso: _resolvedPaso.dbValue,
      seasonNumber: type == 'ensayo' ? _ensayoN : null,
      withRetranqueo: type == 'muda' && _withRetranqueo,
    );
  }

  ({String title, String organizer, String? iconUrl}) _calendarPlace() {
    final topics =
        ref.read(forumTopicsProvider(widget.forumId)).asData?.value ?? const [];
    final topic = topics.where((item) => item.id == widget.topicId).firstOrNull;
    final parsed = topic == null
        ? (processionDay: null, hermandadName: '')
        : parseHermandadTopicTitle(topic.title);
    final profile = ref.read(currentUserProfileProvider).asData?.value;
    final organizer = parsed.hermandadName.trim().isNotEmpty
        ? parsed.hermandadName.trim()
        : (profile?.displayName.trim().isNotEmpty == true
            ? profile!.displayName.trim()
            : 'Hermandad');
    final headline = _titleController.text.trim();
    final title = headline.length >= 3
        ? headline
        : hermandadPublishKindById(_kindId).label;
    return (
      title: title,
      organizer: organizer,
      iconUrl: topic?.iconImageUrl,
    );
  }

  Future<void> _createCalendarEvent({
    required String replyId,
    String? imageUrl,
  }) async {
    final user = ref.read(currentUserProvider);
    if (user == null) return;
    final place = _calendarPlace();
    final kind = hermandadPublishKindById(_kindId);
    await ref.read(calendarRepositoryProvider).createEvent(
          userId: user.id,
          title: place.title,
          subtitle: place.organizer,
          type: EventType.fromDb(kind.calendarEventType),
          startsAt: _eventStartsAt,
          location: _locationController.text.trim(),
          organizerLabel: place.organizer,
          hermandadTopicId: widget.topicId,
          customIconUrl: place.iconUrl,
          coverImageUrl: imageUrl,
          sourceReplyId: replyId,
          status: 'published',
          dayLabel: seasonActDayLabel(
            typeDb: kind.calendarEventType ?? '',
            paso: _resolvedPaso,
            seasonN: kind.calendarEventType == 'ensayo' ? _ensayoN : null,
            withRetranqueo: _withRetranqueo,
          ),
          paso: _resolvedPaso,
          seasonNumber: kind.calendarEventType == 'ensayo' ? _ensayoN : null,
          withRetranqueo:
              kind.calendarEventType == 'muda' && _withRetranqueo,
        );
    ref.invalidate(calendarEventsProvider);
    ref.invalidate(calendarUpcomingProvider);
    ref.read(calendarEventsEpochProvider.notifier).bump();
  }

  Future<void> _submit() async {
    final isOfficialHermandad =
        widget.forumId == 'hermandades' && _canPostOfficialNow();
    final body = _controller.text.trim();
    final hasImage = _imageBytes != null || (_imageUrl?.isNotEmpty ?? false);
    final text = isOfficialHermandad
        ? joinOfficialPostContent(title: _titleController.text, body: body)
        : body;
    if (isOfficialHermandad && _titleController.text.trim().isEmpty) {
      setState(() => _error = 'Añade un título.');
      return;
    }
    if (isOfficialHermandad &&
        _wantsCalendar &&
        _locationController.text.trim().isEmpty) {
      setState(
        () => _error =
            'Indica el lugar del acto para publicarlo en el calendario.',
      );
      return;
    }
    if (text.isEmpty && !hasImage) return;

    setState(() {
      _submitting = true;
      _error = null;
    });
    final isScheduled =
        isOfficialHermandad && _publishMode == HermandadPublishMode.scheduled;
    final isDraft =
        isOfficialHermandad && _publishMode == HermandadPublishMode.draft;

    try {
      final imageUrl = isOfficialHermandad ? await _resolveImageUrl() : null;

      if (isDraft) {
        await _submitDraft(text, imageUrl: imageUrl);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Borrador guardado')),
          );
        }
      } else if (isScheduled) {
        await _submitScheduled(text, imageUrl: imageUrl);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Publicación programada')),
          );
        }
      } else {
        await _submitNow(text, imageUrl: imageUrl);
      }
    } on ImageTooLargeAfterCompressException {
      setState(
        () => _error = 'La imagen es demasiado grande incluso tras optimizarla.',
      );
    } on OfficialPostImageTooLargeException {
      setState(() => _error = 'La imagen supera 5 MB.');
    } on ForumsRemoteUnavailableException {
      setState(() => _error = 'Supabase no disponible.');
    } on HermandadCalendarPublishException {
      setState(
        () => _error =
            'No se pudo crear el evento de calendario. La publicación se ha revertido.',
      );
    } catch (error, stack) {
      reportError(error, stack, where: 'reply_compose_sheet');
      setState(
        () => _error = isDraft
            ? 'No se pudo guardar el borrador. ¿Ejecutaste hermandad_scheduled_posts_drafts.sql?'
            : isScheduled
                ? 'No se pudo programar. ¿Ejecutaste hermandad_scheduled_posts.sql?'
                : isOfficialHermandad
                    ? 'No se pudo publicar. ¿Ejecutaste hermandad_official_posts.sql y forum_official_post_images.sql?'
                    : 'No se pudo publicar la respuesta.',
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  bool _canPostOfficialNow() {
    final profile = ref.read(currentUserProfileProvider).asData?.value;
    if (profile?.isAdmin == true) return true;
    if (profile?.isVerified != true) return false;
    final topics = ref.read(hermandadTopicIdsProvider).asData?.value;
    return topics?.contains(widget.topicId) ?? false;
  }

  Future<void> _showPreview() async {
    final handle = ref.read(userHandleProvider);
    await showHermandadOfficialPostPreview(
      context,
      content: joinOfficialPostContent(
        title: _titleController.text,
        body: _controller.text,
      ),
      officialCategory: _officialCategory,
      authorHandle: handle,
      imageUrl: _imageUrl,
      imageBytes: _imageBytes,
    );
  }

  Widget _socialSubmitButton({required bool enabled}) {
    return FilledButton(
      onPressed: (_submitting || !enabled) ? null : _submit,
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.burgundy,
        disabledBackgroundColor: AppColors.burgundy.withValues(alpha: 0.35),
        foregroundColor: AppColors.textOnDark,
        disabledForegroundColor: AppColors.textOnDark.withValues(alpha: 0.85),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        minimumSize: const Size(0, 34),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: const StadiumBorder(),
        textStyle: AppTypography.buttonLabel().copyWith(fontSize: 12.5),
      ),
      child: _submitting
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.textOnDark,
              ),
            )
          : const Text('Responder'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isHermandadBoard = widget.forumId == 'hermandades';
    final canPostOfficial = _canPostOfficialNow();
    final useRichEditor = isHermandadBoard && canPostOfficial;
    final isScheduled =
        isHermandadBoard &&
        canPostOfficial &&
        _publishMode == HermandadPublishMode.scheduled;
    final socialReply = !useRichEditor;
    final profile = ref.watch(currentUserProfileProvider).asData?.value;

    return ForumComposeSheetLayout(
      padding: socialReply
          ? const EdgeInsets.fromLTRB(14, 0, 12, 0)
          : const EdgeInsets.fromLTRB(20, 0, 12, 0),
      header: useRichEditor
          ? HermandadOfficialComposeHeader(closeEnabled: !_submitting)
          : ValueListenableBuilder<TextEditingValue>(
              valueListenable: _controller,
              builder: (context, value, _) {
                final canSubmit = value.text.trim().isNotEmpty;
                return Row(
                  children: [
                    ForumComposeSheetCloseButton(enabled: !_submitting),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        widget.parentReplyId != null
                            ? 'Responder'
                            : 'Nueva respuesta',
                        style: TopicDetailTypography.meta(
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w600,
                        ).copyWith(fontSize: 13),
                      ),
                    ),
                    _socialSubmitButton(enabled: canSubmit),
                  ],
                );
              },
            ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (useRichEditor) ...[
            HermandadPublishKindPicker(
              kindId: _kindId,
              onChanged: (kind) {
                setState(() {
                  _kindId = kind.id;
                  _officialCategory = kind.officialCategory;
                  _alsoCalendar = kind.canCalendar;
                });
              },
            ),
            if (hermandadPublishKindById(_kindId).canCalendar) ...[
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeThumbColor: AppColors.burgundy,
                title: Text(
                  'También en el calendario',
                  style: AppTypography.bodyMedium(color: AppColors.textPrimary)
                      .copyWith(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                subtitle: Text(
                  'Fecha y lugar del acto en Círculo Cofrade.',
                  style: AppTypography.bodyMedium(color: AppColors.textSecondary)
                      .copyWith(fontSize: 12),
                ),
                value: _alsoCalendar,
                onChanged: _submitting
                    ? null
                    : (value) => setState(() => _alsoCalendar = value),
              ),
              if (_alsoCalendar) ...[
                ScheduledPostDatetimePicker(
                  actionLabel: 'El acto',
                  scheduledAt: _eventStartsAt,
                  onChanged: (value) => setState(() => _eventStartsAt = value),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _locationController,
                  enabled: !_submitting,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: 'Templo, casa de hermandad…',
                    filled: true,
                    fillColor: AppColors.surface,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 14,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                  ),
                ),
                ..._seasonActFields(),
              ],
            ],
            const SizedBox(height: 10),
            HermandadPublishModePicker(
              mode: _publishMode,
              onChanged: (value) => setState(() => _publishMode = value),
            ),
            if (isScheduled) ...[
              const SizedBox(height: 8),
              ScheduledPostDatetimePicker(
                scheduledAt: _scheduledAt,
                onChanged: (value) => setState(() => _scheduledAt = value),
              ),
            ],
            const SizedBox(height: 10),
            HermandadPostImagePicker(
              enabled: !_submitting,
              onChanged: ({bytes, mimeType, existingUrl}) {
                setState(() {
                  _imageBytes = bytes;
                  _imageMime = mimeType;
                  _imageUrl = existingUrl;
                });
              },
            ),
            const SizedBox(height: 10),
            HermandadOfficialTitleField(
              controller: _titleController,
              enabled: !_submitting,
            ),
            const SizedBox(height: 10),
          ],
          if (socialReply)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (profile != null) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: CofradeoAvatar(
                      imageUrl: profile.avatarUrl,
                      icon: profile.avatarIcon,
                      size: 34,
                      backgroundColor: AppColors.backgroundElevated,
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: ForumComposeField(
                    controller: _controller,
                    maxLines: 4,
                    minLines: 3,
                    dense: true,
                    showHintCaption: false,
                    toolbar: ForumComposeToolbar.standard,
                    hintText: widget.parentReplyId != null
                        ? 'Escribe tu respuesta…'
                        : '¿Qué opinas?',
                  ),
                ),
              ],
            )
          else
            ForumComposeField(
              controller: _controller,
              maxLines: 8,
              minLines: 6,
              toolbar: ForumComposeToolbar.editorial,
              hintText: 'Escribe el comunicado…',
            ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: AppTypography.bodyMedium(color: AppColors.accentRed),
            ),
          ],
          if (useRichEditor) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _submitting ? null : _showPreview,
              icon: const Icon(Icons.visibility_outlined, size: 18),
              label: const Text('Vista previa'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.burgundy,
                side: BorderSide(color: AppColors.gold.withValues(alpha: 0.35)),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
            const SizedBox(height: 8),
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
                  : Text(_submitButtonLabel(isHermandadBoard, canPostOfficial)),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _seasonActFields() {
    final type = hermandadPublishKindById(_kindId).calendarEventType;
    final profile = ref
            .watch(hermandadSeasonProfileProvider(widget.topicId))
            .asData
            ?.value ??
        HermandadSeasonProfile.defaults;
    final pasoChoices = profile.pasosLayout.eventChoices;
    final showPaso =
        (type == 'iguala' || type == 'ensayo') && pasoChoices.length > 1;
    final showN = type == 'ensayo';
    final showRetr = type == 'muda' &&
        profile.mudaMode != MudaRetranqueoMode.mudaOnly;
    if (!showPaso && !showN && !showRetr) return const [];

    return [
      const SizedBox(height: 12),
      if (showPaso) ...[
        Text(
          'Paso',
          style: AppTypography.labelSmall(color: AppColors.goldDark)
              .copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: [
            for (final paso in pasoChoices)
              ChoiceChip(
                label: Text(profile.pasosLayout.eventChipLabel(paso)),
                selected: _paso == paso,
                onSelected: (_) => setState(() => _paso = paso),
                selectedColor: AppColors.goldPale,
              ),
          ],
        ),
      ],
      if (showN) ...[
        const SizedBox(height: 10),
        Text(
          'Qué ensayo es',
          style: AppTypography.labelSmall(color: AppColors.goldDark)
              .copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: [
            for (var n = 1; n <= profile.ensayoCount.clamp(1, 8); n++)
              ChoiceChip(
                label: Text(ordinalEnsayo(n)),
                selected: _ensayoN == n,
                onSelected: (_) => setState(() => _ensayoN = n),
                selectedColor: AppColors.goldPale,
              ),
          ],
        ),
      ],
      if (showRetr) ...[
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          activeThumbColor: AppColors.burgundy,
          title: Text(
            'Incluye retranqueo',
            style: AppTypography.bodyMedium(color: AppColors.textPrimary)
                .copyWith(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          subtitle: Text(
            profile.mudaMode == MudaRetranqueoMode.withRetranqueo
                ? 'El mismo día. Cierra el check de muda y retranqueo.'
                : 'Márcalo solo si retranqueáis el mismo día.',
            style: AppTypography.bodyMedium(color: AppColors.textSecondary)
                .copyWith(fontSize: 12),
          ),
          value: _withRetranqueo,
          onChanged: _submitting
              ? null
              : (value) => setState(() => _withRetranqueo = value),
        ),
      ],
    ];
  }

  String _submitButtonLabel(bool isHermandadBoard, bool canPostOfficial) {
    if (!isHermandadBoard || !canPostOfficial) return 'Publicar respuesta';
    return switch (_publishMode) {
      HermandadPublishMode.draft => 'Guardar borrador',
      HermandadPublishMode.scheduled =>
        'Programar en ${officialCategoryLabel(_officialCategory)}',
      HermandadPublishMode.now =>
        'Publicar en ${officialCategoryLabel(_officialCategory)}',
    };
  }
}

class HermandadCalendarPublishException implements Exception {
  const HermandadCalendarPublishException();
}
