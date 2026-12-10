# Video Annotator (v2 · 智驾离线实测工作流)

面向智驾（NOA / 城市智驾）实测的离线优先 Flutter 标注工具。实车测试时一键打标 + 自动录音转写，回到电脑端通过 `tools/process_va_export.py` 一键对接文案生成与 DaVinci Resolve 自动打标。

## 核心能力

- **三类快捷打标**：`接管` / `亮点` / `不足`（支持计时中按音量键 `音量+` 标亮点、`音量-` 标不足）。
- **10 秒自动录音与防幻觉裁剪**：按下打标按钮后默认自动录制 10 秒 16kHz 单声道 WAV（可在设置页调为 5–20 秒，再次点击当前按钮可取消）。转写前通过纯 Dart `WavTrimmer` 自动裁剪首尾风噪/静音（原录音按项目独立目录完整保留），并过滤 Whisper 重复幻觉与 SenseVoice 特殊标签。
- **离线优先 ASR（推荐 SenseVoiceSmall）**：内置 `sherpa_onnx` 离线推理（SenseVoiceSmall int8, ~228MB），同时保留本地 Whisper 与云端 OpenAI 兼容 API 可选；无模型时也可勾选「仅录音存底」，回到电脑端批量高精度重转写。
- **智驾项目元数据与多格式导出**：支持配置车型、路线类型（城区/跨城/高速/综合）、视频代号（A/B/C）与时间轴偏移校准；支持导出完整 `.zip` 项目包（含 WAV 录音）、智驾复盘 `.md`、DaVinci Resolve 60fps Marker `.csv` 与传统 `.txt`。

## SenseVoice 离线模型导入（无网络手机）

可在 App「设置 → 语音转文字」中在线下载，或通过电脑手动拷入离线模型：

1. 准备 `model.int8.onnx` 与 `tokens.txt`（来自 `sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17`）。
2. 将两个文件放入手机应用外部存储目录：
   ```text
   Android/data/<applicationId>/files/video_annotator_projects/models/sensevoice/
   ├── model.int8.onnx
   └── tokens.txt
   ```
3. 打开 App 设置页，点击 **「检测本地」** 即可完全离线使用。

## 电脑端后处理工作流 (`tools/process_va_export.py`)

纯 Python 标准库实现（零第三方依赖），可将手机导出的 `.zip` 项目包（或 `.va` / `.json` / `.txt`）直接转换为下游产物：

```bash
# 基础转换：生成 data.md（文案输入）、timeline_index.md（达芬奇时间码索引）、resolve_markers.csv
python tools/process_va_export.py cross_city_bundle.zip city_bundle.zip -o ./out

# 可选：对原始 WAV 调用云端高精度 ASR 重转写 + LLM 智驾术语润色
set ASR_API_KEY=sk-xxx
set ASR_API_BASE=https://api.siliconflow.cn/v1/audio/transcriptions
set ASR_MODEL=FunAudioLLM/SenseVoiceSmall
set LLM_API_KEY=sk-xxx
set LLM_API_BASE=https://api.deepseek.com/v1/chat/completions
set LLM_MODEL=deepseek-chat
python tools/process_va_export.py bundle.zip --retranscribe --polish -o ./out

# 可选：直接向本地打开的 DaVinci Resolve 写入彩色 Clip Markers
python tools/process_va_export.py bundle.zip --apply-resolve
```

## CI 构建与质量校验

GitHub Actions 工作流 [`.github/workflows/build_apk.yml`](.github/workflows/build_apk.yml) 在每次推送与 PR 时自动执行：

1. `flutter pub get`
2. `flutter analyze`
3. `flutter test`
4. 构建 Debug 与 Release APK 并上传 Artifact。
