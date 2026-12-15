import 'package:supabase_flutter/supabase_flutter.dart';

class PlatformUsageBucket {
  const PlatformUsageBucket({
    required this.name,
    required this.bytes,
    required this.files,
  });
  final String name;
  final int bytes;
  final int files;
}

class PlatformUsage {
  const PlatformUsage({
    required this.configured,
    required this.databaseBytes,
    required this.storageBytes,
    required this.fileCount,
    required this.databaseLimitBytes,
    required this.storageLimitBytes,
    required this.buckets,
    this.refreshedAt,
    this.message,
  });
  final bool configured;
  final int databaseBytes;
  final int storageBytes;
  final int fileCount;
  final int databaseLimitBytes;
  final int storageLimitBytes;
  final List<PlatformUsageBucket> buckets;
  final DateTime? refreshedAt;
  final String? message;

  factory PlatformUsage.fromJson(Map<String, dynamic> json) {
    int number(dynamic value) =>
        value is num ? value.toInt() : int.tryParse('$value') ?? 0;
    final limits = json['limits'] is Map
        ? Map<String, dynamic>.from(json['limits'] as Map)
        : const <String, dynamic>{};
    final rawBuckets = json['buckets'] is List
        ? json['buckets'] as List
        : const [];
    return PlatformUsage(
      configured: json['configured'] == true,
      databaseBytes: number(json['databaseBytes']),
      storageBytes: number(json['storageBytes']),
      fileCount: number(json['fileCount']),
      databaseLimitBytes: number(limits['databaseBytes']),
      storageLimitBytes: number(limits['storageBytes']),
      buckets: rawBuckets.whereType<Map>().map((row) {
        final map = Map<String, dynamic>.from(row);
        return PlatformUsageBucket(
          name: '${map['bucket'] ?? 'Sin bucket'}',
          bytes: number(map['bytes']),
          files: number(map['files']),
        );
      }).toList(),
      refreshedAt: DateTime.tryParse('${json['refreshedAt'] ?? ''}')?.toLocal(),
      message: json['message']?.toString(),
    );
  }
}

Future<PlatformUsage> fetchPlatformUsage(SupabaseClient client) async {
  final response = await client.functions.invoke('platform-usage');
  if (response.data is! Map) {
    throw const FormatException('Respuesta de consumo no válida');
  }
  final data = Map<String, dynamic>.from(response.data as Map);
  if (response.status >= 400) {
    throw Exception(data['error'] ?? 'No se pudo consultar el consumo');
  }
  return PlatformUsage.fromJson(data);
}
