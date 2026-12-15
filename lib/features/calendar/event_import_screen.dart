import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../shared/models/calendar_event.dart';
import '../auth/auth_provider.dart';
import '../forums/hermandad_season_acts_provider.dart';
import '../forums/utils/hermandad_season_acts.dart';
import '../forums/utils/hermandad_season_profile.dart';
import '../permissions/permissions_provider.dart';
import '../profile/profile_provider.dart';
import 'calendar_provider.dart';
import 'models/organizer_logo.dart';
import 'utils/event_import_parser.dart';

/// Carga varios eventos de golpe: ChatGPT lee el cartel y devuelve JSON,
/// se revisa en fichas editables y se crean uno a uno con `createEvent`.
/// Misma idea que «Importar eventos» de la web de admin.
Future<void> openEventImportScreen(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => const EventImportScreen(),
    ),
  );
}

enum _RowState { idle, saving, done, error }

/// Filtro de la revisión: todas, nuevas, repetidas, con problemas o creadas.
enum _ImportView { all, nuevos, repetidos, problemas, creados }

const _monthNames = [
  'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
  'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
];

String _longDate(DateTime d, {bool withYear = true}) =>
    '${d.day} de ${_monthNames[d.month - 1]}${withYear ? ' de ${d.year}' : ''}';

String _shortDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

