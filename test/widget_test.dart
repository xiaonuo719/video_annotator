import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:video_annotator/models/clip_segment.dart';
import 'package:video_annotator/models/project.dart';
import 'package:video_annotator/services/asr_service.dart';
import 'package:video_annotator/services/export_service.dart';
import 'package:video_annotator/services/wav_trimmer.dart';

/// Builds a synthetic 16-bit mono PCM WAV buffer with configurable
/// leading silence, active sine-wave burst, and trailing silence.
Uint8List _buildSyntheticWav({
  int sampleRate = 16000,
  double leadingSilenceSec = 1.5,
  double toneSec = 1.0,
  double trailingSilenceSec = 4.0,
  int amplitude = 12000,
  double freqHz = 440.0,
}) {
  final leadSamples = (sampleRate * leadingSilenceSec).round();
  final toneSamples = (sampleRate * toneSec).round();
  final trailSamples = (sampleRate * trailingSilenceSec).round();
  final totalSamples = leadSamples + toneSamples + trailSamples;
  final dataSize = totalSamples * 2;

  final out = Uint8List(44 + dataSize);
  final bd = ByteData.sublistView(out);

  // RIFF header
  out.setRange(0, 4, 'RIFF'.codeUnits);
  bd.setUint32(4, 36 + dataSize, Endian.little);
  out.setRange(8, 12, 'WAVE'.codeUnits);

  // fmt chunk
  out.setRange(12, 16, 'fmt '.codeUnits);
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little); // PCM
  bd.setUint16(22, 1, Endian.little); // mono
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate * 2, Endian.little); // byteRate
  bd.setUint16(32, 2, Endian.little); // blockAlign
  bd.setUint16(34, 16, Endian.little); // bitsPerSample

  // data chunk
  out.setRange(36, 40, 'data'.codeUnits);
  bd.setUint32(40, dataSize, Endian.little);

  // Fill active tone region
  for (var i = 0; i < toneSamples; i++) {
    final sample = (sin(2 * pi * freqHz * i / sampleRate) * amplitude).round();
    bd.setInt16(44 + (leadSamples + i) * 2, sample, Endian.little);
  }

  return out;
}

