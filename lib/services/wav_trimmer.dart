import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Lightweight pure-Dart silence trimmer for 16-bit mono PCM WAV files.
///
/// Removes trailing/leading cabin wind/road noise after the speaker finishes
/// talking within the fixed 10-second recording window, drastically reducing
/// ASR hallucinations (e.g. repeated "(在那里)" in Whisper) without altering
/// the original saved recording.
class WavTrimmer {
  /// Trims leading and trailing low-energy frames from [inputPath] and writes
  /// the trimmed WAV to [outputPath].
  ///
  /// Returns [outputPath] on success, or [inputPath] if the file cannot be
  /// parsed as 16-bit PCM WAV or is too short to trim safely.
  static Future<String> trimSilence({
    required String inputPath,
    required String outputPath,
    int frameMs = 20,
    int padMs = 250,
    double relativeThreshold = 0.12,
    double minRmsFloor = 300.0,
  }) async {
    try {
      final inputFile = File(inputPath);
      if (!await inputFile.exists()) return inputPath;

      final bytes = await inputFile.readAsBytes();
      final parsed = _parseWav(bytes);
      if (parsed == null) return inputPath;

      final sampleRate = parsed.sampleRate;
      final numChannels = parsed.numChannels;
      final bitsPerSample = parsed.bitsPerSample;
      if (bitsPerSample != 16 || numChannels != 1 || sampleRate <= 0) {
        return inputPath;
      }

      final pcmBytes = parsed.pcmData;
      final totalSamples = pcmBytes.length ~/ 2;
      final samplesPerFrame = (sampleRate * frameMs) ~/ 1000;
      if (samplesPerFrame <= 0 || totalSamples < samplesPerFrame * 5) {
        return inputPath;
      }

      final bd = ByteData.sublistView(pcmBytes);
      final frameCount = totalSamples ~/ samplesPerFrame;
      final rmsValues = List<double>.filled(frameCount, 0.0);
      double peakRms = 0.0;

      for (var f = 0; f < frameCount; f++) {
        double sumSq = 0.0;
        final startSample = f * samplesPerFrame;
        for (var s = 0; s < samplesPerFrame; s++) {
          final sample = bd.getInt16((startSample + s) * 2, Endian.little);
          sumSq += sample * sample;
        }
        final rms = sqrt(sumSq / samplesPerFrame);
        rmsValues[f] = rms;
        if (rms > peakRms) peakRms = rms;
      }

      // If audio is almost pure silence, keep original so ASR decides.
      if (peakRms < minRmsFloor) return inputPath;

      // Adaptive threshold: max(noiseFloor * 1.8, peakRms * relativeThreshold, minRmsFloor)
      final sortedRms = List<double>.from(rmsValues)..sort();
      final noiseFloor = sortedRms[(frameCount * 0.2).floor()];
      final threshold = max(
        minRmsFloor,
        max(noiseFloor * 1.8, peakRms * relativeThreshold),
      );

      int firstActive = -1;
      int lastActive = -1;
      for (var f = 0; f < frameCount; f++) {
        if (rmsValues[f] >= threshold) {
          if (firstActive == -1) firstActive = f;
          lastActive = f;
        }
      }

      if (firstActive == -1 || lastActive == -1) return inputPath;

      final padFrames = (padMs / frameMs).ceil();
      final startFrame = max(0, firstActive - padFrames);
      final endFrame = min(frameCount - 1, lastActive + padFrames);

      // Only write a trimmed file if we actually cut at least 0.4s total.
      final trimmedFrames = endFrame - startFrame + 1;
      if (frameCount - trimmedFrames < (400 ~/ frameMs)) {
        return inputPath;
      }

      final startByte = startFrame * samplesPerFrame * 2;
      final endByte = min(pcmBytes.length, (endFrame + 1) * samplesPerFrame * 2);
      final trimmedPcm = Uint8List.sublistView(pcmBytes, startByte, endByte);

      final wavBytes = _encodeWav(
        trimmedPcm,
        sampleRate: sampleRate,
        numChannels: numChannels,
        bitsPerSample: bitsPerSample,
      );
      await File(outputPath).writeAsBytes(wavBytes, flush: true);
      return outputPath;
    } catch (_) {
      return inputPath;
    }
  }

