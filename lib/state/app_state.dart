import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../models/clip_segment.dart';
import '../models/project.dart';
import '../services/asr_service.dart';
import '../services/export_service.dart';
import '../services/project_service.dart';

const _volumeChannel = MethodChannel('video_annotator/volume_buttons');

// SharedPreferences keys
const _prefWindowSeconds = 'window_seconds';
const _prefRecordDurationSeconds = 'record_duration_seconds';
const _prefAsrEngine = 'asr_engine';
const _prefModelSize = 'model_size';
const _prefUseApiMode = 'use_api_mode'; // legacy migration
const _prefApiKey = 'api_key';
const _prefApiEndpoint = 'api_endpoint';
const _prefApiModel = 'api_model';
const _prefTrimSilence = 'trim_silence';
const _prefAlwaysRecordAudio = 'always_record_audio';
const _prefLastVehicleName = 'last_vehicle_name';

class AppState extends ChangeNotifier {
  bool _isRunning = false;
  int _elapsedMs = 0;
  int _takeoverCount = 0;
  int _highlightCount = 0;
  int _issueCount = 0;
  int _windowSeconds = 30;
  int _recordDurationSeconds = 10;
  final List<ClipSegment> _clips = [];
  Timer? _timer;

  // Recording state
  bool _isRecording = false;
  int _recordingSecondsLeft = 10;
  String? _recordingType; // '接管' | '亮点' | '不足'
  final AudioRecorder _recorder = AudioRecorder();
  Timer? _recordingTimer;
  String? _recordingPath;
  String? _recordingId;
  int _recordingStartMs = 0;

  // ASR & Model state
  AsrEngine _asrEngine = AsrEngine.senseVoice;
  WhisperModelSize _selectedModelSize = WhisperModelSize.base;
  bool _isSenseVoiceDownloaded = false;
  bool _isWhisperModelDownloaded = false;
  bool _isDownloading = false;
  double _downloadProgress = 0;
  String? _lastDownloadError;
  bool _trimSilence = true;
  bool _alwaysRecordAudio = true; // Save WAV even without local model (for PC sync)

  // API mode (optional)
  String? _apiKey;
  String? _apiEndpoint;
  String? _apiModel;

  // Project state & metadata
  String? _currentProjectPath;
  DateTime? _projectCreatedAt;
  String _vehicleName = '';
  String _routeType = '城区';
  String _videoTag = 'A';
  int _timeOffsetMs = 0;
  bool _isDirty = false;

  // Transcription state
  String? _transcribingClipId;
  bool _isBatchTranscribing = false;

  // Navigation state
  int _selectedIndex = 0;

  // ---- Getters ----
  bool get isRunning => _isRunning;
  int get elapsedMs => _elapsedMs;
  int get windowSeconds => _windowSeconds;
  int get recordDurationSeconds => _recordDurationSeconds;
  List<ClipSegment> get clips => List.unmodifiable(_clips);
  bool get isRecording => _isRecording;
  int get recordingSecondsLeft => _recordingSecondsLeft;
  String? get recordingType => _recordingType;

  AsrEngine get asrEngine => _asrEngine;
  WhisperModelSize get selectedModelSize => _selectedModelSize;
  bool get isSenseVoiceDownloaded => _isSenseVoiceDownloaded;
  bool get isWhisperModelDownloaded => _isWhisperModelDownloaded;
  bool get isDownloading => _isDownloading;
  double get downloadProgress => _downloadProgress;
  String? get lastDownloadError => _lastDownloadError;
  bool get trimSilence => _trimSilence;
  bool get alwaysRecordAudio => _alwaysRecordAudio;

  String? get apiKey => _apiKey;
  String? get apiEndpoint => _apiEndpoint;
  String? get apiModel => _apiModel;
  bool get isApiConfigured =>
      (_apiKey?.trim().isNotEmpty ?? false) &&
      (_apiEndpoint?.trim().isNotEmpty ?? false);

  bool get isCurrentAsrReady {
    switch (_asrEngine) {
      case AsrEngine.senseVoice:
        return _isSenseVoiceDownloaded;
      case AsrEngine.whisperLocal:
        return _isWhisperModelDownloaded;
      case AsrEngine.api:
        return isApiConfigured;
    }
  }

