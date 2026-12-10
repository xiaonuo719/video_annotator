import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/project.dart';
import '../services/project_service.dart';
import '../state/app_state.dart';
import 'project_viewer_page.dart';

class ProjectsPage extends StatefulWidget {
  const ProjectsPage({super.key});

  @override
  State<ProjectsPage> createState() => _ProjectsPageState();
}

class _ProjectsPageState extends State<ProjectsPage> {
  List<_ProjectListEntry> _entries = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadProjects();
  }

  Future<void> _loadProjects() async {
    setState(() => _isLoading = true);
    final paths = await ProjectService.listProjects();
    final loaded = <_ProjectListEntry>[];
    for (final path in paths) {
      final proj = await ProjectService.loadProject(path);
      loaded.add(_ProjectListEntry(path: path, project: proj));
    }
    if (!mounted) return;
    setState(() {
      _entries = loaded;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = context.watch<AppState>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('历史项目'),
        elevation: 0,
        automaticallyImplyLeading: false,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadProjects,
            tooltip: '刷新',
          ),
        ],
      ),
      body: SafeArea(
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _entries.isEmpty
            ? Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.folder_open,
                      size: 64,
                      color: theme.colorScheme.onSurfaceVariant.withAlpha(100),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '暂无项目',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '在主页标记片段后自动创建项目',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant.withAlpha(150),
                      ),
                    ),
                  ],
                ),
              )
            : ListView.builder(
                padding: const EdgeInsets.all(8),
                itemCount: _entries.length,
                itemBuilder: (ctx, i) {
                  final entry = _entries[i];
                  final path = entry.path;
                  final proj = entry.project;
                  final fallbackName = ProjectService.projectIdFromPath(path);
                  final title = proj?.displayTitle ?? fallbackName;
                  final subtitle = proj != null
                      ? '$fallbackName · ${proj.clips.length} 个片段'
                      : path;
                  final isCurrentProject = state.currentProjectPath == path;

                  return Card(
                    color: isCurrentProject
                        ? theme.colorScheme.primaryContainer
                        : null,
                    child: ListTile(
                      leading: Icon(
                        Icons.video_file,
                        color: isCurrentProject
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                      title: Text(
                        title,
                        style: TextStyle(
                          fontWeight: isCurrentProject
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                      subtitle: Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isCurrentProject)
                            Chip(
                              label: const Text('当前'),
                              labelStyle: TextStyle(
                                fontSize: 10,
                                color: theme.colorScheme.onPrimary,
                              ),
                              backgroundColor: theme.colorScheme.primary,
                              padding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                            )
                          else
                            IconButton(
                              icon: const Icon(Icons.play_circle_outline),
                              tooltip: '加载到主页继续标注',
                              onPressed: () async {
                                await state.loadProject(path);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('已加载: $title')),
                                  );
                                }
                              },
                            ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _confirmDelete(context, path, title),
                            tooltip: '删除',
                          ),
                        ],
                      ),
                      onTap: () async {
                        final project =
                            proj ?? await ProjectService.loadProject(path);
                        if (project != null && context.mounted) {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ProjectViewerPage(
                                projectPath: path,
                                project: project,
                              ),
                            ),
                          );
                          _loadProjects();
                        }
                      },
                    ),
                  );
                },
              ),
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    String path,
    String title,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除项目 "$title" 及其录音吗？此操作不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      await ProjectService.deleteProject(path);
      _loadProjects();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已删除: $title')),
        );
      }
    }
  }
}

class _ProjectListEntry {
  final String path;
  final Project? project;

  _ProjectListEntry({required this.path, required this.project});
}
