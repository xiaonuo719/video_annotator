import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/asr_service.dart';
import '../services/project_service.dart';
import '../state/app_state.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _apiKeyController;
  late final TextEditingController _apiEndpointController;
  late final TextEditingController _apiModelController;
  bool _initialized = false;
  String? _externalModelsPath;

  @override
  void initState() {
    super.initState();
    ProjectService.externalModelsDir.then((p) {
      if (mounted) setState(() => _externalModelsPath = p);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      final state = Provider.of<AppState>(context, listen: false);
      _apiKeyController = TextEditingController(text: state.apiKey ?? '');
      _apiEndpointController = TextEditingController(
        text: state.apiEndpoint ?? '',
      );
      _apiModelController = TextEditingController(
        text: state.apiModel ?? 'whisper-1',
      );
    }
  }

  @override
  void dispose() {
    _apiKeyController.dispose();
    _apiEndpointController.dispose();
    _apiModelController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('设置'),
        elevation: 0,
        automaticallyImplyLeading: false,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // ---- ASR section ----
            Text(
              '语音转文字（离线优先）',
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _ModeChip(
                            label: 'SenseVoice\n离线推荐',
                            selected: state.asrEngine == AsrEngine.senseVoice,
                            onTap: () => state.setAsrEngine(AsrEngine.senseVoice),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _ModeChip(
                            label: 'Whisper\n离线',
                            selected: state.asrEngine == AsrEngine.whisperLocal,
                            onTap: () =>
                                state.setAsrEngine(AsrEngine.whisperLocal),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _ModeChip(
                            label: '云端\nAPI',
                            selected: state.asrEngine == AsrEngine.api,
                            onTap: () => state.setAsrEngine(AsrEngine.api),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (state.asrEngine == AsrEngine.senseVoice)
                      _buildSenseVoicePanel(context, state, theme)
                    else if (state.asrEngine == AsrEngine.whisperLocal)
                      _buildWhisperPanel(context, state, theme)
                    else
                      _buildApiPanel(context, state),
                    const Divider(height: 24),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('自动裁剪首尾静音/风噪'),
                      subtitle: const Text('减少 10 秒录音尾段空白导致的重复幻觉（原录音完整保留）'),
                      value: state.trimSilence,
                      onChanged: state.setTrimSilence,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('无模型时仍保留 10s 录音'),
                      subtitle: const Text('离线先存 WAV，回电脑端一键高精度重转写'),
                      value: state.alwaysRecordAudio,
                      onChanged: state.setAlwaysRecordAudio,
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 24),

            // ---- Recording & Window section ----
            Text(
              '录音与片段窗口',
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '单次自动录音时长：${state.recordDurationSeconds} 秒',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Slider(
                      value: state.recordDurationSeconds.toDouble(),
                      min: 5,
                      max: 20,
                      divisions: 15,
                      label: '${state.recordDurationSeconds}s',
                      onChanged: (v) =>
                          state.setRecordDurationSeconds(v.round()),
                    ),
                    const Divider(height: 16),
                    Text(
                      '片段前后窗口：前后 ${state.windowSeconds} 秒（共 ${state.windowSeconds * 2} 秒）',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Slider(
                      value: state.windowSeconds.toDouble(),
                      min: 5,
                      max: 120,
                      divisions: 23,
                      label: '${state.windowSeconds}s',
                      onChanged: (v) => state.setWindowSeconds(v.round()),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 24),

            // ---- Project quick management ----
            Text(
              '当前项目管理',
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: const Icon(Icons.delete_forever, color: Colors.red),
                title: const Text(
                  '删除当前项目',
                  style: TextStyle(color: Colors.red),
                ),
                subtitle: const Text('仅删除当前项目文件与本项目录音'),
                enabled: state.currentProjectPath != null,
                onTap: () => _confirmDeleteProject(context, state),
              ),
            ),

            const SizedBox(height: 24),

            // ---- About section ----
            Text(
              '关于',
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Column(
                children: [
                  const ListTile(
                    leading: Icon(Icons.info_outline),
                    title: Text('视频标注工具（智驾工作流版）'),
                    subtitle: Text('版本 2.0.0 · 离线优先'),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: Icon(
                      Icons.volume_up,
                      color: theme.colorScheme.primary,
                    ),
                    title: const Text('音量键快速标记'),
                    subtitle: const Text('计时运行时：音量+ → 亮点，音量- → 不足'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSenseVoicePanel(
    BuildContext context,
    AppState state,
    ThemeData theme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'SenseVoiceSmall (int8, ~228MB) — 中文车内抗噪极强，无 Whisper 重复幻觉，完全离线运行。',
          style: TextStyle(fontSize: 12),
        ),
        const SizedBox(height: 12),
        if (state.isSenseVoiceDownloaded)
          Row(
            children: [
              const Icon(Icons.check_circle, color: Colors.green, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'SenseVoiceSmall 已就绪（离线可用）',
                  style: TextStyle(color: Colors.green),
                ),
              ),
              TextButton(
                onPressed: () => state.deleteSenseVoice(),
                child: const Text('删除', style: TextStyle(color: Colors.red)),
              ),
            ],
          )
        else if (state.isDownloading)
          Row(
            children: [
              Expanded(
                child: LinearProgressIndicator(
                  value: state.downloadProgress,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '${(state.downloadProgress * 100).toInt()}%',
                style: theme.textTheme.bodySmall,
              ),
            ],
          )
        else
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => state.downloadSenseVoice(),
                  icon: const Icon(Icons.download),
                  label: const Text('在线下载 (~228MB)'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => state.checkModelStatus(),
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('检测本地'),
              ),
            ],
          ),
        if (state.lastDownloadError != null) ...[
          const SizedBox(height: 8),
          Text(
            state.lastDownloadError!,
            style: const TextStyle(color: Colors.red, fontSize: 12),
          ),
        ],
        if (_externalModelsPath != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withAlpha(77),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '不联网手动导入：用电脑将 model.int8.onnx 与 tokens.txt 拷入：\n$_externalModelsPath/sensevoice/\n然后点「检测本地」即可离线使用。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 11,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildWhisperPanel(
    BuildContext context,
    AppState state,
    ThemeData theme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Whisper 模型大小', style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        DropdownButton<WhisperModelSize>(
          value: state.selectedModelSize,
          isExpanded: true,
          items: WhisperModelSize.values.map((size) {
            return DropdownMenuItem(value: size, child: Text(size.displayName));
          }).toList(),
          onChanged: (size) {
            if (size != null) state.setSelectedModelSize(size);
          },
        ),
        const SizedBox(height: 12),
        if (state.isWhisperModelDownloaded)
          Row(
            children: [
              const Icon(Icons.check_circle, color: Colors.green, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '已下载 ${state.selectedModelSize.displayName}',
                  style: const TextStyle(color: Colors.green),
                ),
              ),
              TextButton(
                onPressed: () => state.deleteWhisperModel(),
                child: const Text('删除', style: TextStyle(color: Colors.red)),
              ),
            ],
          )
        else if (state.isDownloading)
          Row(
            children: [
              Expanded(
                child: LinearProgressIndicator(
                  value: state.downloadProgress,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '${(state.downloadProgress * 100).toInt()}%',
                style: theme.textTheme.bodySmall,
              ),
            ],
          )
        else
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => state.downloadWhisperModel(),
              icon: const Icon(Icons.download),
              label: const Text('下载 Whisper 模型'),
            ),
          ),
      ],
    );
  }

  Widget _buildApiPanel(BuildContext context, AppState state) {
    return Column(
      children: [
        TextField(
          controller: _apiKeyController,
          decoration: const InputDecoration(
            labelText: 'API Key',
            hintText: 'sk-...',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: state.setApiKey,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _apiEndpointController,
          decoration: const InputDecoration(
            labelText: 'API Endpoint',
            hintText: 'https://api.siliconflow.cn/v1/audio/transcriptions',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: state.setApiEndpoint,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _apiModelController,
          decoration: const InputDecoration(
            labelText: 'Model 名称',
            hintText: 'FunAudioLLM/SenseVoiceSmall 或 whisper-1',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: state.setApiModel,
        ),
      ],
    );
  }

  Future<void> _confirmDeleteProject(
    BuildContext context,
    AppState state,
  ) async {
    if (state.currentProjectPath == null) return;
    final name = state.projectName;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除项目 "$name" 吗？此操作不可恢复。'),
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

    if (confirmed == true) {
      await state.deleteCurrentProject();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已删除: $name')),
        );
      }
    }
  }
}

class _ModeChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ModeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: selected
              ? theme.colorScheme.primaryContainer
              : theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected
                ? theme.colorScheme.primary
                : theme.colorScheme.outline.withAlpha(77),
            width: selected ? 2 : 1,
          ),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            color: selected
                ? theme.colorScheme.onPrimaryContainer
                : theme.colorScheme.onSurfaceVariant,
            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}
