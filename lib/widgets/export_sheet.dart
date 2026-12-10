import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import '../models/project.dart';
import '../services/export_service.dart';
import '../services/project_service.dart';

/// Unified bottom sheet for multi-format export (Zip bundle, Markdown, Resolve CSV, TXT).
Future<void> showExportSheet(
  BuildContext context, {
  required Project project,
  required String? projectPath,
}) async {
  final stem = projectPath != null
      ? ProjectService.projectIdFromPath(projectPath)
      : project.name;

  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                child: Text(
                  '导出：${project.displayTitle}',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
              ),
              const Divider(),
              if (projectPath != null)
                ListTile(
                  leading: const Icon(Icons.folder_zip, color: Color(0xFF1976D2)),
                  title: const Text('导出完整项目包 (.zip，含 WAV 录音)'),
                  subtitle: const Text('推荐：传到电脑一键高精度重转写 + 生成文案与达芬奇标记'),
                  onTap: () async {
                    Navigator.pop(ctx);
                    final zipFile = await ExportService.createProjectZip(
                      project,
                      projectPath,
                    );
                    await Share.shareXFiles(
                      [XFile(zipFile.path)],
                      text: '智驾实测项目包：${project.displayTitle}',
                    );
                  },
                ),
              ListTile(
                leading: const Icon(Icons.description, color: Color(0xFF2E7D32)),
                title: const Text('导出智驾复盘 Markdown (.md)'),
                subtitle: const Text('含时间码索引表与分类汇总，兼容飞书与达芬奇脚本'),
                trailing: IconButton(
                  icon: const Icon(Icons.copy, size: 20),
                  tooltip: '复制 Markdown',
                  onPressed: () async {
                    final md = ExportService.generateMarkdown(project);
                    await Clipboard.setData(ClipboardData(text: md));
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                    }
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已复制 Markdown 到剪贴板')),
                      );
                    }
                  },
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  final md = ExportService.generateMarkdown(project);
                  final file = await ExportService.writeTempExportFile(
                    baseName: stem,
                    extension: 'md',
                    content: md,
                  );
                  await Share.shareXFiles(
                    [XFile(file.path)],
                    text: '智驾复盘 Markdown',
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.movie_edit, color: Color(0xFFFF8F00)),
                title: const Text('导出达芬奇 Marker CSV (.csv)'),
                subtitle: const Text('60fps 标准时间码 + 红/绿/蓝分类色标'),
                onTap: () async {
                  Navigator.pop(ctx);
                  final csv = ExportService.generateResolveCsv(project);
                  final file = await ExportService.writeTempExportFile(
                    baseName: '${stem}_resolve_markers',
                    extension: 'csv',
                    content: csv,
                  );
                  await Share.shareXFiles(
                    [XFile(file.path)],
                    text: 'DaVinci Resolve Markers',
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.text_snippet_outlined),
                title: const Text('导出传统 TXT (.txt)'),
                subtitle: const Text('兼容旧版 video-cutter 格式'),
                onTap: () async {
                  Navigator.pop(ctx);
                  final txt = ExportService.generateLegacyTxt(project);
                  final file = await ExportService.writeTempExportFile(
                    baseName: stem,
                    extension: 'txt',
                    content: txt,
                  );
                  await Share.shareXFiles(
                    [XFile(file.path)],
                    text: '视频标注 TXT',
                  );
                },
              ),
            ],
          ),
        ),
      );
    },
  );
}
