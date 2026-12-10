import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';
import '../models/clip_segment.dart';
import '../models/project.dart';
import 'project_service.dart';

/// Multi-format exporter bridging video_annotator to:
/// 1. auto-driving-copywriter (Markdown / Feishu / data.md)
/// 2. adas-review-editing (DaVinci Resolve Marker CSV & timeline index)
/// 3. PC companion re-transcription script (Full Zip bundle with WAVs)
/// 4. Legacy video-cutter TXT format
class ExportService {
  static List<ClipSegment> _sortedClips(Project project) {
    return List<ClipSegment>.from(project.clips)
      ..sort((a, b) => a.effectiveMarkMs.compareTo(b.effectiveMarkMs));
  }

  /// Generates a structured ADAS review Markdown compatible with both
  /// `auto-driving-copywriter` and `adas-review-editing/scripts/extract_script_subclips.py`.
  static String generateMarkdown(Project project) {
    final sorted = _sortedClips(project);
    final offset = project.timeOffsetMs;
    final takeovers = sorted.where((c) => c.type == '接管').toList();
    final highlights = sorted.where((c) => c.type == '亮点').toList();
    final issues = sorted.where((c) => c.type == '不足').toList();

    final buf = StringBuffer();
    final vehicle =
        project.vehicleName.trim().isNotEmpty ? project.vehicleName.trim() : '未填写车型';
    final dateStr =
        '${project.createdAt.year}-${project.createdAt.month.toString().padLeft(2, '0')}-${project.createdAt.day.toString().padLeft(2, '0')}';

    buf.writeln('# 智驾实测记录：$vehicle（${project.routeType}）');
    buf.writeln();
    buf.writeln('- **车型**：$vehicle');
    buf.writeln('- **测试日期**：$dateStr');
    buf.writeln('- **路线类型**：${project.routeType}');
    buf.writeln('- **对应视频**：视频 ${project.videoTag}');
    if (offset != 0) {
      buf.writeln('- **时间轴偏移校准**：${offset > 0 ? '+' : ''}${offset / 1000}s');
    }
    buf.writeln(
      '- **统计汇总**：共 ${sorted.length} 条（接管 ${takeovers.length} 次 / 亮点 ${highlights.length} 次 / 不足 ${issues.length} 次）',
    );
    buf.writeln();

    // Section compatible with extract_script_subclips.py index parser:
    //   视频 A
    //   MM:SS, [类型 #N] 备注
    buf.writeln('## 时间码索引（兼容达芬奇自动打标）');
    buf.writeln();
    buf.writeln('视频 ${project.videoTag}');
    for (final c in sorted) {
      final tc = ClipSegment.msToShortTime(c.effectiveMarkMs + offset);
      final remark =
          (c.remark != null && c.remark!.isNotEmpty) ? c.remark! : '（无语音备注）';
      buf.writeln('$tc, [${c.type} #${c.index}] $remark');
    }
    buf.writeln();

    void writeGroup(String title, List<ClipSegment> items) {
      buf.writeln('## $title（共 ${items.length} 次）');
      buf.writeln();
      if (items.isEmpty) {
        buf.writeln('（无）');
      } else {
        for (final c in items) {
          final tc = ClipSegment.msToTime(c.effectiveMarkMs + offset);
          final remark = (c.remark != null && c.remark!.isNotEmpty)
              ? c.remark!
              : '（无备注）';
          buf.writeln('- **#${c.index}** (`$tc`)：$remark');
        }
      }
      buf.writeln();
    }

    writeGroup('${project.routeType}路线接管情况', takeovers);
    writeGroup('亮点情况', highlights);
    writeGroup('其他和不足', issues);

    return buf.toString().trimRight();
  }

