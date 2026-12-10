import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import '../models/project.dart';

class ProjectService {
  static const _uuid = Uuid();

  static Future<String> get projectDir async {
    Directory? baseDir;

    if (Platform.isAndroid) {
      // Prefer external app-specific storage so data is visible in file
      // managers (e.g. Android/data/.../files/video_annotator_projects) and
      // survives app updates. No runtime permission required on Android 4.4+.
      try {
        final extDir = await getExternalStorageDirectory();
        if (extDir != null) {
          baseDir = extDir;
        }
      } catch (e) {
        debugPrint('Failed to get external storage directory: $e');
      }
    }

    baseDir ??= await getApplicationDocumentsDirectory();

    final dir = Directory('${baseDir.path}/video_annotator_projects');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  /// External folder where users on offline phones can drop pre-downloaded
  /// models (e.g. `models/sensevoice/model.int8.onnx` and `tokens.txt`).
  static Future<String> get externalModelsDir async {
    final root = await projectDir;
    final dir = Directory('$root/models');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  static Future<String> generateProjectPath() async {
    final dir = await projectDir;
    final now = DateTime.now();
    final timestamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
    return '$dir/$timestamp.va';
  }

  /// Extract project stem name from a `.va` file path (cross-platform safe).
  static String projectIdFromPath(String projectPath) {
    final normalized = projectPath.replaceAll('\\', '/');
    final fileName = normalized.split('/').last;
    return fileName.endsWith('.va')
        ? fileName.substring(0, fileName.length - 3)
        : fileName;
  }

  static String _parentDir(String filePath) {
    return filePath.replaceAll(RegExp(r'[/\\][^/\\]+$'), '');
  }

  /// Per-project recordings directory: `<projectDir>/recordings/<projectId>/`.
  /// Fixes the v1 bug where deleting one project wiped all projects' recordings.
  static Future<String> getRecordingsDir(String projectPath) async {
    final projectId = projectIdFromPath(projectPath);
    final dir = Directory('${_parentDir(projectPath)}/recordings/$projectId');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  static Future<void> saveProject(Project project, String projectPath) async {
    final file = File(projectPath);
    await file.writeAsString(jsonEncode(project.toJson()), flush: true);
  }

  static Future<Project?> loadProject(String projectPath) async {
    try {
      final file = File(projectPath);
      if (!await file.exists()) return null;
      final content = await file.readAsString();
      final json = jsonDecode(content) as Map<String, dynamic>;
      return Project.fromJson(json);
    } catch (e) {
      debugPrint('Failed to load project $projectPath: $e');
      return null;
    }
  }

  static Future<List<String>> listProjects() async {
    final dir = await projectDir;
    final directory = Directory(dir);
    if (!await directory.exists()) return [];

    final files = await directory.list().toList();
    return files
        .whereType<File>()
        .where((f) => f.path.endsWith('.va'))
        .map((f) => f.path)
        .toList()
      ..sort((a, b) => b.compareTo(a)); // newest first
  }

  static Future<void> deleteProject(String projectPath) async {
    final file = File(projectPath);
    if (await file.exists()) {
      await file.delete();
    }

    // Only delete this project's isolated recordings subfolder.
    final projectId = projectIdFromPath(projectPath);
    final projectRecordingsDir = Directory(
      '${_parentDir(projectPath)}/recordings/$projectId',
    );
    if (await projectRecordingsDir.exists()) {
      await projectRecordingsDir.delete(recursive: true);
    }
  }

  static String generateClipId() => _uuid.v4();
}