  String? get currentProjectPath => _currentProjectPath;
  String get vehicleName => _vehicleName;
  String get routeType => _routeType;
  String get videoTag => _videoTag;
  int get timeOffsetMs => _timeOffsetMs;
  bool get isDirty => _isDirty;
  int get selectedIndex => _selectedIndex;
  String? get transcribingClipId => _transcribingClipId;
  bool get isBatchTranscribing => _isBatchTranscribing;

  String get formattedTime => ClipSegment.msToTime(_elapsedMs);

  String get projectName {
    if (_currentProjectPath == null) return '未命名项目';
    return ProjectService.projectIdFromPath(_currentProjectPath!);
  }

  Project get currentProject => Project(
        name: projectName,
        vehicleName: _vehicleName,
        routeType: _routeType,
        videoTag: _videoTag,
        timeOffsetMs: _timeOffsetMs,
        createdAt: _projectCreatedAt ?? DateTime.now(),
        updatedAt: DateTime.now(),
        clips: List<ClipSegment>.from(_clips),
      );

  void setSelectedIndex(int index) {
    _selectedIndex = index;
    notifyListeners();
  }

  Future<void> checkModelStatus() async {
    _isSenseVoiceDownloaded = await AsrService.isSenseVoiceDownloaded();
    _isWhisperModelDownloaded =
        await AsrService.isWhisperModelDownloaded(_selectedModelSize);
    await ensureStoragePermission();
    notifyListeners();
  }

  // ---- Settings persistence ----

  Future<void> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    _windowSeconds = prefs.getInt(_prefWindowSeconds) ?? 30;
    _recordDurationSeconds =
        (prefs.getInt(_prefRecordDurationSeconds) ?? 10).clamp(5, 20);
    final modelIndex =
        prefs.getInt(_prefModelSize) ?? WhisperModelSize.base.index;
    _selectedModelSize = WhisperModelSize.values[
        modelIndex.clamp(0, WhisperModelSize.values.length - 1)];

    final savedEngineIdx = prefs.getInt(_prefAsrEngine);
    if (savedEngineIdx != null) {
      _asrEngine = AsrEngine
          .values[savedEngineIdx.clamp(0, AsrEngine.values.length - 1)];
    } else {
      // Migrate from v1 use_api_mode preference
      final legacyApi = prefs.getBool(_prefUseApiMode) ?? false;
      _asrEngine = legacyApi ? AsrEngine.api : AsrEngine.senseVoice;
    }

