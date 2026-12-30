import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/forum_text_format.dart';
import '../../../shared/models/forum.dart';
import '../data/forums_repository.dart';
import '../forums_provider.dart';
import '../models/topic_poll.dart';
import '../utils/noticias_forum.dart';
import 'forum_compose_field.dart';
import 'forum_compose_sheet_header.dart';
import 'forum_compose_sheet_layout.dart';
import '../../../core/widgets/image_source_credit.dart';
import 'topic_photos_picker.dart';
import 'topic_poll_compose_section.dart';
import '../../../core/errors/report_error.dart';

Future<void> showTopicEditSheet(
  BuildContext context,
  WidgetRef ref, {
  required String forumId,
  required ForumTopic topic,
}) async {
  if (!context.mounted) return;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    isDismissible: true,
    enableDrag: true,
    backgroundColor: AppColors.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => _TopicEditSheet(forumId: forumId, topic: topic),
  );
}

class _TopicEditSheet extends ConsumerStatefulWidget {
  const _TopicEditSheet({required this.forumId, required this.topic});

  final String forumId;
  final ForumTopic topic;

  @override
  ConsumerState<_TopicEditSheet> createState() => _TopicEditSheetState();
}

/// Opción de encuesta en edición. [votes] > 0 → no se cambia ni se quita.
class _PollOptionDraft {
  _PollOptionDraft({this.id, String label = '', this.votes = 0})
      : controller = TextEditingController(text: label);

  final String? id;
  final TextEditingController controller;
  final int votes;

  bool get locked => votes > 0;
}

class _TopicEditSheetState extends ConsumerState<_TopicEditSheet> {
  late final TextEditingController _titleController;
  late final TextEditingController _bodyController;
  late final TextEditingController _coverCreditController;
  late List<TopicPhoto> _photos;
  var _submitting = false;
  String? _error;

  // Encuesta
  final _pollQuestionController = TextEditingController();
  final List<_PollOptionDraft> _pollOptions = [];
  TopicPoll? _poll;
  var _pollLoaded = false;
  var _addPoll = false;

