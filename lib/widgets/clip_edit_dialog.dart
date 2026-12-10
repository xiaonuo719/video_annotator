import 'package:flutter/material.dart';
import '../models/clip_segment.dart';

class ClipEditResult {
  final String type;
  final String remark;

  ClipEditResult({required this.type, required this.remark});
}

Future<ClipEditResult?> showClipEditDialog(
  BuildContext context, {
  required ClipSegment clip,
  VoidCallback? onRetranscribe,
}) async {
  final remarkCtrl = TextEditingController(text: clip.remark ?? '');
  String selectedType = clip.type;
  const types = ['接管', '亮点', '不足'];

  final result = await showDialog<ClipEditResult>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text('编辑片段 (${clip.markTimeStr})'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                children: types.map((t) {
                  return ChoiceChip(
                    label: Text(t),
                    selected: selectedType == t,
                    onSelected: (_) => setState(() => selectedType = t),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: remarkCtrl,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: '语音转写 / 场景备注',
                  hintText: '输入或修正智驾场景描述…',
                  border: OutlineInputBorder(),
                ),
              ),
              if (clip.audioPath != null && onRetranscribe != null) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      onRetranscribe();
                    },
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('用当前模型重新转写此录音'),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              ctx,
              ClipEditResult(
                type: selectedType,
                remark: remarkCtrl.text.trim(),
              ),
            ),
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );

  remarkCtrl.dispose();
  return result;
}