  static _ParsedWav? _parseWav(Uint8List bytes) {
    if (bytes.length < 44) return null;
    if (String.fromCharCodes(bytes.sublist(0, 4)) != 'RIFF' ||
        String.fromCharCodes(bytes.sublist(8, 12)) != 'WAVE') {
      return null;
    }

    final bd = ByteData.sublistView(bytes);
    int offset = 12;
    int? sampleRate;
    int? numChannels;
    int? bitsPerSample;
    Uint8List? pcmData;

    while (offset + 8 <= bytes.length) {
      final chunkId = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final chunkSize = bd.getUint32(offset + 4, Endian.little);
      final dataStart = offset + 8;
      final dataEnd = min(bytes.length, dataStart + chunkSize);

      if (chunkId == 'fmt ' && chunkSize >= 16 && dataEnd - dataStart >= 16) {
        final audioFormat = bd.getUint16(dataStart, Endian.little);
        if (audioFormat != 1) return null; // Only PCM supported
        numChannels = bd.getUint16(dataStart + 2, Endian.little);
        sampleRate = bd.getUint32(dataStart + 4, Endian.little);
        bitsPerSample = bd.getUint16(dataStart + 14, Endian.little);
      } else if (chunkId == 'data') {
        pcmData = Uint8List.sublistView(bytes, dataStart, dataEnd);
        break;
      }

      // Chunks are word-aligned (even byte boundary).
      offset = dataStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
    }

    if (sampleRate == null ||
        numChannels == null ||
        bitsPerSample == null ||
        pcmData == null) {
      return null;
    }

    return _ParsedWav(
      sampleRate: sampleRate,
      numChannels: numChannels,
      bitsPerSample: bitsPerSample,
      pcmData: pcmData,
    );
  }

  static Uint8List _encodeWav(
    Uint8List pcmData, {
    required int sampleRate,
    required int numChannels,
    required int bitsPerSample,
  }) {
    final byteRate = sampleRate * numChannels * (bitsPerSample ~/ 8);
    final blockAlign = numChannels * (bitsPerSample ~/ 8);
    final dataSize = pcmData.length;
    final header = ByteData(44);

    // RIFF header
    header.setUint8(0, 0x52); // R
    header.setUint8(1, 0x49); // I
    header.setUint8(2, 0x46); // F
    header.setUint8(3, 0x46); // F
    header.setUint32(4, 36 + dataSize, Endian.little);
    header.setUint8(8, 0x57); // W
    header.setUint8(9, 0x41); // A
    header.setUint8(10, 0x56); // V
    header.setUint8(11, 0x45); // E

    // fmt chunk
    header.setUint8(12, 0x66); // f
    header.setUint8(13, 0x6D); // m
    header.setUint8(14, 0x74); // t
    header.setUint8(15, 0x20); // ' '
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little); // PCM
    header.setUint16(22, numChannels, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, blockAlign, Endian.little);
    header.setUint16(34, bitsPerSample, Endian.little);

    // data chunk
    header.setUint8(36, 0x64); // d
    header.setUint8(37, 0x61); // a
    header.setUint8(38, 0x74); // t
    header.setUint8(39, 0x61); // a
    header.setUint32(40, dataSize, Endian.little);

    final out = Uint8List(44 + dataSize);
    out.setRange(0, 44, header.buffer.asUint8List());
    out.setRange(44, 44 + dataSize, pcmData);
    return out;
  }
}

class _ParsedWav {
  final int sampleRate;
  final int numChannels;
  final int bitsPerSample;
  final Uint8List pcmData;

  _ParsedWav({
    required this.sampleRate,
    required this.numChannels,
    required this.bitsPerSample,
    required this.pcmData,
  });
}
