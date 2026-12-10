import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/clip_segment.dart';
import '../services/asr_service.dart';
import '../state/app_state.dart';
import '../widgets/clip_edit_dialog.dart';
import '../widgets/export_sheet.dart';
import '../widgets/project_meta_dialog.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        automaticallyImplyLeading: false,
        toolbarHeight: 0,
      ),
      body: const SafeArea(
        child: Column(
          children: [
            _ProjectHeader(),
            _ProjectActionsRow(),
            Divider(height: 1),
            Expanded(child: _ClipListSection()),
            _MarkButtonsRow(),
          ],
        ),
      ),
    );
  }
}

class _ProjectHeader extends StatelessWidget {
  const _ProjectHeader();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Project title + metadata badge + edit button
          Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _editMetadata(context, state),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            state.currentProject.displayTitle,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (state.isDirty)
                          const Text(
                            ' *',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.edit_outlined,
                          size: 16,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (state.clips.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.ios_share, size: 20),
                  tooltip: '导出项目',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => showExportSheet(
                    context,
                    project: state.currentProject,
                    projectPath: state.currentProjectPath,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          // Timer and controls row
          Row(
            children: [
              IconButton(
                onPressed: () => state.toggle(),
                icon: Icon(
                  state.isRunning ? Icons.stop : Icons.play_arrow,
                  color: state.isRunning ? Colors.red : Colors.green,
                ),
                style: IconButton.styleFrom(
                  backgroundColor:
                      (state.isRunning ? Colors.red : Colors.green)
                          .withAlpha(26),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                state.formattedTime,
                style: TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.w300,
                  fontFamily: 'monospace',
                  color: state.isRunning
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurface,
                ),
              ),
              const Spacer(),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${state.clips.length} 个片段',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    state.isCurrentAsrReady
                        ? state.asrEngine.shortName
                        : '仅录音存底',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: state.isCurrentAsrReady
                          ? Colors.green
                          : Colors.orange,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _editMetadata(BuildContext context, AppState state) async {
    final res = await showProjectMetaDialog(
      context,
      vehicleName: state.vehicleName,
      routeType: state.routeType,
      videoTag: state.videoTag,
      timeOffsetMs: state.timeOffsetMs,
    );
    if (res != null) {
      state.updateProjectMetadata(
        vehicleName: res.vehicleName,
        routeType: res.routeType,
        videoTag: res.videoTag,
        timeOffsetMs: res.timeOffsetMs,
      );
    }
  }
}

class _ProjectActionsRow extends StatelessWidget {
  const _ProjectActionsRow();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () {
                state.newProject();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('已创建新项目')),
                );
              },
              icon: const Icon(Icons.add, size: 18),
              label: const Text('新建'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: state.clips.isNotEmpty
                  ? () {
                      state.saveProject();
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('已保存: ${state.projectName}')),
                      );
                    }
                  : null,
              icon: const Icon(Icons.save, size: 18),
              label: const Text('保存'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: state.clips.isNotEmpty
                  ? () => showExportSheet(
                        context,
                        project: state.currentProject,
                        projectPath: state.currentProjectPath,
                      )
                  : null,
              icon: const Icon(Icons.ios_share, size: 18),
              label: const Text('导出'),
            ),
          ),
        ],
      ),
    );
  }
}

class _ClipListSection extends StatelessWidget {
  const _ClipListSection();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final theme = Theme.of(context);

    if (state.clips.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.bookmark_border,
              size: 48,
              color: theme.colorScheme.onSurfaceVariant.withAlpha(100),
            ),
            const SizedBox(height: 12),
            Text(
              '还没有标记任何片段',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            Text(
              '点击下方按钮或按音量键开始标注',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant.withAlpha(150),
              ),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      itemCount: state.clips.length,
      itemBuilder: (ctx, i) {
        final clip = state.clips[i];
        final isTranscribing = state.transcribingClipId == clip.id;
        return _ClipItem(
          clip: clip,
          isTranscribing: isTranscribing,
          onTap: () async {
            final res = await showClipEditDialog(
              context,
              clip: clip,
              onRetranscribe: state.isCurrentAsrReady
                  ? () => state.retranscribeClip(clip.id)
                  : null,
            );
            if (res != null) {
              await state.updateClip(
                clip.id,
                type: res.type,
                remark: res.remark,
              );
            }
          },
          onDelete: () => state.removeClip(clip),
        );
      },
    );
  }
}

