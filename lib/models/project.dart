import 'clip_segment.dart';

/// Represents an annotation project (.va file), schema v2 (backward compatible with v1).
class Project {
  final int version;
  final String name;
  final String vehicleName; // e.g. "东风日产 NX7"
  final String routeType; // e.g. "跨城" | "城区" | "高速"
  final String videoTag; // e.g. "A" | "B" (maps to "视频 A")
  final int timeOffsetMs; // Optional calibration offset between timer & camera
  final DateTime createdAt;
  DateTime updatedAt;
  final List<ClipSegment> clips;

  Project({
    this.version = 2,
    required this.name,
    this.vehicleName = '',
    this.routeType = '城区',
    this.videoTag = 'A',
    this.timeOffsetMs = 0,
    required this.createdAt,
    required this.updatedAt,
    List<ClipSegment>? clips,
  }) : clips = clips ?? [];

  String get displayTitle {
    final parts = <String>[];
    if (vehicleName.trim().isNotEmpty) parts.add(vehicleName.trim());
    if (routeType.trim().isNotEmpty) parts.add(routeType.trim());
    if (parts.isEmpty) return name;
    return '${parts.join(' · ')} (视频 $videoTag)';
  }

  Map<String, dynamic> toJson() {
    return {
      'version': version,
      'name': name,
      'vehicleName': vehicleName,
      'routeType': routeType,
      'videoTag': videoTag,
      'timeOffsetMs': timeOffsetMs,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'clips': clips.map((c) => c.toJson()).toList(),
    };
  }

  factory Project.fromJson(Map<String, dynamic> json) {
    return Project(
      version: (json['version'] as int?) ?? 1,
      name: json['name'] as String? ?? '未命名项目',
      vehicleName: json['vehicleName'] as String? ?? '',
      routeType: json['routeType'] as String? ?? '城区',
      videoTag: json['videoTag'] as String? ?? 'A',
      timeOffsetMs: json['timeOffsetMs'] as int? ?? 0,
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      clips: (json['clips'] as List<dynamic>? ?? [])
          .map((c) => ClipSegment.fromJson(c as Map<String, dynamic>))
          .toList(),
    );
  }
}
