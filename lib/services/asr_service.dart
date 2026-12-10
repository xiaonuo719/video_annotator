import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;
import 'package:whisper_flutter_new/whisper_flutter_new.dart';
import 'project_service.dart';
import 'wav_trimmer.dart';

/// Supported speech-to-text engines.
enum AsrEngine {
  senseVoice, // Recommended: offline SenseVoiceSmall int8 via sherpa_onnx
  whisperLocal, // Legacy: offline whisper.cpp via whisper_flutter_new
  api, // Optional: OpenAI-compatible cloud API
}

extension AsrEngineExt on AsrEngine {
  String get displayName {
    switch (this) {
      case AsrEngine.senseVoice:
        return 'SenseVoice 离线 (推荐)';
      case AsrEngine.whisperLocal:
        return 'Whisper 离线';
      case AsrEngine.api:
        return '云端 API';
    }
  }

  String get shortName {
    switch (this) {
      case AsrEngine.senseVoice:
        return 'SenseVoice';
      case AsrEngine.whisperLocal:
        return 'Whisper';
      case AsrEngine.api:
        return 'API';
    }
  }
}

enum WhisperModelSize { tiny, base, small, medium }

extension WhisperModelSizeExt on WhisperModelSize {
  String get displayName {
    switch (this) {
      case WhisperModelSize.tiny:
        return 'Tiny (~39MB)';
      case WhisperModelSize.base:
        return 'Base (~140MB)';
      case WhisperModelSize.small:
        return 'Small (~466MB)';
      case WhisperModelSize.medium:
        return 'Medium (~1.5GB)';
    }
  }

  String get fileName {
    switch (this) {
      case WhisperModelSize.tiny:
        return 'ggml-tiny.bin';
      case WhisperModelSize.base:
        return 'ggml-base.bin';
      case WhisperModelSize.small:
        return 'ggml-small.bin';
      case WhisperModelSize.medium:
        return 'ggml-medium.bin';
    }
  }

  WhisperModel get toWhisperModel {
    switch (this) {
      case WhisperModelSize.tiny:
        return WhisperModel.tiny;
      case WhisperModelSize.base:
        return WhisperModel.base;
      case WhisperModelSize.small:
        return WhisperModel.small;
      case WhisperModelSize.medium:
        return WhisperModel.medium;
    }
  }
}

/// Unified speech recognition service (Offline SenseVoice, Offline Whisper, Cloud API).
class AsrService {
  static const _whisperDownloadHost =
      'https://hf-mirror.com/ggerganov/whisper.cpp/resolve/main';

  static const _senseVoiceDownloadHost =
      'https://hf-mirror.com/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/main';

  static const senseVoiceModelFile = 'model.int8.onnx';
  static const senseVoiceTokensFile = 'tokens.txt';

  static const defaultAdasPrompt =
      '简体中文。智驾测评实测记录：压实线、斑马线、避让、绕行、雪糕桶、施工路段、龟速行驶、左转路口、右转车道、汇入高架、幽灵刹车、鬼探头、加塞、博弈、接管、NOA、LCC、AEB、红绿灯识别。';

  static Future<String> get _appSupportDir async {
    final dir = await getApplicationSupportDirectory();
    return dir.path;
  }

