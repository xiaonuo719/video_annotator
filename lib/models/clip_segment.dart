/// Represents a single annotated video clip segment.
class ClipSegment {
  final String id;
  final int startMs;
  final int endMs;
  final int? markMs; // Exact timestamp when user pressed mark button
  final String type; // "接管" | "亮点" | "不足"
  final int index;
  final String? remark;
  final String? rawRemark; // Original ASR output before manual/LLM edits
  final DateTime wallClockTime;
  final String? audioPath;
  final bool needsTranscribe;

  ClipSegment({
    required this.id,
    required this.startMs,
    required this.endMs,
    this.markMs,
    required this.type,
    required this.index,
    this.remark,
    this.rawRemark,
    required this.wallClockTime,
    this.audioPath,
    this.needsTranscribe = false,
  });

  /// Exact mark moment in ms (falls back to midpoint for legacy v1 clips).
  int get effectiveMarkMs => markMs ?? ((startMs + endMs) ~/ 2);

  ClipSegment copyWith({
    String? id,
    int? startMs,
    int? endMs,
    int? markMs,
    String? type,
    int? index,
    String? remark,
    bool clearRemark = false,
    String? rawRemark,
    DateTime? wallClockTime,
    String? audioPath,
    bool? needsTranscribe,
  }) {
    return ClipSegment(
      id: id ?? this.id,
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      markMs: markMs ?? this.markMs,
      type: type ?? this.type,
      index: index ?? this.index,
      remark: clearRemark ? null : (remark ?? this.remark),
      rawRemark: rawRemark ?? this.rawRemark,
      wallClockTime: wallClockTime ?? this.wallClockTime,
      audioPath: audioPath ?? this.audioPath,
      needsTranscribe: needsTranscribe ?? this.needsTranscribe,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'startMs': startMs,
      'endMs': endMs,
      if (markMs != null) 'markMs': markMs,
      'type': type,
      'index': index,
      'remark': remark,
      if (rawRemark != null) 'rawRemark': rawRemark,
      'wallClockTime': wallClockTime.toIso8601String(),
      'audioPath': audioPath,
      if (needsTranscribe) 'needsTranscribe': needsTranscribe,
    };
  }

  factory ClipSegment.fromJson(Map<String, dynamic> json) {
    return ClipSegment(
      id: json['id'] as String,
      startMs: json['startMs'] as int,
      endMs: json['endMs'] as int,
      markMs: json['markMs'] as int?,
      type: json['type'] as String,
      index: json['index'] as int,
      remark: json['remark'] as String?,
      rawRemark: json['rawRemark'] as String?,
      wallClockTime: DateTime.parse(json['wallClockTime'] as String),
      audioPath: json['audioPath'] as String?,
      needsTranscribe: json['needsTranscribe'] as bool? ?? false,
    );
  }

  String toTxtLine({int offsetMs = 0}) {
    final s = (startMs + offsetMs).clamp(0, 1 << 31);
    final e = (endMs + offsetMs).clamp(0, 1 << 31);
    final remarkPart =
        remark != null && remark!.isNotEmpty ? ' — $remark' : '';
    return '${msToTime(s)},${msToTime(e)},$type #$index$remarkPart';
  }

  String get timeRange => '${msToTime(startMs)} → ${msToTime(endMs)}';

  String get startTimeStr => msToTime(startMs);

  String get markTimeStr => msToTime(effectiveMarkMs);

  String get durationStr {
    final sec = (endMs - startMs) ~/ 1000;
    return '${sec}s';
  }

  static String msToTime(int ms) {
    final safeMs = ms < 0 ? 0 : ms;
    final totalSeconds = safeMs ~/ 1000;
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final s = totalSeconds % 60;
    return '${h.toString().padLeft(2, '0')}:'
        '${m.toString().padLeft(2, '0')}:'
        '${s.toString().padLeft(2, '0')}';
  }

  static String msToShortTime(int ms) {
    final safeMs = ms < 0 ? 0 : ms;
    final totalSeconds = safeMs ~/ 1000;
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final s = totalSeconds % 60;
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:'
          '${m.toString().padLeft(2, '0')}:'
          '${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:'
        '${s.toString().padLeft(2, '0')}';
  }
}
