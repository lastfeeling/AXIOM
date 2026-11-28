import 'dart:math';

final _rng = Random.secure();

String generateId([String prefix = '']) {
  final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final rand = _rng.nextInt(1 << 30).toRadixString(36).padLeft(6, '0');
  return prefix.isEmpty ? '${ts}_$rand' : '${prefix}_${ts}_$rand';
}

String formatBytes(int bytes) {
  if (bytes < 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  double value = bytes.toDouble();
  int unitIndex = 0;
  while (value >= 1024 && unitIndex < units.length - 1) {
    value /= 1024;
    unitIndex++;
  }
  if (unitIndex == 0) return '${value.toInt()} B';
  return '${value.toStringAsFixed(value >= 100 ? 0 : (value >= 10 ? 1 : 2))} ${units[unitIndex]}';
}

String formatSpeed(int bytesPerSec) => '${formatBytes(bytesPerSec)}/s';

String formatLatency(int? ms) {
  if (ms == null) return '--';
  if (ms < 0) return '超时';
  return '${ms}ms';
}

String decodeBase64Flexible(String input) {
  var normalized = input.trim().replaceAll(RegExp(r'\s+'), '');
  normalized = normalized.replaceAll('-', '+').replaceAll('_', '/');
  final mod = normalized.length % 4;
  if (mod > 0) {
    normalized += '=' * (4 - mod);
  }
  return normalized;
}
