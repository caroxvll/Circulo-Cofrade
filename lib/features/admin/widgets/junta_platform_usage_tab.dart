import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../admin_provider.dart';
import '../data/platform_usage.dart';

class JuntaPlatformUsageTab extends ConsumerWidget {
  const JuntaPlatformUsageTab({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usage = ref.watch(platformUsageProvider);
    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(platformUsageProvider),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 36),
        children: [
          const Text(
            'Consumo de plataforma',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          const Text(
            'Base de datos y archivos de Cofradeo. Solo administradores.',
          ),
          const SizedBox(height: 18),
          usage.when(
            loading: () => const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: CircularProgressIndicator(),
              ),
            ),
            error: (error, _) =>
                _Notice(message: 'No se pudo leer el consumo: $error'),
            data: (data) {
              if (data == null) {
                return const _Notice(
                  message: 'No disponible para este perfil.',
                );
              }
              if (!data.configured) {
                return _Notice(
                  message: data.message ?? 'Falta configurar las métricas.',
                );
              }
              return _UsageBody(usage: data);
            },
          ),
        ],
      ),
    );
  }
}

class _UsageBody extends StatelessWidget {
  const _UsageBody({required this.usage});
  final PlatformUsage usage;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final cardWidth = constraints.maxWidth >= 560
          ? (constraints.maxWidth - 12) / 2
          : constraints.maxWidth;
      return Column(
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              SizedBox(
                width: cardWidth,
                child: _UsageCard(
                  label: 'Base de datos',
                  used: usage.databaseBytes,
                  limit: usage.databaseLimitBytes,
                ),
              ),
              SizedBox(
                width: cardWidth,
                child: _UsageCard(
                  label: 'Archivos',
                  used: usage.storageBytes,
                  limit: usage.storageLimitBytes,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '${usage.fileCount} archivos · actualizado ${_date(usage.refreshedAt)}',
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          ),
          const SizedBox(height: 14),
          for (final bucket in usage.buckets)
            Card(
              child: ListTile(
                title: Text(bucket.name),
                subtitle: Text('${bucket.files} archivos'),
                trailing: Text(
                  _bytes(bucket.bytes),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _UsageCard extends StatelessWidget {
  const _UsageCard({
    required this.label,
    required this.used,
    required this.limit,
  });
  final String label;
  final int used;
  final int limit;
  @override
  Widget build(BuildContext context) {
    final ratio = limit == 0 ? 0.0 : used / limit;
    final progress = ratio.clamp(0.0, 1.0);
    final color = ratio >= .95
        ? Colors.red.shade900
        : ratio >= .85
        ? Colors.red.shade700
        : ratio >= .7
        ? Colors.orange.shade800
        : AppColors.burgundy;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              '${_bytes(used)} / ${_bytes(limit)}',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: progress,
              color: color,
              backgroundColor: color.withValues(alpha: .16),
            ),
            const SizedBox(height: 6),
            Text(
              '${(ratio * 100).round()} % usado',
              style: TextStyle(fontSize: 12, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.message});
  final String message;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(padding: const EdgeInsets.all(16), child: Text(message)),
  );
}

String _bytes(int value) => value >= 1024 * 1024 * 1024
    ? '${(value / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB'
    : '${(value / (1024 * 1024)).toStringAsFixed(1)} MB';
String _date(DateTime? value) => value == null
    ? 'ahora'
    : '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')} ${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