  static Future<String> get _senseVoiceInternalDir async {
    final base = await _appSupportDir;
    final dir = Directory('$base/sensevoice');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  /// Resolves SenseVoice model directory from either internal app support dir
  /// or user-dropped external offline folder (`<projectDir>/models/sensevoice/`).
  static Future<String?> resolveSenseVoiceDir() async {
    final internal = await _senseVoiceInternalDir;
    if (_hasSenseVoiceFiles(internal)) return internal;

    try {
      final externalBase = await ProjectService.externalModelsDir;
      final externalDir = '$externalBase/sensevoice';
      if (_hasSenseVoiceFiles(externalDir)) return externalDir;
    } catch (_) {}

    return null;
  }

  static bool _hasSenseVoiceFiles(String dirPath) {
    final modelFile = File('$dirPath/$senseVoiceModelFile');
    final tokensFile = File('$dirPath/$senseVoiceTokensFile');
    return modelFile.existsSync() &&
        tokensFile.existsSync() &&
        modelFile.lengthSync() > 1024 * 1024;
  }

  static Future<bool> isSenseVoiceDownloaded() async {
    return (await resolveSenseVoiceDir()) != null;
  }

  static Future<bool> downloadSenseVoice({
    void Function(double progress)? onProgress,
    void Function(String error)? onError,
  }) async {
    final dir = await _senseVoiceInternalDir;
    if (_hasSenseVoiceFiles(dir)) return true;

    final tokensOk = await _downloadFile(
      url: '$_senseVoiceDownloadHost/$senseVoiceTokensFile',
      targetPath: '$dir/$senseVoiceTokensFile',
      onError: onError,
    );
    if (!tokensOk) return false;

    final modelOk = await _downloadFile(
      url: '$_senseVoiceDownloadHost/$senseVoiceModelFile',
      targetPath: '$dir/$senseVoiceModelFile',
      onProgress: onProgress,
      onError: onError,
    );
    return modelOk && _hasSenseVoiceFiles(dir);
  }

  static Future<void> deleteSenseVoice() async {
    final dir = await _senseVoiceInternalDir;
    final modelFile = File('$dir/$senseVoiceModelFile');
    final tokensFile = File('$dir/$senseVoiceTokensFile');
    if (modelFile.existsSync()) modelFile.deleteSync();
    if (tokensFile.existsSync()) tokensFile.deleteSync();
  }

  // ---- Whisper model management ----

  static Future<bool> isWhisperModelDownloaded(WhisperModelSize size) async {
    final dir = await _appSupportDir;
    final file = File('$dir/${size.fileName}');
    if (file.existsSync()) return true;

    // Also allow dropping ggml-*.bin into external models/whisper folder.
    try {
      final externalBase = await ProjectService.externalModelsDir;
      final extFile = File('$externalBase/whisper/${size.fileName}');
      if (extFile.existsSync()) return true;
    } catch (_) {}

    return false;
  }

  static Future<String?> _resolveWhisperDir(WhisperModelSize size) async {
    final dir = await _appSupportDir;
    if (File('$dir/${size.fileName}').existsSync()) return dir;

    try {
      final externalBase = await ProjectService.externalModelsDir;
      final extDir = '$externalBase/whisper';
      if (File('$extDir/${size.fileName}').existsSync()) return extDir;
    } catch (_) {}

    return null;
  }

  static Future<bool> downloadWhisperModel(
    WhisperModelSize size, {
    void Function(double progress)? onProgress,
    void Function(String error)? onError,
  }) async {
    final dir = await _appSupportDir;
    final targetPath = '$dir/${size.fileName}';
    if (File(targetPath).existsSync()) return true;

    return _downloadFile(
      url: '$_whisperDownloadHost/${size.fileName}',
      targetPath: targetPath,
      onProgress: onProgress,
      onError: onError,
    );
  }

  static Future<void> deleteWhisperModel(WhisperModelSize size) async {
    final dir = await _appSupportDir;
    final file = File('$dir/${size.fileName}');
    if (file.existsSync()) file.deleteSync();
  }

  static Future<bool> _downloadFile({
    required String url,
    required String targetPath,
    void Function(double progress)? onProgress,
    void Function(String error)? onError,
  }) async {
    final tempPath = '$targetPath.part';
    final tempFile = File(tempPath);
    final targetFile = File(targetPath);

    final client = HttpClient();
    RandomAccessFile? raf;
    try {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close();

      if (response.statusCode != 200) {
        onError?.call('下载失败: HTTP ${response.statusCode}');
        return false;
      }

      final contentLength = response.contentLength;
      int received = 0;

      raf = tempFile.openSync(mode: FileMode.write);
      await for (final chunk in response) {
        raf.writeFromSync(chunk);
        received += chunk.length;
        if (contentLength > 0 && onProgress != null) {
          onProgress((received / contentLength).clamp(0.0, 1.0));
        }
      }
      await raf.close();
      raf = null;

      if (targetFile.existsSync()) targetFile.deleteSync();
      await tempFile.rename(targetPath);
      return true;
    } catch (e) {
      try {
        raf?.closeSync();
      } catch (_) {}
      if (tempFile.existsSync()) {
        tempFile.deleteSync();
      }
      onError?.call('下载失败: $e');
      return false;
    } finally {
      client.close();
    }
  }

  // ---- Transcription ----

  static Future<String?> transcribe({
    required String audioPath,
    required AsrEngine engine,
    required WhisperModelSize whisperSize,
    bool trimSilence = true,
    String? apiKey,
    String? apiEndpoint,
    String? apiModel,
  }) async {
    if (!File(audioPath).existsSync()) return null;

    String effectiveAudioPath = audioPath;
    String? trimmedTempPath;

    if (trimSilence) {
      try {
        final tempDir = await getTemporaryDirectory();
        trimmedTempPath =
            '${tempDir.path}/trimmed_${DateTime.now().microsecondsSinceEpoch}.wav';
        effectiveAudioPath = await WavTrimmer.trimSilence(
          inputPath: audioPath,
          outputPath: trimmedTempPath,
        );
      } catch (e) {
        debugPrint('WavTrimmer skipped: $e');
      }
    }

    try {
      String? rawText;
      switch (engine) {
        case AsrEngine.senseVoice:
          rawText = await _transcribeSenseVoice(effectiveAudioPath);
          break;
        case AsrEngine.whisperLocal:
          rawText = await _transcribeWhisperLocal(
            effectiveAudioPath,
            whisperSize,
          );
          break;
        case AsrEngine.api:
          final key = apiKey?.trim();
          final endpoint = apiEndpoint?.trim();
          if (key != null &&
              key.isNotEmpty &&
              endpoint != null &&
              endpoint.isNotEmpty) {
            rawText = await _transcribeViaApi(
              effectiveAudioPath,
              key,
              endpoint,
              model: apiModel?.trim().isNotEmpty == true
                  ? apiModel!.trim()
                  : 'whisper-1',
            );
          }
          break;
      }

      if (rawText == null) return null;
      final cleaned = cleanTranscript(rawText);
      return cleaned.isEmpty ? null : cleaned;
    } finally {
      if (trimmedTempPath != null && trimmedTempPath != audioPath) {
        final f = File(trimmedTempPath);
        if (f.existsSync()) {
          try {
            await f.delete();
          } catch (_) {}
        }
      }
    }
  }

  static Future<String?> _transcribeSenseVoice(String audioPath) async {
    final modelDir = await resolveSenseVoiceDir();
    if (modelDir == null) return null;

    final modelPath = '$modelDir/$senseVoiceModelFile';
    final tokensPath = '$modelDir/$senseVoiceTokensFile';

    try {
      // Run ONNX inference in a background isolate so UI stays smooth.
      final text = await Isolate.run(() {
        sherpa_onnx.initBindings();
        final config = sherpa_onnx.OfflineRecognizerConfig(
          model: sherpa_onnx.OfflineModelConfig(
            senseVoice: sherpa_onnx.OfflineSenseVoiceModelConfig(
              model: modelPath,
              language: 'zh',
              useInverseTextNormalization: true,
            ),
            tokens: tokensPath,
            numThreads: 2,
            debug: false,
            provider: 'cpu',
          ),
        );

        final recognizer = sherpa_onnx.OfflineRecognizer(config);
        try {
          final wave = sherpa_onnx.readWave(audioPath);
          final stream = recognizer.createStream();
          try {
            stream.acceptWaveform(
              samples: wave.samples,
              sampleRate: wave.sampleRate,
            );
            recognizer.decode(stream);
            final result = recognizer.getResult(stream);
            return result.text;
          } finally {
            stream.free();
          }
        } finally {
          recognizer.free();
        }
      });
      return text.trim();
    } catch (e) {
      debugPrint('SenseVoice transcription failed: $e');
      return null;
    }
  }

  static Future<String?> _transcribeWhisperLocal(
    String audioPath,
    WhisperModelSize size,
  ) async {
    final dir = await _resolveWhisperDir(size);
    if (dir == null) return null;

    final whisper = Whisper(
      model: size.toWhisperModel,
      modelDir: dir,
      downloadHost: _whisperDownloadHost,
    );

    try {
      final result = await whisper.transcribe(
        transcribeRequest: TranscribeRequest(
          audio: audioPath,
          language: 'zh',
          isNoTimestamps: true,
        ),
      );
      return result.text.trim();
    } catch (e) {
      debugPrint('Whisper local transcription failed: $e');
      return null;
    }
  }

  static Future<String?> _transcribeViaApi(
    String audioPath,
    String apiKey,
    String apiEndpoint, {
    required String model,
  }) async {
    final client = HttpClient();
    try {
      final file = File(audioPath);
      if (!file.existsSync()) return null;

      final uri = Uri.parse(apiEndpoint);
      final request = await client.postUrl(uri);
      final boundary =
          'video_annotator_${DateTime.now().microsecondsSinceEpoch}';
      final filename = file.uri.pathSegments.isNotEmpty
          ? file.uri.pathSegments.last
          : 'audio.wav';

      request.headers.set(
        HttpHeaders.contentTypeHeader,
        'multipart/form-data; boundary=$boundary',
      );
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');

      void writeField(String name, String value) {
        request.write('--$boundary\r\n');
        request.write(
          'Content-Disposition: form-data; name="$name"\r\n\r\n',
        );
        request.write(value);
        request.write('\r\n');
      }

      writeField('model', model);
      writeField('language', 'zh');
      writeField('prompt', defaultAdasPrompt);
      request.write('--$boundary\r\n');
      request.write(
        'Content-Disposition: form-data; name="file"; filename="$filename"\r\n',
      );
      request.write('Content-Type: audio/wav\r\n\r\n');
      await request.addStream(file.openRead());
      request.write('\r\n--$boundary--\r\n');

      final response = await request.close();
      final responseBody = await response.transform(utf8.decoder).join();

      if (response.statusCode == 200) {
        final json = jsonDecode(responseBody) as Map<String, dynamic>;
        return json['text'] as String?;
      }
      return null;
    } catch (e) {
      debugPrint('API transcription failed: $e');
      return null;
    } finally {
      client.close();
    }
  }

  /// Cleans common offline ASR hallucinations (e.g. repeated "(在那里)" loops
  /// from Whisper on cabin silence, SenseVoice emotion tags, extra whitespace).
  static String cleanTranscript(String input) {
    var text = input.trim();

    // Remove SenseVoice special tags like <|zh|><|NEUTRAL|><|Speech|><|woitn|>
    text = text.replaceAll(RegExp(r'<\|[^|>]+\|>'), '');

    // Remove repeated parenthetical hallucinations: (在那里)(在那里)...
    text = text.replaceAll(
      RegExp(r'(\([^)]{1,12}\)|（[^）]{1,12}）)\1+'),
      '',
    );

    // Collapse repeated identical short phrases (3+ times in a row)
    text = text.replaceAllMapped(
      RegExp(r'(.{2,8}?)\1{2,}'),
      (m) => m.group(1) ?? '',
    );

    // Normalize whitespace
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return text;
  }
}