String _clock(TimeOfDay t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

TimeOfDay? _parseClock(String raw) {
  final m = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(raw);
  if (m == null) return null;
  return TimeOfDay(hour: int.parse(m.group(1)!), minute: int.parse(m.group(2)!));
}

int _minutes(TimeOfDay t) => t.hour * 60 + t.minute;

class _ImportRow {
  _ImportRow(ParsedImportEvent p, this.key)
      : title = TextEditingController(text: p.title),
        organizer = TextEditingController(text: p.organizer),
        location = TextEditingController(text: p.location),
        titular = TextEditingController(text: p.titular),
        description = TextEditingController(text: p.description),
        type = p.type,
        date = p.date,
        endDate = p.endDate,
        time = _parseClock(p.time),
        endTime = _parseClock(p.endTime),
        rawDate = p.rawDate,
        include = p.title.trim().isNotEmpty && p.date != null;

  final int key;
  final TextEditingController title;
  final TextEditingController organizer;
  final TextEditingController location;
  final TextEditingController titular;
  final TextEditingController description;
  EventType type;
  DateTime? date;
  DateTime? endDate;
  TimeOfDay? time;
  TimeOfDay? endTime;
  final String rawDate;
  bool include;
  _RowState state = _RowState.idle;
  String error = '';
  OrganizerLogo? board;
  String? logoUrl;

  bool get locked => state == _RowState.done || state == _RowState.saving;

  /// Las repetidas se ven plegadas en una línea hasta que se abren.
  bool expanded = false;

  void dispose() {
    title.dispose();
    organizer.dispose();
    location.dispose();
    titular.dispose();
    description.dispose();
  }
}

class EventImportScreen extends ConsumerStatefulWidget {
  const EventImportScreen({super.key});

  @override
  ConsumerState<EventImportScreen> createState() => _EventImportScreenState();
}

class _EventImportScreenState extends ConsumerState<EventImportScreen> {
  final _raw = TextEditingController();
  final List<_ImportRow> _rows = [];
  var _reviewing = false;
  var _running = false;
  var _copied = false;
  String? _error;
  int _nextKey = 1;

  /// Opciones (como en la web).
  TimeOfDay _fallbackTime = const TimeOfDay(hour: 0, minute: 0);
  var _noteTbd = true;
  var _appendTitular = true;
  var _publishNow = true;

  /// Importación masiva: por defecto sin aviso push a los usuarios.
  var _notifyPush = false;

  var _view = _ImportView.all;

  /// Eventos ya en el calendario (publicados o pendientes) en las fechas importadas.
  List<CalendarEvent> _existing = const [];
  var _dupCheckFailed = false;

  /// Tablones oficiales (con escudo) y biblioteca de escudos.
  List<OrganizerLogo> _boards = const [];
  List<OrganizerLogo> _logos = const [];
  Future<void>? _catalog;

  @override
  void initState() {
    super.initState();
    _catalog = _loadCatalog();
  }

  @override
  void dispose() {
    _raw.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _loadCatalog() async {
    final repo = ref.read(calendarRepositoryProvider);
    try {
      final results = await Future.wait([
        repo.fetchHermandadOrganizerLogos(),
        repo.searchOrganizerLogos('', limit: 1000),
      ]);
      final boards = (results[0] as Map<String, OrganizerLogo>)
          .values
          .where((b) => b.hermandadTopicId?.trim().isNotEmpty == true)
          .toList()
        ..sort((a, b) => normalizeImportText(a.displayLabel)
            .compareTo(normalizeImportText(b.displayLabel)));
      _boards = boards;
      _logos = results[1] as List<OrganizerLogo>;
    } catch (_) {
      // Sin catálogo se puede importar igual; solo no se detectan tablones.
    }
  }

  // ── Detección de hermandad (misma regla que el formulario) ────────────────

  OrganizerLogo? _bestMatch(String label, Iterable<OrganizerLogo> items) {
    final organizer = label.trim();
    if (organizer.length < 3) return null;
    OrganizerLogo? best;
    var bestScore = 0;
    for (final item in items) {
      final score = [
        organizerMatchScore(organizer, item.displayLabel),
        organizerMatchScore(organizer, item.organizerKey),
      ].reduce((a, b) => a > b ? a : b);
      if (score > bestScore) {
        bestScore = score;
        best = item;
      }
    }
    return best;
  }

  void _matchRow(_ImportRow row) {
    row.board = _bestMatch(row.organizer.text, _boards);
    _refreshLogo(row);
  }

  void _refreshLogo(_ImportRow row) {
    final fromBoard = row.board?.logoUrl.trim() ?? '';
    if (fromBoard.isNotEmpty) {
      row.logoUrl = fromBoard;
      return;
    }
    final withLogo = _logos.where((l) => l.logoUrl.trim().isNotEmpty);
    final lib = _bestMatch(row.organizer.text, withLogo) ??
        (row.board == null ? null : _bestMatch(row.board!.displayLabel, withLogo));
    row.logoUrl = lib?.logoUrl.trim();
  }

  // ── Paso 1: instrucciones y texto ─────────────────────────────────────────

  Future<void> _copyPrompt() async {
    await _catalog;
    final prompt = buildChatGptEventPrompt(_boards.map((b) => b.displayLabel).toList());
    await Clipboard.setData(ClipboardData(text: prompt));
    if (!mounted) return;
    setState(() => _copied = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Instrucciones copiadas. Pégalas en ChatGPT junto al cartel.'),
      ),
    );
    Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.trim().isEmpty) return;
    setState(() => _raw.text = text);
  }

  Future<void> _analyze() async {
    FocusScope.of(context).unfocus();
    final parsed = parseImportText(_raw.text);
    if (parsed.isEmpty) {
      setState(() => _error =
          'No he encontrado eventos. Pega el JSON que devuelve ChatGPT, o texto en el que cada evento empiece por «Título:» y lleve «Fecha:».');
      return;
    }
    await _catalog;
    await _loadExisting(parsed);
    if (!mounted) return;
    setState(() {
      _error = null;
      for (final r in _rows.where((r) => r.state != _RowState.done)) {
        r.dispose();
      }
      _rows.removeWhere((r) => r.state != _RowState.done);
      for (final p in parsed) {
        final row = _ImportRow(p, _nextKey++);
        _matchRow(row);
        _rows.add(row);
      }
      // Las fichas que parecen repetidas empiezan desmarcadas.
      for (final row in _rows) {
        if (row.include && _duplicateOf(row) != null) row.include = false;
      }
      _reviewing = true;
    });
  }

  // ── Repetidos ─────────────────────────────────────────────────────────────

  Future<void> _loadExisting(List<ParsedImportEvent> parsed) async {
    final days = [
      for (final p in parsed) ...[?p.date, ?p.endDate],
    ]..sort();
    _dupCheckFailed = false;
    if (days.isEmpty) {
      _existing = const [];
      return;
    }
    try {
      final end = days.last.add(const Duration(days: 1));
      final rows = await ref
          .read(calendarRepositoryProvider)
          .fetchForDuplicateCheck(days.first, end);
      _existing = rows.where((e) {
        final c = _eventCandidate(e);
        return !c.endDay.isBefore(days.first) && c.startDay.isBefore(end);
      }).toList();
    } catch (_) {
      _existing = const [];
      _dupCheckFailed = true;
    }
  }

  DateTime _day(DateTime d) {
    final local = d.isUtc ? d.toLocal() : d;
    return DateTime(local.year, local.month, local.day);
  }

  ImportDupCandidate _eventCandidate(CalendarEvent e) {
    final start = _day(e.date);
    final span = e.spanUntil == null ? null : _day(e.spanUntil!);
    return ImportDupCandidate(
      title: e.title,
      typeDb: e.type.dbValue,
      organizer: e.organizerLabel ?? '',
      hermandadTopicId: e.hermandadTopicId,
      startDay: start,
      endDay: span != null && span.isAfter(start) ? span : start,
    );
  }

  ImportDupCandidate _rowCandidate(_ImportRow row) {
    final start = row.date!;
    final end = row.endDate;
    return ImportDupCandidate(
      title: row.title.text,
      typeDb: row.type.dbValue,
      organizer: row.organizer.text,
      hermandadTopicId: row.board?.hermandadTopicId,
      startDay: start,
      endDay: end != null && end.isAfter(start) ? end : start,
    );
  }

  /// Evento igual ya en el calendario, o ficha anterior igual en esta lista (índice).
  ({CalendarEvent? existing, int? draftIndex})? _duplicateOf(_ImportRow row) {
    if (row.state == _RowState.done || row.date == null) return null;
    final cand = _rowCandidate(row);
    for (final e in _existing) {
      if (isSameImportEvent(cand, _eventCandidate(e), organizerScore: organizerMatchScore)) {
        return (existing: e, draftIndex: null);
      }
    }
    final at = _rows.indexOf(row);
    for (var i = 0; i < at; i++) {
      final other = _rows[i];
      if (other.date == null) continue;
      if (isSameImportEvent(cand, _rowCandidate(other), organizerScore: organizerMatchScore)) {
        return (existing: null, draftIndex: i);
      }
    }
    return null;
  }

  String _existingLabel(CalendarEvent e) => duplicateEventLabel(e);

  // ── Paso 2: revisión ──────────────────────────────────────────────────────

  bool _supportsSpan(_ImportRow row) => row.type.allowsDateSpan;

  String _rangeNote(_ImportRow row) {
    final start = row.date;
    final end = row.endDate;
    if (start == null || end == null || !end.isAfter(start) || _supportsSpan(row)) {
      return '';
    }
    final sameYear = start.year == end.year;
    final sameMonth = sameYear && start.month == end.month;
    final from = sameMonth ? '${start.day}' : _longDate(start, withYear: !sameYear);
    return 'Del $from al ${_longDate(end)}.';
  }

  String _buildDescription(_ImportRow row) {
    var text = row.description.text.trim();
    final titular = row.titular.text.trim();
    if (_appendTitular && titular.isNotEmpty) {
      final haystack = normalizeImportText('${row.title.text}\n$text');
      if (!haystack.contains(normalizeImportText(titular))) {
        text = '$text${text.isEmpty ? '' : '\n\n'}Titular: $titular.';
      }
    }
    final range = _rangeNote(row);
    if (range.isNotEmpty &&
        !normalizeImportText(text).contains(normalizeImportText(range).replaceAll('.', ''))) {
      text = '$text${text.isEmpty ? '' : '\n\n'}$range';
    }
    if (_noteTbd && row.time == null) {
      text = '$text${text.isEmpty ? '' : '\n\n'}Hora por confirmar.';
    }
    return text;
  }

  List<String> _problems(_ImportRow row) {
    final out = <String>[];
    final title = row.title.text.trim();
    if (title.length < 3) out.add('Título demasiado corto (mín. 3).');
    if (title.length > 120) out.add('Título demasiado largo (${title.length}/120).');
    if (row.date == null) out.add('Falta la fecha.');
    if (row.location.text.trim().length > 160) out.add('Lugar demasiado largo (máx. 160).');
    if (_buildDescription(row).length > 1000) out.add('Descripción demasiado larga (máx. 1000).');
    if (row.time != null && row.endTime != null && _minutes(row.endTime!) <= _minutes(row.time!)) {
      out.add('La hora de fin es anterior al inicio.');
    }
    if (row.date != null && row.endDate != null && row.endDate!.isBefore(row.date!)) {
      out.add('«Hasta el» es anterior a la fecha de inicio.');
    }
    return out;
  }

  int get _pendingCount => _rows.where((r) => r.include && r.state != _RowState.done).length;
  int get _doneCount => _rows.where((r) => r.state == _RowState.done).length;

  Future<void> _createAll() async {
    final pending = _rows.where((r) => r.include && r.state != _RowState.done).toList();
    if (pending.isEmpty) return;
    final blocked = pending.where((r) => _problems(r).isNotEmpty).length;
    if (blocked > 0) {
      setState(() => _error = blocked == 1
          ? 'Corrige el evento marcado en rojo o desmárcalo.'
          : 'Corrige los $blocked eventos marcados en rojo o desmárcalos.');
      return;
    }
    final user = ref.read(currentUserProvider);
    if (user == null) return;
    final repo = ref.read(calendarRepositoryProvider);
    final handle = ref.read(currentUserProfileProvider).asData?.value.handle;
    final isAdmin = ref.read(isAdminProvider);

    setState(() {
      _error = null;
      _running = true;
    });
    final touchedMonths = <DateTime>{};
    // En serie: errores por ficha y sin saturar Supabase.
    for (final row in pending) {
      setState(() {
        row.state = _RowState.saving;
        row.error = '';
      });
      try {
        final day = row.date!;
        final start = row.time ?? _fallbackTime;
        final startsAt = DateTime(day.year, day.month, day.day, start.hour, start.minute);
        final end = row.time != null && row.endTime != null ? row.endTime : null;
        final organizer = row.organizer.text.trim();
        final spanUntil = _supportsSpan(row) && row.endDate != null && row.endDate!.isAfter(day)
            ? row.endDate
            : null;
        final dayLabel = seasonActDayLabel(
          typeDb: row.type.dbValue,
          paso: SeasonPaso.ambos,
          seasonN: row.type == EventType.ensayo ? 1 : null,
        );
        final logo = row.logoUrl?.trim() ?? '';
        await repo.createEvent(
          userId: user.id,
          title: row.title.text.trim(),
          subtitle: _buildDescription(row),
          type: row.type,
          startsAt: startsAt,
          endsAt: end == null
              ? null
              : DateTime(day.year, day.month, day.day, end.hour, end.minute),
          spanUntil: spanUntil,
          dayLabel: dayLabel.isNotEmpty ? dayLabel : row.type.cellLabel,
          location: row.location.text.trim(),
          organizerLabel: organizer,
          hermandadTopicId: row.board?.hermandadTopicId,
          publisherHandle: handle,
          customIconUrl: logo,
          timeSlots: [
            EventTimeSlot(start: _clock(start), end: end == null ? null : _clock(end)),
          ],
          // Solo el admin elige; para el resto la base de datos lo deja en revisión.
          status: isAdmin && !_publishNow ? 'pending_review' : null,
          seasonNumber: row.type == EventType.ensayo ? 1 : null,
          notifyOnPublish: _notifyPush,
        );
        if (organizer.length >= 3 && logo.isNotEmpty) {
          // Como el formulario: guarda el escudo con este nombre de organizador.
          unawaited(
            repo
                .saveOrganizerLogo(userId: user.id, organizerLabel: organizer, logoUrl: logo)
                .catchError((_) {}),
          );
        }
        touchedMonths.add(DateTime(day.year, day.month));
        if (spanUntil != null) touchedMonths.add(DateTime(spanUntil.year, spanUntil.month));
        setState(() {
          row.state = _RowState.done;
          row.include = false;
        });
      } catch (e) {
        final missingColumn = !_notifyPush && '$e'.contains('notify_on_publish');
        setState(() {
          row.state = _RowState.error;
          row.error = missingColumn ? 'Falta ejecutar supabase/calendar_event_silent_import.sql en Supabase (columna notify_on_publish). No se ha creado el evento para no mandar avisos push.' : '$e';
        });
      }
    }
    if (!mounted) return;
    for (final month in touchedMonths) {
      invalidateCalendarMonth(ref, month);
    }
    if (touchedMonths.isNotEmpty) {
      ref.read(calendarEventsEpochProvider.notifier).bump();
      ref.invalidate(hermandadSeasonActsCoverageProvider);
      ref.invalidate(seasonActsEventsProvider);
      ref.invalidate(hermandadSeasonActsProvider);
    }
    setState(() => _running = false);
    final failed = _rows.where((r) => r.state == _RowState.error).length;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '✓ $_doneCount creados${failed > 0 ? ' · ✗ $failed con error' : ''}'
          '${!isAdmin && _doneCount > 0 ? ' · pendientes de revisión de la Junta' : ''}',
        ),
      ),
    );
  }

  // ── UI ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_running,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          foregroundColor: AppColors.burgundy,
          elevation: 0,
          title: Text('Importar eventos', style: AppTypography.screenAppBarTitle()),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: _running ? null : () => Navigator.of(context).maybePop(),
          ),
          actions: [
            if (_reviewing)
              TextButton(
                onPressed: _running ? null : () => setState(() => _reviewing = false),
                child: const Text('Texto'),
              ),
          ],
        ),
        body: SafeArea(
          child: _reviewing ? _buildReview() : _buildPaste(),
        ),
        bottomNavigationBar: _reviewing ? _buildBottomBar() : null,
      ),
    );
  }

  Widget _buildPaste() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        _step('1', 'Copia las instrucciones. Llevan la fecha de hoy, los tipos de evento y los nombres de las hermandades.'),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _copyPrompt,
          icon: Icon(_copied ? Icons.check : Icons.copy_all_outlined),
          label: Text(_copied ? 'Instrucciones copiadas' : 'Copiar instrucciones para ChatGPT'),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.burgundy,
            side: const BorderSide(color: AppColors.border),
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
        ),
        const SizedBox(height: 16),
        _step('2', 'En ChatGPT, pega las instrucciones y adjunta el cartel o pega el texto del acto.'),
        const SizedBox(height: 16),
        _step('3', 'Copia el JSON que te devuelva y pégalo aquí.'),
        const SizedBox(height: 8),
        TextField(
          controller: _raw,
          minLines: 8,
          maxLines: 16,
          style: AppTypography.bodyMedium().copyWith(fontFamily: 'monospace', fontSize: 13),
          decoration: _input('JSON de ChatGPT o texto «Título: …»').copyWith(
            suffixIcon: IconButton(
              tooltip: 'Pegar',
              icon: const Icon(Icons.content_paste, color: AppColors.burgundy),
              onPressed: _pasteFromClipboard,
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, style: AppTypography.bodyMedium(color: AppColors.burgundy)),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _analyze,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.burgundy,
            padding: const EdgeInsets.symmetric(vertical: 14),
          ),
          child: const Text('Interpretar'),
        ),
        const SizedBox(height: 10),
        Text(
          'Nada se crea hasta que lo revises. La portada se añade después, editando cada evento.',
          style: AppTypography.labelSmall(color: AppColors.textMuted),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  Widget _step(String n, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 11,
          backgroundColor: AppColors.burgundy,
          child: Text(n, style: AppTypography.labelSmall(color: AppColors.textOnDark)),
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: AppTypography.bodyMedium(color: AppColors.textSecondary))),
      ],
    );
  }

  InputDecoration _input(String label) => InputDecoration(
        labelText: label,
        isDense: true,
        filled: true,
        fillColor: AppColors.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.border),
        ),
      );

  /// En qué grupo cae cada ficha (una sola vez cada una).
  _ImportView _category(_ImportRow row) {
    if (row.state == _RowState.done) return _ImportView.creados;
    if (_duplicateOf(row) != null) return _ImportView.repetidos;
    if (row.state == _RowState.error || (row.include && _problems(row).isNotEmpty)) {
      return _ImportView.problemas;
    }
    return _ImportView.nuevos;
  }

  Map<_ImportView, int> _counts() {
    final out = {for (final v in _ImportView.values) v: 0};
    for (final row in _rows) {
      out[_ImportView.all] = out[_ImportView.all]! + 1;
      final c = _category(row);
      out[c] = out[c]! + 1;
    }
    return out;
  }

  Future<void> _removeDuplicates() async {
    final dups = [for (final r in _rows) if (_category(r) == _ImportView.repetidos) r];
    if (dups.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Quitar repetidos'),
        content: Text(
          '¿Quitar de la lista ${dups.length} ficha${dups.length == 1 ? '' : 's'} '
          'que ya existe${dups.length == 1 ? '' : 'n'} o está${dups.length == 1 ? '' : 'n'} repetida${dups.length == 1 ? '' : 's'}?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.burgundy),
            child: const Text('Quitar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      for (final r in dups) {
        _rows.remove(r);
        r.dispose();
      }
      if (_view == _ImportView.repetidos) _view = _ImportView.all;
    });
  }

  Widget _summary(Map<_ImportView, int> c) {
    Widget chip(_ImportView v, String label, {Color? alert}) {
      final n = c[v] ?? 0;
      final selected = _view == v;
      return ChoiceChip(
        selected: selected,
        onSelected: (_) => setState(() => _view = v),
        selectedColor: AppColors.chipSelected,
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: n > 0 && alert != null
                    ? alert.withValues(alpha: 0.18)
                    : AppColors.backgroundElevated,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                '$n',
                style: AppTypography.labelSmall(
                  color: n > 0 && alert != null ? alert : AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        chip(_ImportView.all, 'Todos'),
        chip(_ImportView.nuevos, 'Nuevos'),
        chip(_ImportView.repetidos, 'Ya existen', alert: AppColors.goldDark),
        chip(_ImportView.problemas, 'Con problemas', alert: AppColors.burgundy),
        if ((c[_ImportView.creados] ?? 0) > 0)
          chip(_ImportView.creados, 'Creados', alert: AppColors.liveGreen),
      ],
    );
  }

  /// Ficha repetida plegada en una línea: con qué choca y qué hacer.
  Widget _compactRow(_ImportRow row) {
    final dup = _duplicateOf(row)!;
    final number = _rows.indexOf(row) + 1;
    final when = [
      if (row.date != null) _shortDate(row.date!) else 'sin fecha',
      if (row.time != null) _clock(row.time!),
      if (row.organizer.text.trim().isNotEmpty) row.organizer.text.trim(),
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 4),
      decoration: BoxDecoration(
        color: AppColors.gold.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: row.include ? AppColors.liveGreen : AppColors.gold,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '#$number · ${row.title.text.trim().isEmpty ? '(sin título)' : row.title.text.trim()}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.bodyMedium().copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          Text(when, style: AppTypography.labelSmall(color: AppColors.textSecondary)),
          const SizedBox(height: 4),
          Text(
            dup.existing != null
                ? duplicateEventLabel(dup.existing!)
                : 'Igual que la ficha #${dup.draftIndex! + 1} de esta lista.',
            style: AppTypography.labelSmall(color: AppColors.goldDark),
          ),
          Wrap(
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton(
                onPressed: _running ? null : () => setState(() => row.expanded = true),
                child: const Text('Ver ficha'),
              ),
              if (row.include) ...[
                Text('Se creará igualmente',
                    style: AppTypography.labelSmall(color: AppColors.liveGreen)),
                TextButton(
                  onPressed: _running ? null : () => setState(() => row.include = false),
                  child: const Text('No crear'),
                ),
              ] else
                TextButton(
                  onPressed: _running ? null : () => setState(() => row.include = true),
                  child: const Text('Crear igualmente'),
                ),
              TextButton(
                onPressed: _running
                    ? null
                    : () => setState(() {
                          _rows.remove(row);
                          row.dispose();
                        }),
                child: const Text('Quitar'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReview() {
    final isAdmin = ref.watch(isAdminProvider);
    final counts = _counts();
    final visible = [
      for (final r in _rows)
        if (_view == _ImportView.all || _category(r) == _view) r,
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        _optionsCard(isAdmin),
        if (_dupCheckFailed) ...[
          const SizedBox(height: 10),
          Text(
            'No he podido comprobar si los eventos ya existen. Revisa el calendario antes de crear.',
            style: AppTypography.bodyMedium(color: AppColors.burgundy),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, style: AppTypography.bodyMedium(color: AppColors.burgundy)),
        ],
        const SizedBox(height: 12),
        _summary(counts),
        if ((counts[_ImportView.repetidos] ?? 0) > 0)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _running ? null : _removeDuplicates,
              icon: const Icon(Icons.playlist_remove, size: 18),
              label: Text('Quitar los ${counts[_ImportView.repetidos]} repetidos'),
            ),
          ),
        const SizedBox(height: 8),
        if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'No hay fichas en este grupo.',
              textAlign: TextAlign.center,
              style: AppTypography.bodyMedium(color: AppColors.textMuted),
            ),
          ),
        for (final row in visible) ...[
          if (row.state != _RowState.done && !row.expanded && _duplicateOf(row) != null)
            _compactRow(row)
          else
            _rowCard(row, _rows.indexOf(row)),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _optionsCard(bool isAdmin) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: AppColors.backgroundElevated,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Hora si está «por confirmar»',
                    style: AppTypography.bodyMedium()),
              ),
              TextButton(
                onPressed: _running
                    ? null
                    : () async {
                        final picked = await showTimePicker(
                          context: context,
                          initialTime: _fallbackTime,
                        );
                        if (picked != null) setState(() => _fallbackTime = picked);
                      },
                child: Text(_clock(_fallbackTime)),
              ),
            ],
          ),
          _switch('Añadir «Hora por confirmar.» a la descripción', _noteTbd,
              (v) => setState(() => _noteTbd = v)),
          _switch('Añadir el titular a la descripción si no aparece', _appendTitular,
              (v) => setState(() => _appendTitular = v)),
          _switch('Enviar aviso push a los usuarios por cada evento', _notifyPush,
              (v) => setState(() => _notifyPush = v)),
          if (isAdmin)
            _switch('Publicar directamente (si no, quedan en Solicitudes)', _publishNow,
                (v) => setState(() => _publishNow = v))
          else
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 8, bottom: 4),
              child: Text(
                'Se enviarán a la Junta para revisión antes de publicarse.',
                style: AppTypography.labelSmall(color: AppColors.textSecondary),
              ),
            ),
        ],
      ),
    );
  }

  Widget _switch(String label, bool value, ValueChanged<bool> onChanged) {
    return SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      dense: true,
      activeTrackColor: AppColors.burgundy,
      title: Text(label, style: AppTypography.bodyMedium()),
      value: value,
      onChanged: _running ? null : onChanged,
    );
  }

  Widget _rowCard(_ImportRow row, int index) {
    final problems = _problems(row);
    final invalid = row.include && problems.isNotEmpty;
    final done = row.state == _RowState.done;
    final dup = _duplicateOf(row);
    final borderColor = done
        ? AppColors.liveGreen
        : row.state == _RowState.error || invalid
            ? AppColors.burgundy
            : dup != null
                ? AppColors.gold
                : AppColors.border;
    final enabled = !_running && !row.locked;
    final described = _buildDescription(row);

    return Opacity(
      opacity: !row.include && !done ? 0.55 : 1,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        decoration: BoxDecoration(
          color: done ? AppColors.liveGreen.withValues(alpha: 0.05) : AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border(
            left: BorderSide(color: borderColor, width: 4),
            top: const BorderSide(color: AppColors.border),
            right: const BorderSide(color: AppColors.border),
            bottom: const BorderSide(color: AppColors.border),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Checkbox(
                  value: row.include,
                  activeColor: AppColors.burgundy,
                  onChanged: enabled ? (v) => setState(() => row.include = v ?? false) : null,
                ),
                Text('#${index + 1}', style: AppTypography.bodyMedium()),
                const SizedBox(width: 8),
                if (row.state == _RowState.saving)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                if (done)
                  Text('Creado', style: AppTypography.labelSmall(color: AppColors.liveGreen)),
                if (row.state == _RowState.error)
                  Text('Error', style: AppTypography.labelSmall(color: AppColors.burgundy)),
                if (dup != null && row.expanded)
                  IconButton(
                    tooltip: 'Plegar',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.unfold_less, size: 18),
                    onPressed: () => setState(() => row.expanded = false),
                  ),
                if (dup != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.gold.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      dup.existing != null ? 'Ya existe' : 'Repetido',
                      style: AppTypography.labelSmall(color: AppColors.goldDark),
                    ),
                  ),
                const Spacer(),
                if (!done)
                  IconButton(
                    tooltip: 'Quitar',
                    icon: const Icon(Icons.delete_outline, color: AppColors.textMuted),
                    onPressed: enabled
                        ? () => setState(() {
                              _rows.remove(row);
                              row.dispose();
                            })
                        : null,
                  ),
              ],
            ),
            if (dup != null)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.gold.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${dup.existing != null ? _existingLabel(dup.existing!) : 'Es igual que la ficha #${dup.draftIndex! + 1} de esta lista.'}'
                  ' Está desmarcada para no crearla dos veces; márcala si es otro acto distinto.',
                  style: AppTypography.labelSmall(color: AppColors.goldDark),
                ),
              ),
            AbsorbPointer(
              absorbing: !enabled,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: row.title,
                    maxLength: 120,
                    decoration: _input('Título').copyWith(counterText: ''),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<EventType>(
                    initialValue: row.type,
                    isExpanded: true,
                    decoration: _input('Tipo'),
                    items: [
                      for (final t in EventType.values)
                        DropdownMenuItem(value: t, child: Text(t.cellLabel)),
                    ],
                    onChanged: (t) => setState(() => row.type = t ?? row.type),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _pickerField(
                          label: 'Fecha',
                          value: row.date == null ? null : _shortDate(row.date!),
                          onTap: () => _pickDate(row, end: false),
                        ),
                      ),
                      if (_supportsSpan(row)) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: _pickerField(
                            label: 'Hasta el',
                            value: row.endDate == null ? null : _shortDate(row.endDate!),
                            onTap: () => _pickDate(row, end: true),
                            onClear: row.endDate == null
                                ? null
                                : () => setState(() => row.endDate = null),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _pickerField(
                          label: 'Hora',
                          value: row.time == null ? null : _clock(row.time!),
                          placeholder: 'Por confirmar',
                          onTap: () => _pickTime(row, end: false),
                          onClear: row.time == null
                              ? null
                              : () => setState(() {
                                    row.time = null;
                                    row.endTime = null;
                                  }),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _pickerField(
                          label: 'Fin',
                          value: row.endTime == null ? null : _clock(row.endTime!),
                          placeholder: '—',
                          onTap: row.time == null ? null : () => _pickTime(row, end: true),
                          onClear: row.endTime == null
                              ? null
                              : () => setState(() => row.endTime = null),
                        ),
                      ),
                    ],
                  ),
                  if (row.time == null)
                    _note('Hora por confirmar: se guardará a las ${_clock(_fallbackTime)}. Edítala cuando se sepa.'),
                  if (row.date == null && row.rawDate.isNotEmpty)
                    _note('No entendí la fecha «${row.rawDate}».', bad: true),
                  if (!_supportsSpan(row) && _rangeNote(row).isNotEmpty)
                    _note('Dura varios días: este tipo solo guarda el día de inicio, así que el rango se añade a la descripción.'),
                  const SizedBox(height: 10),
                  TextField(
                    controller: row.organizer,
                    decoration: _input('Hermandad / organizador'),
                    onChanged: (_) => setState(() => _matchRow(row)),
                  ),
                  const SizedBox(height: 6),
                  _boardLine(row),
                  const SizedBox(height: 10),
                  TextField(
                    controller: row.location,
                    maxLength: 160,
                    decoration: _input('Lugar').copyWith(counterText: ''),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: row.titular,
                    decoration: _input('Titular'),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: row.description,
                    minLines: 2,
                    maxLines: 6,
                    decoration: _input('Descripción'),
                    onChanged: (_) => setState(() {}),
                  ),
                  if (described != row.description.text.trim())
                    _note('Se guardará como: «$described»'),
                ],
              ),
            ),
            if (invalid)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  problems.map((p) => '• $p').join('\n'),
                  style: AppTypography.labelSmall(color: AppColors.burgundy),
                ),
              ),
            if (row.state == _RowState.error)
              _note(row.error, bad: true),
          ],
        ),
      ),
    );
  }

  Widget _boardLine(_ImportRow row) {
    final logo = row.logoUrl;
    return Row(
      children: [
        if (logo != null && logo.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: CircleAvatar(
              radius: 13,
              backgroundColor: AppColors.surfaceAlt,
              backgroundImage: NetworkImage(logo),
            ),
          ),
        Expanded(
          child: InkWell(
            onTap: _boards.isEmpty ? null : () => _pickBoard(row),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                row.board != null
                    ? 'Tablón: ${row.board!.displayLabel}  ·  cambiar'
                    : row.organizer.text.trim().isEmpty
                        ? 'Sin tablón de hermandad  ·  elegir'
                        : 'Sin tablón detectado  ·  elegir uno si existe',
                style: AppTypography.labelSmall(
                  color: row.board != null ? AppColors.liveGreen : AppColors.textMuted,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _pickBoard(_ImportRow row) async {
    final picked = await showModalBottomSheet<OrganizerLogo?>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.background,
      builder: (ctx) => _BoardPickerSheet(boards: _boards),
    );
    if (picked == null || !mounted) return;
    setState(() {
      // Entrada vacía = «sin tablón».
      if (picked.organizerKey.isEmpty) {
        row.board = null;
      } else {
        row.board = picked;
        if (row.organizer.text.trim().isEmpty) row.organizer.text = picked.displayLabel;
      }
      _refreshLogo(row);
    });
  }

  Widget _note(String text, {bool bad = false}) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        text,
        style: AppTypography.labelSmall(color: bad ? AppColors.burgundy : AppColors.goldDark),
      ),
    );
  }

  Widget _pickerField({
    required String label,
    required String? value,
    required VoidCallback? onTap,
    String placeholder = 'Elegir',
    VoidCallback? onClear,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: InputDecorator(
        decoration: _input(label).copyWith(
          suffixIcon: onClear == null
              ? null
              : IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: onClear,
                ),
        ),
        child: Text(
          value ?? placeholder,
          style: AppTypography.bodyMedium(
            color: value == null ? AppColors.textMuted : AppColors.textPrimary,
          ),
        ),
      ),
    );
  }

  Future<void> _pickDate(_ImportRow row, {required bool end}) async {
    final now = DateTime.now();
    final initial = (end ? row.endDate ?? row.date : row.date) ?? now;
    final first = end && row.date != null ? row.date! : DateTime(now.year - 1);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(first) ? first : initial,
      firstDate: first,
      lastDate: DateTime(now.year + 3, 12, 31),
    );
    if (picked == null) return;
    setState(() {
      if (end) {
        row.endDate = picked;
      } else {
        row.date = picked;
        if (row.endDate != null && !row.endDate!.isAfter(picked)) row.endDate = null;
      }
    });
  }

  Future<void> _pickTime(_ImportRow row, {required bool end}) async {
    final initial = (end ? row.endTime ?? row.time : row.time) ??
        const TimeOfDay(hour: 20, minute: 0);
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked == null) return;
    setState(() {
      if (end) {
        row.endTime = picked;
      } else {
        row.time = picked;
      }
    });
  }

  Widget _buildBottomBar() {
    final pending = _pendingCount;
    final finished = _rows.isNotEmpty && pending == 0 && _doneCount > 0;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '${_rows.length} evento${_rows.length == 1 ? '' : 's'} · $pending por crear'
                '${_doneCount > 0 ? ' · $_doneCount creados' : ''}',
                style: AppTypography.labelSmall(color: AppColors.textSecondary),
              ),
            ),
            FilledButton(
              onPressed: _running
                  ? null
                  : finished
                      ? () => Navigator.of(context).maybePop()
                      : pending == 0
                          ? null
                          : _createAll,
              style: FilledButton.styleFrom(backgroundColor: AppColors.burgundy),
              child: Text(
                _running
                    ? 'Creando…'
                    : finished
                        ? 'Hecho'
                        : 'Crear $pending evento${pending == 1 ? '' : 's'}',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lista de tablones con buscador, para enlazar a mano.
class _BoardPickerSheet extends StatefulWidget {
  const _BoardPickerSheet({required this.boards});

  final List<OrganizerLogo> boards;

  @override
  State<_BoardPickerSheet> createState() => _BoardPickerSheetState();
}

class _BoardPickerSheetState extends State<_BoardPickerSheet> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = normalizeImportText(_query.text);
    final items = widget.boards
        .where((b) => q.isEmpty || normalizeImportText(b.displayLabel).contains(q))
        .toList();
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      maxChildSize: 0.92,
      builder: (context, controller) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: TextField(
              controller: _query,
              autofocus: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Buscar hermandad',
                isDense: true,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.link_off, color: AppColors.textMuted),
            title: const Text('Sin tablón'),
            onTap: () => Navigator.pop(
              context,
              const OrganizerLogo(organizerKey: '', displayLabel: '', logoUrl: ''),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              controller: controller,
              itemCount: items.length,
              itemBuilder: (context, i) {
                final b = items[i];
                return ListTile(
                  leading: CircleAvatar(
                    radius: 16,
                    backgroundColor: AppColors.surfaceAlt,
                    backgroundImage: b.logoUrl.isEmpty ? null : NetworkImage(b.logoUrl),
                  ),
                  title: Text(b.displayLabel),
                  onTap: () => Navigator.pop(context, b),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
