import 'dart:convert';

import 'package:xml/xml.dart';

import 'danmaku_comment.dart';

/// Normalises Bilibili XML and dandanplay-compatible JSON into [DanmakuComment].
class DanmakuParser {
  static List<DanmakuComment> parse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    if (trimmed.startsWith('<')) return _parseXml(trimmed);
    return _parseJson(trimmed);
  }

  static List<DanmakuComment> _parseXml(String raw) {
    final document = XmlDocument.parse(raw);
    final comments = <DanmakuComment>[];
    for (final node in document.findAllElements('d')) {
      final text = node.innerText.trim();
      final parts = node.getAttribute('p')?.split(',') ?? const [];
      if (text.isEmpty || parts.isEmpty) continue;
      final timeMs = _milliseconds(_number(parts.first), seconds: true);
      if (timeMs == null) continue;
      comments.add(
        DanmakuComment(timeMs: timeMs, mode: _int(parts, 1, fallback: 1), color: _int(parts, 3), text: text),
      );
    }
    comments.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    return comments;
  }

  static List<DanmakuComment> _parseJson(String raw) {
    final decoded = jsonDecode(raw);
    final rows = _rows(decoded);
    final comments = <DanmakuComment>[];
    for (final row in rows) {
      if (row is! Map) continue;
      final text = (row['m'] ?? row['text'] ?? '').toString().trim();
      if (text.isEmpty) continue;
      final p = row['p']?.toString();
      if (p != null && p.isNotEmpty) {
        final parts = p.split(',');
        final timeMs = _milliseconds(_number(parts.first), seconds: true);
        if (timeMs != null) {
          comments.add(
            DanmakuComment(
              timeMs: timeMs,
              mode: _int(parts, 1, fallback: 1),
              color: _int(parts, 2, fallback: 0xFFFFFF),
              text: text,
            ),
          );
          continue;
        }
      }
      final milliseconds = _number(row['timeMs']) ?? _number(row['progress']);
      final time = _number(row['time']);
      final timeMs = milliseconds != null
          ? _milliseconds(milliseconds)
          : _milliseconds(time, seconds: time != null && time <= 100000);
      if (timeMs == null) continue;
      comments.add(
        DanmakuComment(
          timeMs: timeMs,
          mode: row['mode'] is num ? (row['mode'] as num).toInt() : 1,
          color: row['color'] is num ? (row['color'] as num).toInt() : 0xFFFFFF,
          text: text,
        ),
      );
    }
    comments.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    return comments;
  }

  static List<dynamic> _rows(Object? decoded) {
    if (decoded is List) return decoded;
    if (decoded is Map) {
      for (final key in ['comments', 'data', 'danmaku']) {
        final value = decoded[key];
        if (value is List) return value;
      }
    }
    return const [];
  }

  static int? _milliseconds(double? value, {bool seconds = false}) {
    if (value == null) return null;
    final ms = seconds ? value * Duration.millisecondsPerSecond : value;
    // Playback positions must fit a Duration, whose native unit is microseconds.
    const maxDurationMs = 0x7FFFFFFFFFFFFFFF ~/ Duration.microsecondsPerMillisecond;
    if (!ms.isFinite || ms < 0 || ms > maxDurationMs) return null;
    return ms.round();
  }

  static double? _number(Object? raw) {
    final number = raw is num ? raw.toDouble() : double.tryParse('$raw');
    return number != null && number.isFinite ? number : null;
  }

  static int _int(List<String> parts, int index, {int fallback = 0}) {
    if (index >= parts.length) return fallback;
    return int.tryParse(parts[index]) ?? fallback;
  }
}
