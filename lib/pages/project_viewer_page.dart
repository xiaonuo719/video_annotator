import 'dart:io';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';
import '../models/clip_segment.dart';
import '../models/project.dart';
import '../services/asr_service.dart';
import '../services/project_service.dart';
import '../state/app_state.dart';
import '../widgets/clip_edit_dialog.dart';
import '../widgets/export_sheet.dart';
import '../widgets/project_meta_dialog.dart';

class ProjectViewerPage extends StatefulWidget {
  final String projectPath;
  final Project project;

  const ProjectViewerPage({
    super.key,
    required this.projectPath,
    required this.project,
  });

  @override
  State<ProjectViewerPage> createState() => _ProjectViewerPageState();
}

class _ProjectViewerPageState extends State<ProjectViewerPage> {
  late Project _project;
  String? _playingClipId;
  String? _transcribingClipId;
  bool _isBatchTranscribing = false;
  final AudioPlayer _audioPlayer = AudioPlayer();

  @override
  void initState() {
    super.initState();
    _project = widget.project;
    _audioPlayer.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed && mounted) {
        setState(() => _playingClipId = null);
      }
    });
  }

  @override
  void dispose() {
    _audioPlayer.dispose();
    super.dispose();
  }

  Future<void> _saveProject() async {
    _project.updatedAt = DateTime.now();
    await ProjectService.saveProject(_project, widget.projectPath);
  }

  Future<void> _retranscribeClip(ClipSegment clip) async {
    if (clip.audioPath == null || !File(clip.audioPath!).existsSync()) return;
    final appState = context.read<AppState>();
    if (!appState.isCurrentAsrReady) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先在设置页下载本地离线模型或配置 API')),
      );
      return;
    }

    setState(() => _transcribingClipId = clip.id);
    final remark = await AsrService.transcribe(
      audioPath: clip.audioPath!,
      engine: appState.asrEngine,
      whisperSize: appState.selectedModelSize,
      trimSilence: appState.trimSilence,
      apiKey: appState.asrEngine == AsrEngine.api ? appState.apiKey : null,
      apiEndpoint:
          appState.asrEngine == AsrEngine.api ? appState.apiEndpoint : null,
      apiModel: appState.asrEngine == AsrEngine.api ? appState.apiModel : null,
    );

    if (!mounted) return;
    setState(() {
      _transcribingClipId = null;
      final idx = _project.clips.indexWhere((c) => c.id == clip.id);
      if (idx != -1 && remark != null && remark.isNotEmpty) {
        _project.clips[idx] = _project.clips[idx].copyWith(
          remark: remark,
          rawRemark: remark,
          needsTranscribe: false,
        );
      }
    });
    await _saveProject();
  }

  Future<void> _retranscribeAll() async {
    if (_isBatchTranscribing) return;
    setState(() => _isBatchTranscribing = true);
    try {
      for (final clip in List<ClipSegment>.from(_project.clips)) {
        if (clip.audioPath != null && File(clip.audioPath!).existsSync()) {
          await _retranscribeClip(clip);
        }
      }
    } finally {
      if (mounted) setState(() => _isBatchTranscribing = false);
    }
  }

  Future<void> _editMeta() async {
    final res = await showProjectMetaDialog(
      context,
      vehicleName: _project.vehicleName,
      routeType: _project.routeType,
      videoTag: _project.videoTag,
      timeOffsetMs: _project.timeOffsetMs,
    );
    if (res != null && mounted) {
      setState(() {
        _project = Project(
          version: _project.version,
          name: _project.name,
          vehicleName: res.vehicleName,
          routeType: res.routeType,
          videoTag: res.videoTag,
          timeOffsetMs: res.timeOffsetMs,
          createdAt: _project.createdAt,
          updatedAt: DateTime.now(),
          clips: _project.clips,
        );
      });
      await _saveProject();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final appState = context.watch<AppState>();

    return Scaffold(
      appBar: AppBar(
        title: Text(_project.displayTitle),
        centerTitle: true,
        elevation: 0,
        actions: [
          if (appState.isCurrentAsrReady && _project.clips.any((c) => c.audioPath != null))
            IconButton(
              icon: _isBatchTranscribing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_fix_high),
              onPressed: _isBatchTranscribing ? null : _retranscribeAll,
              tooltip: '用当前模型批量重转写',
            ),
          IconButton(
            icon: const Icon(Icons.ios_share),
            onPressed: () => showExportSheet(
              context,
              project: _project,
              projectPath: widget.projectPath,
            ),
            tooltip: '导出',
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              color: theme.colorScheme.surfaceContainerHighest.withAlpha(77),
              child: Row(
                children: [
                  Icon(
                    Icons.video_file,
                    size: 40,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _project.displayTitle,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '创建: ${_formatDate(_project.createdAt)} · 片段: ${_project.clips.length}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    tooltip: '编辑车型/路线/视频代号',
                    onPressed: _editMeta,
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _project.clips.isEmpty
                  ? Center(
                      child: Text(
                        '无片段',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(8),
                      itemCount: _project.clips.length,
                      itemBuilder: (ctx, i) {
                        final clip = _project.clips[i];
                        return _ViewerClipItem(
                          clip: clip,
                          isPlaying: _playingClipId == clip.id,
                          isTranscribing: _transcribingClipId == clip.id,
                          onTap: () async {
                            final res = await showClipEditDialog(
                              context,
                              clip: clip,
                              onRetranscribe: () => _retranscribeClip(clip),
                            );
                            if (res != null && mounted) {
                              setState(() {
                                _project.clips[i] = clip.copyWith(
                                  type: res.type,
                                  remark: res.remark,
                                  clearRemark: res.remark.isEmpty,
                                  needsTranscribe: false,
                                );
                              });
                              await _saveProject();
                            }
                          },
                          onPlay: clip.audioPath != null
                              ? () => _playAudio(clip)
                              : null,
                          onStop: _playingClipId == clip.id
                              ? () => _stopAudio()
                              : null,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _playAudio(ClipSegment clip) async {
    if (clip.audioPath == null) return;
    await _audioPlayer.stop();
    try {
      await _audioPlayer.setFilePath(clip.audioPath!);
      await _audioPlayer.play();
      if (mounted) setState(() => _playingClipId = clip.id);
    } catch (_) {
      if (mounted) setState(() => _playingClipId = null);
    }
  }

  void _stopAudio() {
    _audioPlayer.stop();
    setState(() => _playingClipId = null);
  }

  String _formatDate(DateTime dt) {
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }
}

class _ViewerClipItem extends StatelessWidget {
  final ClipSegment clip;
  final bool isPlaying;
  final bool isTranscribing;
  final VoidCallback onTap;
  final VoidCallback? onPlay;
  final VoidCallback? onStop;

  const _ViewerClipItem({
    required this.clip,
    this.isPlaying = false,
    this.isTranscribing = false,
    required this.onTap,
    this.onPlay,
    this.onStop,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isHighlight = clip.type == '亮点';
    final isTakeover = clip.type == '接管';
    final bgColor = isTakeover
        ? const Color(0xFF1976D2).withAlpha(24)
        : isHighlight
        ? const Color(0xFFFFE082).withAlpha(51)
        : const Color(0xFFEF9A9A).withAlpha(51);
    final labelColor = isTakeover
        ? const Color(0xFF1976D2)
        : isHighlight
        ? const Color(0xFFFF8F00)
        : const Color(0xFFD32F2F);

    return Card(
      color: bgColor,
      margin: const EdgeInsets.symmetric(vertical: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 0,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 4,
                    height: 32,
                    decoration: BoxDecoration(
                      color: labelColor,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          clip.markTimeStr,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: labelColor.withAlpha(26),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                '${clip.type} #${clip.index}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: labelColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              clip.durationStr,
                              style: TextStyle(
                                fontSize: 12,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (clip.audioPath != null)
                              GestureDetector(
                                onTap: isPlaying ? onStop : onPlay,
                                child: Icon(
                                  isPlaying
                                      ? Icons.stop_circle
                                      : Icons.play_circle,
                                  size: 22,
                                  color: isPlaying
                                      ? theme.colorScheme.primary
                                      : theme.colorScheme.onSurfaceVariant,
                                ),
                              )
                            else
                              Icon(
                                Icons.mic_off,
                                size: 14,
                                color: theme.colorScheme.onSurfaceVariant
                                    .withAlpha(77),
                              ),
                            const SizedBox(width: 6),
                            Text(
                              _formatTime(clip.wallClockTime),
                              style: TextStyle(
                                fontSize: 11,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            if (isTranscribing) ...[
                              const SizedBox(width: 8),
                              const SizedBox(
                                width: 12,
                                height: 12,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (clip.remark != null && clip.remark!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.format_quote,
                        size: 16,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          clip.remark!,
                          style: TextStyle(
                            fontSize: 13,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _formatTime(DateTime dt) {
    return '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}:'
        '${dt.second.toString().padLeft(2, '0')}';
  }
}