  bool get _isHermandades => widget.forumId == 'hermandades';
  bool get _supportsPoll => !_isHermandades && !isNoticiasForum(widget.forumId);

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.topic.title);
    _bodyController = TextEditingController(text: widget.topic.body);
    _photos = [
      for (final url in widget.topic.editorialImageUrls) TopicPhoto.remote(url),
    ];
    _coverCreditController = TextEditingController(
      text: widget.topic.coverImageCredit ?? '',
    );
  }

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    _coverCreditController.dispose();
    _pollQuestionController.dispose();
    for (final option in _pollOptions) {
      option.controller.dispose();
    }
    super.dispose();
  }

  void _initPoll(TopicPoll? poll) {
    if (_pollLoaded) return;
    _pollLoaded = true;
    _poll = poll;
    if (poll != null) {
      _pollQuestionController.text = poll.question;
      _pollOptions.addAll([
        for (final option in poll.options)
          _PollOptionDraft(id: option.id, label: option.label, votes: option.voteCount),
      ]);
    } else {
      _pollOptions.addAll([_PollOptionDraft(), _PollOptionDraft()]);
    }
  }

  bool get _pollEditable => _poll != null && !_poll!.isClosed;

  bool _pollChanged() {
    final poll = _poll;
    if (poll == null) return false;
    if (_pollQuestionController.text.trim() != poll.question.trim()) return true;
    final current = _pollOptions
        .where((o) => o.controller.text.trim().isNotEmpty)
        .map((o) => '${o.id}|${o.controller.text.trim()}')
        .toList();
    final original = [for (final o in poll.options) '${o.id}|${o.label.trim()}'];
    if (current.length != original.length) return true;
    for (var i = 0; i < current.length; i++) {
      if (current[i] != original[i]) return true;
    }
    return false;
  }

  String? _validatePoll() {
    final q = _pollQuestionController.text.trim();
    if (q.length < 5 || q.length > 200) {
      return 'La pregunta de la encuesta debe tener entre 5 y 200 caracteres.';
    }
    final filled = _pollOptions.where((o) => o.controller.text.trim().isNotEmpty).toList();
    if (filled.length < TopicPollComposeSection.minOptions) {
      return 'La encuesta necesita al menos 2 opciones.';
    }
    if (filled.length > TopicPollComposeSection.maxOptions) {
      return 'Máximo ${TopicPollComposeSection.maxOptions} opciones.';
    }
    if (filled.any((o) => o.controller.text.trim().length > 80)) {
      return 'Cada opción puede tener como máximo 80 caracteres.';
    }
    return null;
  }

  Future<void> _submit() async {
    final title = _titleController.text.trim();
    final body = _bodyController.text.trim();
    if (title.length < 3 || body.isEmpty) {
      setState(() => _error = 'El título y el mensaje son obligatorios.');
      return;
    }

    final touchesPoll = _supportsPoll && ((_pollEditable && _pollChanged()) || (_poll == null && _addPoll));
    if (touchesPoll) {
      final pollError = _validatePoll();
      if (pollError != null) {
        setState(() => _error = pollError);
        return;
      }
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    final repo = ref.read(forumsRepositoryProvider);
    final topicId = widget.topic.id;
    try {
      await repo.updateTopicAsOwner(
        topicId: topicId,
        title: title,
        body: body,
        excerpt: plainTextForExcerpt(body),
      );

      final urls = await resolveTopicPhotoUrls(
        _photos,
        (bytes) => repo.uploadTopicImage(topicId: topicId, bytes: bytes),
      );
      await repo.setTopicPhotosAsOwner(
        topicId: topicId,
        coverImageUrl: urls.isEmpty ? null : urls.first,
        galleryImageUrls: urls.skip(1).toList(),
        coverImageCredit: urls.isEmpty
            ? ''
            : (sanitizeImageCredit(_coverCreditController.text) ?? ''),
      );

      if (touchesPoll) {
        final pollsRepo = ref.read(topicPollsRepositoryProvider);
        if (_poll != null) {
          await pollsRepo.updatePoll(
            pollId: _poll!.id,
            question: _pollQuestionController.text,
            options: [
              for (final option in _pollOptions)
                if (option.controller.text.trim().isNotEmpty)
                  (id: option.id, label: option.controller.text.trim()),
            ],
          );
        } else {
          await pollsRepo.createPoll(
            topicId: topicId,
            question: _pollQuestionController.text,
            options: [for (final o in _pollOptions) o.controller.text],
          );
        }
        ref.invalidate(topicPollProvider(topicId));
      }

      invalidateTopicData(ref, forumId: widget.forumId, topicId: topicId);
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Tema actualizado')),
        );
      }
    } on TopicCoverTooLargeException {
      if (mounted) {
        setState(() => _error = 'Una foto es demasiado grande. Prueba con otra más ligera.');
      }
    } on PostgrestException catch (e) {
      if (mounted) {
        setState(() => _error = _friendlyPollError(e.message));
      }
    } catch (error, stack) {
      reportError(error, stack, where: 'topic_edit_sheet');
      if (mounted) setState(() => _error = 'No se pudo guardar los cambios.');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  String _friendlyPollError(String message) {
    final m = message.toLowerCase();
    if (m.contains('update_topic_poll') || m.contains('function') && m.contains('does not exist')) {
      return 'Falta actualizar la base de datos para editar encuestas.';
    }
    if (m.contains('ya tiene votos') || m.contains('cerrada') || m.contains('opciones') || m.contains('pregunta')) {
      return message;
    }
    return 'No se pudo guardar los cambios.';
  }

  @override
  Widget build(BuildContext context) {
    final pollAsync = _supportsPoll ? ref.watch(topicPollProvider(widget.topic.id)) : null;
    if (pollAsync != null && pollAsync.hasValue) _initPoll(pollAsync.value);

    return ForumComposeSheetLayout(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ForumComposeSheetTitleBar(
            closeEnabled: !_submitting,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Editar tema', style: AppTypography.displaySmall()),
                const SizedBox(height: 4),
                Text(
                  'Como titular del hilo puedes ajustar título, mensaje, fotos'
                  '${_supportsPoll ? ' y encuesta' : ''}.',
                  style: AppTypography.bodyMedium(color: AppColors.textMuted),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _titleController,
            decoration: const InputDecoration(
              labelText: 'Título',
              border: OutlineInputBorder(),
            ),
            maxLength: 120,
          ),
          const SizedBox(height: 12),
          ForumComposeField(
            controller: _bodyController,
            maxLines: 10,
            minLines: 5,
            toolbar: _isHermandades
                ? ForumComposeToolbar.editorial
                : ForumComposeToolbar.standard,
            hintText: _isHermandades
                ? 'Mensaje principal de la publicación…'
                : 'Mensaje principal del hilo…',
          ),
          const SizedBox(height: 16),
          TopicPhotosPicker(
            enabled: !_submitting,
            photos: _photos,
            maxPhotos: ForumsRepository.maxTopicPhotos,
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
            const SizedBox(height: 16),
            if (pollAsync == null || !pollAsync.hasValue)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(minHeight: 2, color: AppColors.gold),
              )
            else if (_poll != null)
              _PollEditor(
                enabled: !_submitting && _pollEditable,
                closed: _poll!.isClosed,
                questionController: _pollQuestionController,
                options: _pollOptions,
                onAdd: () => setState(() => _pollOptions.add(_PollOptionDraft())),
                onRemove: (index) => setState(() {
                  _pollOptions.removeAt(index).controller.dispose();
                }),
              )
            else
              TopicPollComposeSection(
                enabled: !_submitting,
                active: _addPoll,
                questionController: _pollQuestionController,
                optionControllers: [for (final o in _pollOptions) o.controller],
                onToggle: (v) => setState(() => _addPoll = v),
                onAddOption: () {
                  if (_pollOptions.length >= TopicPollComposeSection.maxOptions) return;
                  setState(() => _pollOptions.add(_PollOptionDraft()));
                },
                onRemoveOption: (index) {
                  if (_pollOptions.length <= TopicPollComposeSection.minOptions) return;
                  setState(() => _pollOptions.removeAt(index).controller.dispose());
                },
              ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: AppTypography.bodyMedium(color: AppColors.accentRed)),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _submitting ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.burgundy,
              foregroundColor: AppColors.textOnDark,
            ),
            child: _submitting
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Guardar cambios'),
          ),
        ],
      ),
    );
  }
}