class _ClipItem extends StatelessWidget {
  final ClipSegment clip;
  final bool isTranscribing;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _ClipItem({
    required this.clip,
    required this.isTranscribing,
    required this.onTap,
    required this.onDelete,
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
      margin: const EdgeInsets.symmetric(vertical: 3),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 0,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 4,
                height: 36,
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
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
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
                            fontSize: 11,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (clip.audioPath != null) ...[
                          const SizedBox(width: 4),
                          Icon(
                            Icons.mic,
                            size: 14,
                            color: theme.colorScheme.primary,
                          ),
                        ],
                        if (isTranscribing) ...[
                          const SizedBox(width: 6),
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 4),
                          const Text('转写中…', style: TextStyle(fontSize: 11)),
                        ] else if (clip.needsTranscribe &&
                            clip.audioPath != null) ...[
                          const SizedBox(width: 6),
                          const Text(
                            '已存录音(待转写)',
                            style: TextStyle(fontSize: 11, color: Colors.orange),
                          ),
                        ],
                      ],
                    ),
                    if (clip.remark != null && clip.remark!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary.withAlpha(13),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          clip.remark!,
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.onSurface,
                          ),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline, size: 20),
                visualDensity: VisualDensity.compact,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MarkButtonsRow extends StatelessWidget {
  const _MarkButtonsRow();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: _CompactMarkButton(
              type: '接管',
              color: const Color(0xFF1976D2),
              textColor: Colors.white,
              isRecording: state.isRecording && state.recordingType == '接管',
              recordingSecondsLeft: state.recordingSecondsLeft,
              totalSeconds: state.recordDurationSeconds,
              onTap: () {
                if (!state.isRecording) {
                  state.onMarkButtonPressed('接管');
                }
              },
              onCancel: () => state.cancelRecording(),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _CompactMarkButton(
              type: '亮点',
              color: const Color(0xFFFFA000),
              textColor: Colors.black,
              isRecording: state.isRecording && state.recordingType == '亮点',
              recordingSecondsLeft: state.recordingSecondsLeft,
              totalSeconds: state.recordDurationSeconds,
              onTap: () {
                if (!state.isRecording) {
                  state.onMarkButtonPressed('亮点');
                }
              },
              onCancel: () => state.cancelRecording(),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _CompactMarkButton(
              type: '不足',
              color: const Color(0xFFD32F2F),
              textColor: Colors.white,
              isRecording: state.isRecording && state.recordingType == '不足',
              recordingSecondsLeft: state.recordingSecondsLeft,
              totalSeconds: state.recordDurationSeconds,
              onTap: () {
                if (!state.isRecording) {
                  state.onMarkButtonPressed('不足');
                }
              },
              onCancel: () => state.cancelRecording(),
            ),
          ),
        ],
      ),
    );
  }
}

class _CompactMarkButton extends StatefulWidget {
  final String type;
  final Color color;
  final Color textColor;
  final bool isRecording;
  final int recordingSecondsLeft;
  final int totalSeconds;
  final VoidCallback onTap;
  final VoidCallback onCancel;

  const _CompactMarkButton({
    required this.type,
    required this.color,
    required this.textColor,
    required this.isRecording,
    required this.recordingSecondsLeft,
    required this.totalSeconds,
    required this.onTap,
    required this.onCancel,
  });

  @override
  State<_CompactMarkButton> createState() => _CompactMarkButtonState();
}

class _CompactMarkButtonState extends State<_CompactMarkButton> {
  bool _flash = false;

  void _triggerFlash() {
    setState(() => _flash = true);
    Future.delayed(const Duration(milliseconds: 100), () {
      if (mounted) setState(() => _flash = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final isThisRecording = widget.isRecording;

    return GestureDetector(
      onTap: () {
        if (isThisRecording) {
          widget.onCancel();
        } else {
          _triggerFlash();
          widget.onTap();
        }
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        height: 112,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: isThisRecording
              ? widget.color.withAlpha(77)
              : _flash
              ? widget.color
              : widget.color.withAlpha(200),
          boxShadow: [
            BoxShadow(
              color: widget.color.withAlpha(_flash ? 150 : 51),
              blurRadius: _flash ? 12 : 4,
            ),
          ],
        ),
        child: Center(
          child: isThisRecording
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        value: widget.recordingSecondsLeft /
                            (widget.totalSeconds > 0 ? widget.totalSeconds : 10),
                        color: widget.textColor,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${widget.recordingSecondsLeft}s',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: widget.textColor,
                      ),
                    ),
                  ],
                )
              : Text(
                  widget.type,
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    color: widget.textColor,
                  ),
                ),
        ),
      ),
    );
  }
}