    _apiKey = prefs.getString(_prefApiKey);
    _apiEndpoint = prefs.getString(_prefApiEndpoint);
    _apiModel = prefs.getString(_prefApiModel);
    _trimSilence = prefs.getBool(_prefTrimSilence) ?? true;
    _alwaysRecordAudio = prefs.getBool(_prefAlwaysRecordAudio) ?? true;
    _vehicleName = prefs.getString(_prefLastVehicleName) ?? '';
    notifyListeners();
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_prefWindowSeconds, _windowSeconds);
    await prefs.setInt(_prefRecordDurationSeconds, _recordDurationSeconds);
    await prefs.setInt(_prefAsrEngine, _asrEngine.index);
    await prefs.setInt(_prefModelSize, _selectedModelSize.index);
    await prefs.setBool(_prefTrimSilence, _trimSilence);
    await prefs.setBool(_prefAlwaysRecordAudio, _alwaysRecordAudio);
    await prefs.setString(_prefLastVehicleName, _vehicleName);

    if (_apiKey != null) {
      await prefs.setString(_prefApiKey, _apiKey!);
    } else {
      await prefs.remove(_prefApiKey);
    }
    if (_apiEndpoint != null) {
      await prefs.setString(_prefApiEndpoint, _apiEndpoint!);
    } else {
      await prefs.remove(_prefApiEndpoint);
    }
    if (_apiModel != null) {
      await prefs.setString(_prefApiModel, _apiModel!);
    } else {
      await prefs.remove(_prefApiModel);
    }
  }

  void setupVolumeButtons() {
    _volumeChannel.setMethodCallHandler((call) async {
      // Ignore volume events when session is not active or recording is active.
      if (!_isRunning || _isRecording) return;
      switch (call.method) {
        case 'volumeUp':
          onMarkButtonPressed('亮点');
          break;
        case 'volumeDown':
          onMarkButtonPressed('不足');
          break;
      }
    });
  }

  // ---- Model management ----

  Future<void> downloadSenseVoice() async {
    if (_isDownloading || _isSenseVoiceDownloaded) return;
    _isDownloading = true;
    _downloadProgress = 0;
    _lastDownloadError = null;
    notifyListeners();

    try {
      final ok = await AsrService.downloadSenseVoice(
        onProgress: (p) {
          _downloadProgress = p;
          notifyListeners();
        },
        onError: (err) {
          _lastDownloadError = err;
        },
      );
      _isSenseVoiceDownloaded = ok && await AsrService.isSenseVoiceDownloaded();
    } finally {
      _isDownloading = false;
      notifyListeners();
    }
  }

  Future<void> deleteSenseVoice() async {
    await AsrService.deleteSenseVoice();
    _isSenseVoiceDownloaded = await AsrService.isSenseVoiceDownloaded();
    notifyListeners();
  }

  Future<void> downloadWhisperModel() async {
    if (_isDownloading || _isWhisperModelDownloaded) return;
    _isDownloading = true;
    _downloadProgress = 0;
    _lastDownloadError = null;
    notifyListeners();

    try {
      final ok = await AsrService.downloadWhisperModel(
        _selectedModelSize,
        onProgress: (p) {
          _downloadProgress = p;
          notifyListeners();
        },
        onError: (err) {
          _lastDownloadError = err;
        },
      );
      _isWhisperModelDownloaded =
          ok && await AsrService.isWhisperModelDownloaded(_selectedModelSize);
    } finally {
      _isDownloading = false;
      notifyListeners();
    }
  }

  Future<void> deleteWhisperModel() async {
    await AsrService.deleteWhisperModel(_selectedModelSize);
    _isWhisperModelDownloaded =
        await AsrService.isWhisperModelDownloaded(_selectedModelSize);
    notifyListeners();
  }

  void setAsrEngine(AsrEngine engine) {
    if (_asrEngine == engine) return;
    _asrEngine = engine;
    _saveSettings();
    checkModelStatus();
  }

  void setSelectedModelSize(WhisperModelSize size) {
    if (_selectedModelSize == size) return;
    _selectedModelSize = size;
    _saveSettings();
    checkModelStatus();
  }

  void setTrimSilence(bool value) {
    _trimSilence = value;
    _saveSettings();
    notifyListeners();
  }

  void setAlwaysRecordAudio(bool value) {
    _alwaysRecordAudio = value;
    _saveSettings();
    notifyListeners();
  }

  void setApiKey(String? value) {
    _apiKey = value?.trim();
    _saveSettings();
    notifyListeners();
  }

  void setApiEndpoint(String? value) {
    _apiEndpoint = value?.trim();
    _saveSettings();
    notifyListeners();
  }

  void setApiModel(String? value) {
    _apiModel = value?.trim();
    _saveSettings();
    notifyListeners();
  }

  void setWindowSeconds(int seconds) {
    _windowSeconds = seconds.clamp(5, 120);
    _saveSettings();
    notifyListeners();
  }

  void setRecordDurationSeconds(int seconds) {
    _recordDurationSeconds = seconds.clamp(5, 20);
    _saveSettings();
    notifyListeners();
  }

  void updateProjectMetadata({
    String? vehicleName,
    String? routeType,
    String? videoTag,
    int? timeOffsetMs,
  }) {
    if (vehicleName != null) _vehicleName = vehicleName.trim();
    if (routeType != null) _routeType = routeType.trim();
    if (videoTag != null && videoTag.trim().isNotEmpty) {
      _videoTag = videoTag.trim();
    }
    if (timeOffsetMs != null) _timeOffsetMs = timeOffsetMs;
    _isDirty = true;
    _saveSettings();
    notifyListeners();
    if (_currentProjectPath != null) {
      _autoSaveProject();
    }
  }

  // ---- Permissions ----

  Future<bool> requestMicrophonePermission() async {
    final status = await Permission.microphone.request();
    return status.isGranted;
  }

  Future<bool> requestStoragePermission() async {
    if (!Platform.isAndroid) return true;
    final manageStatus = await Permission.manageExternalStorage.status;
    if (manageStatus.isGranted) return true;
    final storageStatus = await Permission.storage.status;
    if (storageStatus.isGranted) return true;
    final storageResult = await Permission.storage.request();
    if (storageResult.isGranted) return true;
    final manageResult = await Permission.manageExternalStorage.request();
    return manageResult.isGranted;
  }

  Future<void> ensureStoragePermission() async {
    if (!Platform.isAndroid) return;
    await requestStoragePermission();
  }

  // ---- Timer controls ----

  Future<void> start() async {
    if (_isRunning) return;

    if (_currentProjectPath == null) {
      await newProject();
    }

    _isRunning = true;
    WakelockPlus.enable();
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      _elapsedMs += 100;
      notifyListeners();
    });
    notifyListeners();
  }

  Future<void> stop() async {
    if (!_isRunning) return;
    _isRunning = false;
    WakelockPlus.disable();
    _timer?.cancel();
    _timer = null;

    if (_currentProjectPath != null && _clips.isNotEmpty) {
      await _autoSaveProject();
    }

    notifyListeners();
  }

  void toggle() {
    if (_isRunning) {
      stop();
    } else {
      start();
    }
  }

  // ---- Marking & 10s auto-stop recording ----

  int _nextIndexForType(String type) {
    if (type == '接管') {
      _takeoverCount++;
      return _takeoverCount;
    } else if (type == '亮点') {
      _highlightCount++;
      return _highlightCount;
    } else {
      _issueCount++;
      return _issueCount;
    }
  }

  void _recalculateCounts() {
    int maxFor(String type) {
      int maxIdx = 0;
      for (final c in _clips) {
        if (c.type == type && c.index > maxIdx) maxIdx = c.index;
      }
      return maxIdx;
    }

    _takeoverCount = maxFor('接管');
    _highlightCount = maxFor('亮点');
    _issueCount = maxFor('不足');
  }

  Future<void> onMarkButtonPressed(String type) async {
    if (_isRecording) return;

    // Ensure a project exists so WAV recordings are always saved properly.
    if (_currentProjectPath == null) {
      await newProject();
    }

    HapticFeedback.mediumImpact();

    _recordingType = type;
    _recordingSecondsLeft = _recordDurationSeconds;
    _recordingId = ProjectService.generateClipId();
    _recordingStartMs = _elapsedMs;

    final shouldRecord = isCurrentAsrReady || _alwaysRecordAudio;
    if (!shouldRecord) {
      _addClipImmediate(type);
      return;
    }

    final hasPermission = await requestMicrophonePermission();
    if (!hasPermission) {
      _addClipImmediate(type);
      return;
    }

    _isRecording = true;
    notifyListeners();

    final dir = await getTemporaryDirectory();
    _recordingPath =
        '${dir.path}/recording_${DateTime.now().millisecondsSinceEpoch}.wav';

    try {
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
        ),
        path: _recordingPath!,
      );
    } catch (e) {
      debugPrint('AudioRecorder.start failed: $e');
      _isRecording = false;
      notifyListeners();
      _addClipImmediate(type);
      return;
    }

    _recordingTimer?.cancel();
    _recordingTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      _recordingSecondsLeft--;
      notifyListeners();
      if (_recordingSecondsLeft <= 0) {
        t.cancel();
        _recordingTimer = null;
        _stopRecordingAndTranscribe();
      }
    });
  }

  void _addClipImmediate(String type) {
    final clipId = _recordingId ?? ProjectService.generateClipId();
    final wallClock = DateTime.now();
    final elapsed = _recordingStartMs;

    final start = (elapsed - _windowSeconds * 1000).clamp(0, elapsed);
    final end = elapsed + _windowSeconds * 1000;

    final clip = ClipSegment(
      id: clipId,
      startMs: start,
      endMs: end,
      markMs: elapsed,
      type: type,
      index: _nextIndexForType(type),
      wallClockTime: wallClock,
      audioPath: null,
    );
    _clips.add(clip);
    _isDirty = true;
    _recordingId = null;
    _recordingType = null;
    notifyListeners();

    if (_currentProjectPath != null) {
      _autoSaveProject();
    }
  }

  void cancelRecording() {
    if (!_isRecording) return;
    _recordingTimer?.cancel();
    _recordingTimer = null;
    _recorder.cancel();
    _isRecording = false;
    _recordingType = null;
    _recordingSecondsLeft = _recordDurationSeconds;
    _recordingId = null;
    notifyListeners();
  }

  Future<void> _stopRecordingAndTranscribe() async {
    if (!_isRecording || _recordingPath == null || _recordingId == null) return;

    _recordingTimer?.cancel();
    _recordingTimer = null;
    HapticFeedback.lightImpact();

    final path = _recordingPath!;
    final type = _recordingType!;
    final elapsed = _recordingStartMs;
    final clipId = _recordingId!;
    final wallClock = DateTime.now();

    _isRecording = false;
    _recordingType = null;
    _recordingSecondsLeft = _recordDurationSeconds;
    _recordingId = null;
    notifyListeners();

    try {
      await _recorder.stop();
    } catch (e) {
      debugPrint('AudioRecorder.stop failed: $e');
    }

    String? audioPath;
    final tempFile = File(path);
    if (_currentProjectPath != null && await tempFile.exists()) {
      try {
        final recordingsDir = await ProjectService.getRecordingsDir(
          _currentProjectPath!,
        );
        audioPath = '$recordingsDir/$clipId.wav';
        await tempFile.copy(audioPath);
        await tempFile.delete();
      } catch (e) {
        debugPrint('Failed to persist recording: $e');
        audioPath = path;
      }
    }

    final start = (elapsed - _windowSeconds * 1000).clamp(0, elapsed);
    final end = elapsed + _windowSeconds * 1000;

    final clip = ClipSegment(
      id: clipId,
      startMs: start,
      endMs: end,
      markMs: elapsed,
      type: type,
      index: _nextIndexForType(type),
      wallClockTime: wallClock,
      audioPath: audioPath,
      needsTranscribe: !isCurrentAsrReady,
    );
    _clips.add(clip);
    _isDirty = true;
    notifyListeners();

    if (_currentProjectPath != null) {
      await _autoSaveProject();
    }

    if (isCurrentAsrReady && audioPath != null) {
      await retranscribeClip(clipId);
    }
  }

  // ---- Clip editing & re-transcription ----

  Future<void> retranscribeClip(String clipId) async {
    final idx = _clips.indexWhere((c) => c.id == clipId);
    if (idx == -1) return;
    final clip = _clips[idx];
    if (clip.audioPath == null || !File(clip.audioPath!).existsSync()) return;

    _transcribingClipId = clipId;
    notifyListeners();

    String? remark;
    try {
      remark = await AsrService.transcribe(
        audioPath: clip.audioPath!,
        engine: _asrEngine,
        whisperSize: _selectedModelSize,
        trimSilence: _trimSilence,
        apiKey: _asrEngine == AsrEngine.api ? _apiKey : null,
        apiEndpoint: _asrEngine == AsrEngine.api ? _apiEndpoint : null,
        apiModel: _asrEngine == AsrEngine.api ? _apiModel : null,
      );
    } finally {
      _transcribingClipId = null;
    }

    final currentIdx = _clips.indexWhere((c) => c.id == clipId);
    if (currentIdx != -1) {
      if (remark != null && remark.isNotEmpty) {
        _clips[currentIdx] = _clips[currentIdx].copyWith(
          remark: remark,
          rawRemark: remark,
          needsTranscribe: false,
        );
      } else {
        _clips[currentIdx] = _clips[currentIdx].copyWith(
          needsTranscribe: true,
        );
      }
      _isDirty = true;
      notifyListeners();
    }

    if (_currentProjectPath != null) {
      await _autoSaveProject();
    }
  }

  Future<void> retranscribeAll() async {
    if (_isBatchTranscribing || !isCurrentAsrReady) return;
    _isBatchTranscribing = true;
    notifyListeners();
    try {
      final ids = _clips
          .where((c) => c.audioPath != null && File(c.audioPath!).existsSync())
          .map((c) => c.id)
          .toList();
      for (final id in ids) {
        await retranscribeClip(id);
      }
    } finally {
      _isBatchTranscribing = false;
      notifyListeners();
    }
  }

  Future<void> updateClip(
    String clipId, {
    String? remark,
    String? type,
  }) async {
    final idx = _clips.indexWhere((c) => c.id == clipId);
    if (idx == -1) return;
    final old = _clips[idx];
    final newType = type ?? old.type;
    _clips[idx] = old.copyWith(
      remark: remark?.trim(),
      clearRemark: remark != null && remark.trim().isEmpty,
      type: newType,
      needsTranscribe: false,
    );
    if (newType != old.type) {
      _recalculateCounts();
    }
    _isDirty = true;
    notifyListeners();
    if (_currentProjectPath != null) {
      await _autoSaveProject();
    }
  }

  void removeClip(ClipSegment clip) {
    _clips.removeWhere((c) => c.id == clip.id);
    _recalculateCounts();
    _isDirty = true;
    notifyListeners();
    if (_currentProjectPath != null) {
      _autoSaveProject();
    }
  }

  // ---- Project management ----

  Future<void> _autoSaveProject() async {
    if (_currentProjectPath == null) return;
    await ProjectService.saveProject(currentProject, _currentProjectPath!);
    _isDirty = false;
    notifyListeners();
  }

  void reset() {
    stop();
    _elapsedMs = 0;
    _takeoverCount = 0;
    _highlightCount = 0;
    _issueCount = 0;
    _clips.clear();
    _isDirty = true;
    notifyListeners();
  }

  String generateTxt() => ExportService.generateLegacyTxt(currentProject);

  Future<void> newProject({
    String? vehicleName,
    String? routeType,
    String? videoTag,
  }) async {
    final projectPath = await ProjectService.generateProjectPath();
    _currentProjectPath = projectPath;
    _projectCreatedAt = DateTime.now();
    if (vehicleName != null) _vehicleName = vehicleName.trim();
    if (routeType != null) _routeType = routeType.trim();
    if (videoTag != null && videoTag.trim().isNotEmpty) {
      _videoTag = videoTag.trim();
    }
    _timeOffsetMs = 0;
    _isDirty = false;
    reset();
    await _autoSaveProject();
    notifyListeners();
  }

  Future<void> loadProject(String projectPath) async {
    final project = await ProjectService.loadProject(projectPath);
    if (project == null) return;

    await stop();
    _currentProjectPath = projectPath;
    _projectCreatedAt = project.createdAt;
    _vehicleName = project.vehicleName;
    _routeType = project.routeType;
    _videoTag = project.videoTag;
    _timeOffsetMs = project.timeOffsetMs;
    _clips.clear();
    _clips.addAll(project.clips);

    _recalculateCounts();

    if (_clips.isNotEmpty) {
      _elapsedMs = _clips.map((c) => c.endMs).reduce((a, b) => a > b ? a : b);
    } else {
      _elapsedMs = 0;
    }

    _isDirty = false;
    _selectedIndex = 0; // Switch to Home tab for continued annotation
    notifyListeners();
  }

  Future<void> saveProject() async {
    if (_currentProjectPath == null) {
      await newProject();
    }
    await _autoSaveProject();
  }

  Future<void> deleteCurrentProject() async {
    if (_currentProjectPath != null) {
      await ProjectService.deleteProject(_currentProjectPath!);
      _currentProjectPath = null;
      _projectCreatedAt = null;
      reset();
      notifyListeners();
    }
  }

  @override
  void dispose() {
    WakelockPlus.disable();
    _timer?.cancel();
    _recordingTimer?.cancel();
    _recorder.dispose();
    super.dispose();
  }
}