/// Editor de una encuesta ya creada.
class _PollEditor extends StatelessWidget {
  const _PollEditor({
    required this.enabled,
    required this.closed,
    required this.questionController,
    required this.options,
    required this.onAdd,
    required this.onRemove,
  });

  final bool enabled;
  final bool closed;
  final TextEditingController questionController;
  final List<_PollOptionDraft> options;
  final VoidCallback onAdd;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
    final anyVotes = options.any((o) => o.locked);
    final removable = options.length > TopicPollComposeSection.minOptions;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'ENCUESTA',
          style: AppTypography.labelSmall(color: AppColors.textMuted)
              .copyWith(fontWeight: FontWeight.w700, letterSpacing: 0.6),
        ),
        const SizedBox(height: 4),
        Text(
          closed
              ? 'La encuesta está cerrada: ya no se puede editar.'
              : anyVotes
                  ? 'Puedes cambiar la pregunta y añadir opciones. Las opciones con votos no se cambian.'
                  : 'Puedes cambiar la pregunta y las opciones.',
          style: AppTypography.bodyMedium(color: AppColors.textMuted)
              .copyWith(fontSize: 12.5, height: 1.25),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: questionController,
          enabled: enabled,
          maxLength: 200,
          decoration: const InputDecoration(labelText: 'Pregunta', counterText: ''),
        ),
        const SizedBox(height: 10),
        for (var i = 0; i < options.length; i++) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: options[i].controller,
                  enabled: enabled && !options[i].locked,
                  maxLength: 80,
                  decoration: InputDecoration(
                    labelText: 'Opción ${i + 1}',
                    counterText: '',
                    helperText: options[i].locked
                        ? '${options[i].votes} voto${options[i].votes == 1 ? '' : 's'} · no se puede cambiar'
                        : null,
                  ),
                ),
              ),
              if (removable && !options[i].locked)
                IconButton(
                  onPressed: enabled ? () => onRemove(i) : null,
                  icon: const Icon(Icons.close, size: 20),
                  tooltip: 'Quitar opción',
                  color: AppColors.textMuted,
                ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        if (options.length < TopicPollComposeSection.maxOptions && !closed)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: enabled ? onAdd : null,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Añadir opción'),
              style: TextButton.styleFrom(foregroundColor: AppColors.burgundy),
            ),
          ),
      ],
    );
  }
}