void main() {
  group('ClipSegment v1 + v2 JSON compatibility', () {
    test('parses legacy v1 JSON without markMs/rawRemark/needsTranscribe', () {
      final v1Json = <String, dynamic>{
        'id': 'clip-v1',
        'startMs': 30000,
        'endMs': 90000,
        'type': '亮点',
        'index': 1,
        'remark': '无保护左转丝滑',
        'wallClockTime': '2026-04-01T10:00:00.000',
        'audioPath': null,
      };

      final clip = ClipSegment.fromJson(v1Json);
      expect(clip.id, 'clip-v1');
      expect(clip.markMs, isNull);
      expect(clip.effectiveMarkMs, 60000); // midpoint fallback
      expect(clip.rawRemark, isNull);
      expect(clip.needsTranscribe, isFalse);
      expect(clip.markTimeStr, '00:01:00');
      expect(clip.durationStr, '60s');
    });

    test('roundtrips v2 JSON with all fields and copyWith clearRemark', () {
      final wall = DateTime(2026, 4, 1, 12, 30, 0);
      final original = ClipSegment(
        id: 'clip-v2',
        startMs: 95000,
        endMs: 155000,
        markMs: 125000,
        type: '接管',
        index: 2,
        remark: '施工雪糕桶压实线接管',
        rawRemark: '<|zh|>施工雪糕桶压实线接管',
        wallClockTime: wall,
        audioPath: '/tmp/recordings/clip-v2.wav',
        needsTranscribe: true,
      );

      final restored = ClipSegment.fromJson(original.toJson());
      expect(restored.id, original.id);
      expect(restored.markMs, 125000);
      expect(restored.effectiveMarkMs, 125000);
      expect(restored.rawRemark, original.rawRemark);
      expect(restored.audioPath, original.audioPath);
      expect(restored.needsTranscribe, isTrue);

      final cleared = restored.copyWith(clearRemark: true);
      expect(cleared.remark, isNull);
      expect(cleared.rawRemark, original.rawRemark);
    });

    test('formats timecodes and legacy TXT lines with offset clamping', () {
      expect(ClipSegment.msToTime(-5000), '00:00:00');
      expect(ClipSegment.msToShortTime(65000), '01:05');
      expect(ClipSegment.msToShortTime(3665000), '01:01:05');

      final clip = ClipSegment(
        id: 'c1',
        startMs: 5000,
        endMs: 35000,
        markMs: 15000,
        type: '不足',
        index: 1,
        remark: '幽灵刹车',
        wallClockTime: DateTime(2026, 4, 1),
      );
      expect(clip.toTxtLine(), '00:00:05,00:00:35,不足 #1 — 幽灵刹车');
      expect(clip.toTxtLine(offsetMs: -10000), '00:00:00,00:00:25,不足 #1 — 幽灵刹车');
    });
  });

  group('Project v1 + v2 JSON compatibility', () {
    test('parses legacy v1 Project JSON with sensible defaults', () {
      final v1ProjectJson = <String, dynamic>{
        'name': '20260301_090000',
        'createdAt': '2026-03-01T09:00:00.000',
        'updatedAt': '2026-03-01T09:30:00.000',
        'clips': [
          {
            'id': 'c1',
            'startMs': 0,
            'endMs': 60000,
            'type': '接管',
            'index': 1,
            'remark': '路口接管',
            'wallClockTime': '2026-03-01T09:01:00.000',
            'audioPath': null,
          },
        ],
      };

      final project = Project.fromJson(v1ProjectJson);
      expect(project.version, 1);
      expect(project.name, '20260301_090000');
      expect(project.vehicleName, '');
      expect(project.routeType, '城区');
      expect(project.videoTag, 'A');
      expect(project.timeOffsetMs, 0);
      expect(project.clips.length, 1);
      expect(project.displayTitle, '城区 (视频 A)');
    });

    test('roundtrips v2 Project JSON with ADAS metadata', () {
      final project = Project(
        name: '20260401_140000',
        vehicleName: '东风日产 NX7',
        routeType: '跨城',
        videoTag: 'B',
        timeOffsetMs: -2500,
        createdAt: DateTime(2026, 4, 1, 14, 0),
        updatedAt: DateTime(2026, 4, 1, 15, 0),
        clips: [],
      );

      final restored = Project.fromJson(project.toJson());
      expect(restored.version, 2);
      expect(restored.vehicleName, '东风日产 NX7');
      expect(restored.routeType, '跨城');
      expect(restored.videoTag, 'B');
      expect(restored.timeOffsetMs, -2500);
      expect(restored.displayTitle, '东风日产 NX7 · 跨城 (视频 B)');
    });
  });

  group('WavTrimmer', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('wav_trimmer_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('trims leading and trailing silence from 16kHz PCM WAV', () async {
      final inputPath = '${tempDir.path}/input.wav';
      final outputPath = '${tempDir.path}/trimmed.wav';

      // 1.5s silence + 1.0s active tone + 4.0s trailing silence = 6.5s total
      final rawBytes = _buildSyntheticWav(
        leadingSilenceSec: 1.5,
        toneSec: 1.0,
        trailingSilenceSec: 4.0,
      );
      await File(inputPath).writeAsBytes(rawBytes, flush: true);

      final resultPath = await WavTrimmer.trimSilence(
        inputPath: inputPath,
        outputPath: outputPath,
      );

      expect(resultPath, outputPath);
      final trimmedBytes = await File(outputPath).readAsBytes();
      expect(String.fromCharCodes(trimmedBytes.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(trimmedBytes.sublist(8, 12)), 'WAVE');
      // 1.0s tone + 0.5s padding (~1.5s) should be much smaller than 6.5s
      expect(trimmedBytes.length, lessThan(rawBytes.length ~/ 2));
      // Must retain at least the 1.0s active speech burst (32000 bytes + header)
      expect(trimmedBytes.length, greaterThan(44 + 16000 * 2));
    });

    test('returns original path when audio is pure silence', () async {
      final inputPath = '${tempDir.path}/silent.wav';
      final outputPath = '${tempDir.path}/silent_out.wav';

      final silentBytes = _buildSyntheticWav(
        leadingSilenceSec: 2.0,
        toneSec: 0.0,
        trailingSilenceSec: 2.0,
      );
      await File(inputPath).writeAsBytes(silentBytes, flush: true);

      final resultPath = await WavTrimmer.trimSilence(
        inputPath: inputPath,
        outputPath: outputPath,
      );

      expect(resultPath, inputPath);
      expect(await File(outputPath).exists(), isFalse);
    });

    test('falls back safely on missing or invalid WAV files', () async {
      final missingPath = '${tempDir.path}/does_not_exist.wav';
      final outPath = '${tempDir.path}/out.wav';
      expect(
        await WavTrimmer.trimSilence(
          inputPath: missingPath,
          outputPath: outPath,
        ),
        missingPath,
      );

      final badPath = '${tempDir.path}/not_a_wav.wav';
      await File(badPath).writeAsString('not valid riff wave data');
      expect(
        await WavTrimmer.trimSilence(
          inputPath: badPath,
          outputPath: outPath,
        ),
        badPath,
      );
    });
  });

  group('AsrService.cleanTranscript', () {
    test('strips SenseVoice special tags', () {
      const raw = '<|zh|><|NEUTRAL|><|Speech|><|woitn|>前方施工路段主动绕行';
      expect(AsrService.cleanTranscript(raw), '前方施工路段主动绕行');
    });

    test('removes repeated parenthetical Whisper hallucinations', () {
      const raw = '右转压实线 (在那里)(在那里)(在那里)（笑声）（笑声）';
      expect(AsrService.cleanTranscript(raw), '右转压实线');
    });

    test('collapses 3+ repeated short phrases', () {
      const raw = '幽灵刹车幽灵刹车幽灵刹车 路口汇入';
      expect(AsrService.cleanTranscript(raw), '幽灵刹车 路口汇入');
    });

    test('returns empty string for pure hallucination/tag input', () {
      const raw = '<|zh|><|NOSPEECH|> (在那里)(在那里)   ';
      expect(AsrService.cleanTranscript(raw), isEmpty);
    });
  });

  group('ExportService', () {
    late Project sampleProject;

    setUp(() {
      sampleProject = Project(
        name: '20260401_100000',
        vehicleName: '东风日产 NX7',
        routeType: '城区',
        videoTag: 'A',
        timeOffsetMs: 1000,
        createdAt: DateTime(2026, 4, 1, 10, 0),
        updatedAt: DateTime(2026, 4, 1, 10, 30),
        clips: [
          // Intentionally unsorted to verify chronological sorting
          ClipSegment(
            id: 'c2',
            startMs: 90000,
            endMs: 150000,
            markMs: 120000,
            type: '亮点',
            index: 1,
            remark: '窄路会车博弈丝滑',
            wallClockTime: DateTime(2026, 4, 1, 10, 2),
          ),
          ClipSegment(
            id: 'c1',
            startMs: 30000,
            endMs: 90000,
            markMs: 60000,
            type: '接管',
            index: 1,
            remark: '施工区"雪糕桶"\n压实线',
            wallClockTime: DateTime(2026, 4, 1, 10, 1),
          ),
          ClipSegment(
            id: 'c3',
            startMs: 150000,
            endMs: 210000,
            markMs: 180000,
            type: '不足',
            index: 1,
            remark: '龟速行驶',
            wallClockTime: DateTime(2026, 4, 1, 10, 3),
          ),
        ],
      );
    });

    test('generateMarkdown produces ADAS summary and sorted timeline index', () {
      final md = ExportService.generateMarkdown(sampleProject);

      expect(md, contains('# 智驾实测记录：东风日产 NX7（城区）'));
      expect(md, contains('- **对应视频**：视频 A'));
      expect(md, contains('- **时间轴偏移校准**：+1.0s'));
      expect(md, contains('共 3 条（接管 1 次 / 亮点 1 次 / 不足 1 次）'));
      expect(md, contains('视频 A\n01:01, [接管 #1]'));
      expect(md, contains('02:01, [亮点 #1] 窄路会车博弈丝滑'));
      expect(md, contains('03:01, [不足 #1] 龟速行驶'));
      expect(md, contains('## 城区路线接管情况（共 1 次）'));
      expect(md, contains('## 亮点情况（共 1 次）'));
      expect(md, contains('## 其他和不足（共 1 次）'));
    });

    test('generateResolveCsv outputs 60fps SMPTE markers with escaped notes', () {
      final csv = ExportService.generateResolveCsv(sampleProject);
      final lines = csv.trim().split('\n');

      expect(lines.length, 4);
      expect(lines[0], 'Record In,Record Out,Color,Name,Notes,Video');
      expect(
        lines[1],
        '00:01:01:00,00:01:01:01,Red,"接管 #1","施工区""雪糕桶"" 压实线","视频 A"',
      );
      expect(
        lines[2],
        '00:02:01:00,00:02:01:01,Green,"亮点 #1","窄路会车博弈丝滑","视频 A"',
      );
      expect(
        lines[3],
        '00:03:01:00,00:03:01:01,Blue,"不足 #1","龟速行驶","视频 A"',
      );
    });

    test('generateJson outputs valid JSON roundtrippable to Project', () {
      final jsonStr = ExportService.generateJson(sampleProject);
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      final restored = Project.fromJson(decoded);

      expect(restored.vehicleName, '东风日产 NX7');
      expect(restored.clips.length, 3);
      expect(restored.timeOffsetMs, 1000);
    });

    test('generateLegacyTxt outputs sorted video-cutter lines with offset', () {
      final txt = ExportService.generateLegacyTxt(sampleProject);
      final lines = txt.split('\n');

      expect(lines.length, 3);
      expect(lines[0], startsWith('00:00:31,00:01:31,接管 #1 — '));
      expect(lines[1], '00:01:31,00:02:31,亮点 #1 — 窄路会车博弈丝滑');
      expect(lines[2], '00:02:31,00:03:31,不足 #1 — 龟速行驶');
    });
  });
}
