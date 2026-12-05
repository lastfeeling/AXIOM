import 'dart:math';

import '../l10n/app_i18n.dart';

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
  if (ms < 0) return tr('Timeout');
  return '${ms}ms';
}

String formatTimestamp(DateTime? dt) {
  if (dt == null) return '';
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  final h = dt.hour.toString().padLeft(2, '0');
  final min = dt.minute.toString().padLeft(2, '0');
  return '$m-$d $h:$min';
}

String formatDateOnly(DateTime? dt) {
  if (dt == null) return '';
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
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
