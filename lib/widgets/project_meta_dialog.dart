import 'package:flutter/material.dart';

class ProjectMetaResult {
  final String vehicleName;
  final String routeType;
  final String videoTag;
  final int timeOffsetMs;

  ProjectMetaResult({
    required this.vehicleName,
    required this.routeType,
    required this.videoTag,
    required this.timeOffsetMs,
  });
}

Future<ProjectMetaResult?> showProjectMetaDialog(
  BuildContext context, {
  required String vehicleName,
  required String routeType,
  required String videoTag,
  required int timeOffsetMs,
}) async {
  final vehicleCtrl = TextEditingController(text: vehicleName);
  final videoTagCtrl = TextEditingController(text: videoTag);
  final offsetCtrl = TextEditingController(
    text: (timeOffsetMs / 1000.0).toStringAsFixed(1),
  );
  String selectedRoute = routeType.isNotEmpty ? routeType : '城区';
  const routes = ['城区', '跨城', '高速', '综合'];

  final result = await showDialog<ProjectMetaResult>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('项目信息（智驾元数据）'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: vehicleCtrl,
                decoration: const InputDecoration(
                  labelText: '测试车型',
                  hintText: '例如：东风日产 NX7 / 丰田 BZ7',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              const Text('路线类型', style: TextStyle(fontSize: 12)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: routes.map((r) {
                  return ChoiceChip(
                    label: Text(r),
                    selected: selectedRoute == r,
                    onSelected: (_) => setState(() => selectedRoute = r),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: videoTagCtrl,
                decoration: const InputDecoration(
                  labelText: '对应视频代号（匹配达芬奇素材名）',
                  hintText: '例如：A、B、C',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: offsetCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '时间轴校准偏移（秒，可选）',
                  hintText: '0.0（正数延后，负数提前）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final offsetSec = double.tryParse(offsetCtrl.text.trim()) ?? 0.0;
              Navigator.pop(
                ctx,
                ProjectMetaResult(
                  vehicleName: vehicleCtrl.text.trim(),
                  routeType: selectedRoute,
                  videoTag: videoTagCtrl.text.trim().isEmpty
                      ? 'A'
                      : videoTagCtrl.text.trim(),
                  timeOffsetMs: (offsetSec * 1000).round(),
                ),
              );
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );

  vehicleCtrl.dispose();
  videoTagCtrl.dispose();
  offsetCtrl.dispose();
  return result;
}