  /// Generates a DaVinci Resolve Edit Index / Marker CSV (60fps default).
  static String generateResolveCsv(Project project, {double fps = 60.0}) {
    final sorted = _sortedClips(project);
    final offset = project.timeOffsetMs;
    final buf = StringBuffer();
    buf.writeln('Record In,Record Out,Color,Name,Notes,Video');

    for (final c in sorted) {
      final markSec = ((c.effectiveMarkMs + offset).clamp(0, 1 << 31)) / 1000.0;
      final tcIn = _secToSmpte(markSec, fps);
      final tcOut = _secToSmpte(markSec + 1.0 / fps, fps);
      final color = c.type == '接管'
          ? 'Red'
          : c.type == '亮点'
          ? 'Green'
          : 'Blue';
      final name = '${c.type} #${c.index}';
      final note = (c.remark ?? '')
          .replaceAll('"', '""')
          .replaceAll('\r', '')
          .replaceAll('\n', ' ');
      buf.writeln(
        '$tcIn,$tcOut,$color,"$name","$note","视频 ${project.videoTag}"',
      );
    }
    return buf.toString();
  }

  /// Generates pretty-printed structured JSON.
  static String generateJson(Project project) {
    return const JsonEncoder.withIndent('  ').convert(project.toJson());
  }

  /// Generates legacy TXT format compatible with video-cutter.
  static String generateLegacyTxt(Project project) {
    final sorted = _sortedClips(project);
    return sorted
        .map((c) => c.toTxtLine(offsetMs: project.timeOffsetMs))
        .join('\n');
  }

  /// Writes a text export to a temporary file for sharing.
  static Future<File> writeTempExportFile({
    required String baseName,
    required String extension,
    required String content,
  }) async {
    final dir = await getTemporaryDirectory();
    final safeName = _sanitizeFileName(baseName);
    final file = File('${dir.path}/$safeName.$extension');
    await file.writeAsString(content, flush: true);
    return file;
  }

  /// Bundles `project.json`, `summary.md`, `resolve_markers.csv`, `legacy.txt`,
  /// and all associated `recordings/*.wav` into a single `.zip` archive for
  /// transfer to the PC workflow script (`tools/process_va_export.py`).
  static Future<File> createProjectZip(
    Project project,
    String projectPath,
  ) async {
    final archive = Archive();

    void addText(String name, String text) {
      final bytes = utf8.encode(text);
      archive.addFile(ArchiveFile.bytes(name, bytes));
    }

    addText('project.json', generateJson(project));
    addText('summary.md', generateMarkdown(project));
    addText('resolve_markers.csv', generateResolveCsv(project));
    addText('legacy.txt', generateLegacyTxt(project));

    for (final clip in project.clips) {
      final audioPath = clip.audioPath;
      if (audioPath == null || audioPath.isEmpty) continue;
      final audioFile = File(audioPath);
      if (await audioFile.exists()) {
        final bytes = await audioFile.readAsBytes();
        final fileName = audioPath.replaceAll('\\', '/').split('/').last;
        archive.addFile(
          ArchiveFile.bytes('recordings/$fileName', bytes),
        );
      }
    }

    final zipBytes = ZipEncoder().encodeBytes(archive);
    final tempDir = await getTemporaryDirectory();
    final stem = _sanitizeFileName(
      ProjectService.projectIdFromPath(projectPath),
    );
    final outFile = File('${tempDir.path}/${stem}_bundle.zip');
    await outFile.writeAsBytes(zipBytes, flush: true);
    return outFile;
  }

  static String _secToSmpte(double seconds, double fps) {
    final safeSec = seconds < 0 ? 0.0 : seconds;
    final totalFrames = (safeSec * fps).round();
    final fpsInt = fps.round();
    final frames = totalFrames % fpsInt;
    final totalSecs = totalFrames ~/ fpsInt;
    final s = totalSecs % 60;
    final m = (totalSecs % 3600) ~/ 60;
    final h = totalSecs ~/ 3600;
    return '${h.toString().padLeft(2, '0')}:'
        '${m.toString().padLeft(2, '0')}:'
        '${s.toString().padLeft(2, '0')}:'
        '${frames.toString().padLeft(2, '0')}';
  }

  static String _sanitizeFileName(String name) {
    return name.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');
  }
}
