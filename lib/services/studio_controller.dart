import 'package:flutter/material.dart';

import '../models/studio_models.dart';
import '../services/api_client.dart';
import '../services/storage_service.dart';
import '../services/voice_service.dart';

enum StudioSection {
  home,
  voice,
  liveScreen,
  albumManager,
  photoBrowser,
  psdBrowser,
  photoshopControl,
  jobQueue,
  settings,
}

/// Shared state controller for THAANVI Mobile Studio Pro.
class StudioController extends ChangeNotifier {
  StudioController({
    StorageService? storage,
    StudioApiClient? api,
    VoiceService? voice,
  })  : storage = storage ?? StorageService(),
        api = api ?? StudioApiClient(),
        voice = voice ?? VoiceService();

  final StorageService storage;
  final StudioApiClient api;
  final VoiceService voice;

  ConnectionConfig config = const ConnectionConfig();
  UiPreferences prefs = const UiPreferences();
  ServerStatusSnapshot status = const ServerStatusSnapshot(connected: false);

  bool initialized = false;
  bool connecting = false;
  String statusBanner = 'Configure your PC Tailscale or LAN IP in Settings.';
  bool statusIsError = false;
  bool statusIsSuccess = false;

  // Busy guards to prevent double taps and concurrent Photoshop edits
  final Set<String> _busyKeys = {};
  bool photoshopEditInFlight = false;

  // Voice state
  bool listening = false;
  String heardText = '';
  VoiceResult? lastVoiceResult;
  String voiceError = '';
  String voiceStatusText = 'Tap the microphone and speak in Tamil, Tanglish, or English.';

  // Projects / Album manager
  List<ProjectInfo> projects = const [];
  ProjectInfo? activeProject;
  bool loadingProjects = false;
  String projectsError = '';

  // Photo browser
  List<PhotoItem> photos = const [];
  List<String> photoFolders = const [];
  final Set<String> selectedPhotoIds = {};
  String photoCategory = 'all';
  String photoSearch = '';
  bool loadingPhotos = false;
  String photosError = '';

  // PSD browser
  List<PsdItem> psds = const [];
  List<String> psdFolders = const [];
  PsdItem? selectedPsd;
  bool loadingPsds = false;
  String psdsError = '';

  // Job queue
  JobItem? currentJob;
  List<JobItem> pendingJobs = const [];
  List<JobItem> completedJobs = const [];
  List<JobItem> failedJobs = const [];
  bool loadingJobs = false;
  String jobsError = '';

  // Navigation state callback (wired by AppShell)
  StudioSection activeSection = StudioSection.home;

  bool isBusy(String key) => _busyKeys.contains(key);
  bool get hasAnyBusyAction => _busyKeys.isNotEmpty;

  Future<void> init() async {
    config = await storage.loadConnectionConfig();
    prefs = await storage.loadUiPreferences();
    api.updateConfig(config);
    initialized = true;
    notifyListeners();

    if (config.isConfigured) {
      await refreshStatus(silent: true);
    }
  }

  void selectSection(StudioSection section) {
    if (activeSection == section) return;
    activeSection = section;
    notifyListeners();
  }

  void setBanner(String msg, {bool error = false, bool success = false}) {
    statusBanner = msg;
    statusIsError = error;
    statusIsSuccess = success;
    notifyListeners();
  }

  Future<void> saveConnection(ConnectionConfig newConfig) async {
    config = newConfig;
    api.updateConfig(config);
    await storage.saveConnectionConfig(config);
    notifyListeners();
  }

  Future<void> savePreferences(UiPreferences newPrefs) async {
    prefs = newPrefs;
    await storage.saveUiPreferences(prefs);
    notifyListeners();
  }

  Future<bool> refreshStatus({bool silent = false}) async {
    if (!config.isConfigured) {
      status = const ServerStatusSnapshot(connected: false, message: 'PC IP not configured.');
      if (!silent) setBanner('Please configure PC IP and port in Settings.', error: true);
      notifyListeners();
      return false;
    }
    connecting = true;
    if (!silent) setBanner('Connecting to ${config.displayAddress}...');
    notifyListeners();

    try {
      final snap = await api.fetchStatus();
      status = snap;
      if (snap.currentProject != null) {
        activeProject = snap.currentProject;
      }
      if (snap.currentJob != null ||
          snap.pendingJobs.isNotEmpty ||
          snap.completedJobs.isNotEmpty ||
          snap.failedJobs.isNotEmpty) {
        currentJob = snap.currentJob;
        pendingJobs = snap.pendingJobs;
        completedJobs = snap.completedJobs;
        failedJobs = snap.failedJobs;
      }
      setBanner(
        snap.legacyOnly
            ? 'PC Connected (Legacy /ping & /cmd mode)'
            : 'PC Connected${snap.pcName.isNotEmpty ? ' • ${snap.pcName}' : ''}',
        success: true,
      );
      return true;
    } catch (e) {
      status = ServerStatusSnapshot(
        connected: false,
        message: e.toString(),
        checkedAt: DateTime.now(),
      );
      setBanner(e.toString(), error: true);
      return false;
    } finally {
      connecting = false;
      notifyListeners();
    }
  }

  /// Executes an existing legacy-compatible command or new Studio Pro action.
  Future<bool> runStudioAction({
    required String action,
    String label = '',
    Map<String, dynamic>? params,
    bool allowLegacyFallback = false,
    String legacyCommand = '',
    bool isPhotoshopEdit = false,
  }) async {
    final key = 'action_$action';
    if (_busyKeys.contains(key)) return false;
    if (isPhotoshopEdit && photoshopEditInFlight) {
      setBanner('Another Photoshop action is already running. Wait or tap Emergency Stop.', error: true);
      return false;
    }

    _busyKeys.add(key);
    if (isPhotoshopEdit) photoshopEditInFlight = true;
    final display = label.isNotEmpty ? label : action;
    setBanner('Running: $display...');
    notifyListeners();

    try {
      final res = await api.postAction(
        action,
        params: params,
        allowLegacyFallback: allowLegacyFallback,
        legacyCommand: legacyCommand,
      );
      final reply = (res['reply_tamil'] ?? res['message'] ?? res['status'] ?? '').toString();
      if (res['job'] is Map) {
        currentJob = JobItem.fromJson(Map<String, dynamic>.from(res['job'] as Map));
      }
      setBanner(reply.isNotEmpty ? '$display: $reply' : 'Done: $display', success: true);
      if (prefs.ttsEnabled && res['reply_tamil'] is String && (res['reply_tamil'] as String).isNotEmpty) {
        await voice.speakTamil(res['reply_tamil'] as String);
      }
      return true;
    } catch (e) {
      setBanner('$display failed: $e', error: true);
      return false;
    } finally {
      _busyKeys.remove(key);
      if (isPhotoshopEdit) photoshopEditInFlight = false;
      notifyListeners();
    }
  }

  /// Directly executes one of the preserved legacy commands (`POST /cmd`).
  Future<bool> runLegacyCommand(String command, String label, {String text = ''}) async {
    return runStudioAction(
      action: command,
      label: label,
      params: text.isNotEmpty ? {'text': text} : null,
      allowLegacyFallback: true,
      legacyCommand: command,
      isPhotoshopEdit: true,
    );
  }

  /// Sends recognized/manual text to `POST /voice` and speaks `reply_tamil`.
  Future<VoiceResult?> sendVoiceText(String text) async {
    final clean = text.trim();
    if (clean.isEmpty) return null;
    if (_busyKeys.contains('voice')) return null;

    _busyKeys.add('voice');
    heardText = clean;
    voiceError = '';
    voiceStatusText = 'Sending command to PC...';
    notifyListeners();

    try {
      final result = await api.sendVoice(clean, locale: prefs.voiceLocale);
      lastVoiceResult = result;
      voiceStatusText = result.ok ? 'Command status: ${result.status}' : 'Command failed: ${result.status}';
      setBanner(
        result.replyTamil.isNotEmpty ? result.replyTamil : voiceStatusText,
        success: result.ok,
        error: !result.ok,
      );
      if (prefs.ttsEnabled && result.replyTamil.isNotEmpty) {
        await voice.speakTamil(result.replyTamil);
      }
      if (result.jobId.isNotEmpty) {
        unawaitedRefreshJob(result.jobId);
      }
      return result;
    } on ApiException catch (e) {
      if (e.isEndpointMissing) {
        // Check legacy keyword matcher honestly; tell user clearly if unmatched or legacy
        final legacyCmd = VoiceService.matchLegacyCommand(clean);
        if (legacyCmd != null) {
          try {
            await api.sendLegacyCommand(legacyCmd, text: clean);
            final fallbackResult = VoiceResult(
              ok: true,
              status: 'legacy_cmd:$legacyCmd',
              replyTamil: 'Legacy command $legacyCmd அனுப்பப்பட்டது. முழு Tamil voice control-க்கு PC server-ஐ upgrade செய்யவும்.',
              action: legacyCmd,
              usedLegacyFallback: true,
            );
            lastVoiceResult = fallbackResult;
            voiceStatusText = 'Executed via legacy /cmd ($legacyCmd)';
            if (prefs.ttsEnabled) {
              await voice.speakTamil(fallbackResult.replyTamil);
            }
            return fallbackResult;
          } catch (legacyErr) {
            voiceError = legacyErr.toString();
            voiceStatusText = 'Legacy /cmd failed';
            return null;
          }
        }
      }
      voiceError = e.message;
      voiceStatusText = 'Failed to execute voice command';
      setBanner(e.message, error: true);
      return null;
    } catch (e) {
      voiceError = e.toString();
      voiceStatusText = 'Failed to execute voice command';
      setBanner(e.toString(), error: true);
      return null;
    } finally {
      _busyKeys.remove('voice');
      notifyListeners();
    }
  }

  Future<void> respondToConfirmation({
    required String confirmId,
    required bool approved,
  }) async {
    final key = 'confirm_$confirmId';
    if (_busyKeys.contains(key)) return;
    _busyKeys.add(key);
    notifyListeners();
    try {
      final res = await api.sendConfirm(confirmId: confirmId, approved: approved);
      final reply = (res['reply_tamil'] ?? res['message'] ?? (approved ? 'Confirmed' : 'Cancelled')).toString();
      voiceStatusText = reply;
      lastVoiceResult = null;
      setBanner(reply, success: approved);
      if (prefs.ttsEnabled && res['reply_tamil'] is String) {
        await voice.speakTamil(res['reply_tamil'] as String);
      }
    } catch (e) {
      voiceError = e.toString();
      setBanner('Confirmation failed: $e', error: true);
    } finally {
      _busyKeys.remove(key);
      notifyListeners();
    }
  }

  Future<void> toggleListening() async {
    if (listening) {
      await voice.stopListening();
      listening = false;
      notifyListeners();
      return;
    }
    voiceError = '';
    final ready = await voice.ensureSpeechReady(
      onError: (err) {
        listening = false;
        voiceError = 'Speech error: $err';
        voiceStatusText = 'Microphone error. Use manual text input below.';
        notifyListeners();
      },
      onStatus: (s) {
        if (s == 'done' || s == 'notListening') {
          listening = false;
          notifyListeners();
        }
      },
    );
    if (!ready) {
      voiceError = 'Microphone permission or speech recognition service unavailable.';
      voiceStatusText = 'Use manual text input below as fallback.';
      notifyListeners();
      return;
    }

    listening = true;
    heardText = '';
    voiceStatusText = 'Listening (${VoiceService.localeLabels[prefs.voiceLocale] ?? prefs.voiceLocale})...';
    notifyListeners();

    await voice.listen(
      localeId: prefs.voiceLocale,
      onResult: (words, isFinal) {
        heardText = words;
        notifyListeners();
        if (isFinal && words.trim().isNotEmpty) {
          listening = false;
          notifyListeners();
          sendVoiceText(words);
        }
      },
    );
  }

  Future<void> loadProjects() async {
    if (loadingProjects) return;
    loadingProjects = true;
    projectsError = '';
    notifyListeners();
    try {
      final list = await api.fetchProjects();
      projects = list;
      ProjectInfo? picked;
      for (final p in list) {
        if (p.isActive) {
          picked = p;
          break;
        }
      }
      if (picked == null && prefs.lastProjectId.isNotEmpty) {
        for (final p in list) {
          if (p.id == prefs.lastProjectId) {
            picked = p;
            break;
          }
        }
      }
      activeProject = picked ?? (list.isNotEmpty ? list.first : null);
      if (activeProject != null && activeProject!.id != prefs.lastProjectId) {
        await savePreferences(prefs.copyWith(lastProjectId: activeProject!.id));
      }
    } catch (e) {
      projectsError = e.toString();
    } finally {
      loadingProjects = false;
      notifyListeners();
    }
  }

  Future<void> selectProject(ProjectInfo project) async {
    activeProject = project;
    await savePreferences(prefs.copyWith(lastProjectId: project.id));
    await runStudioAction(
      action: 'select_project',
      label: 'Select ${project.name}',
      params: {'project_id': project.id},
    );
  }

  Future<void> loadPhotos({String? folder, String? category, String? search}) async {
    if (loadingPhotos) return;
    if (category != null) photoCategory = category;
    if (search != null) photoSearch = search;
    final targetFolder = folder ?? prefs.lastPhotoFolder;

    loadingPhotos = true;
    photosError = '';
    notifyListeners();
    try {
      final resp = await api.fetchPhotos(
        folder: targetFolder,
        category: photoCategory,
        search: photoSearch,
      );
      photos = resp.photos;
      if (resp.folders.isNotEmpty) photoFolders = resp.folders;
      if (folder != null && folder != prefs.lastPhotoFolder) {
        await savePreferences(prefs.copyWith(lastPhotoFolder: folder));
      }
    } catch (e) {
      photosError = e.toString();
    } finally {
      loadingPhotos = false;
      notifyListeners();
    }
  }

  void togglePhotoSelection(String photoId) {
    if (selectedPhotoIds.contains(photoId)) {
      selectedPhotoIds.remove(photoId);
    } else {
      selectedPhotoIds.add(photoId);
    }
    notifyListeners();
  }

  void clearPhotoSelection() {
    selectedPhotoIds.clear();
    notifyListeners();
  }

  List<PhotoItem> get selectedPhotos {
    return photos.where((p) => selectedPhotoIds.contains(p.id)).toList();
  }

  Future<bool> sendSelectedPhotosToPhotoshop() async {
    final refs = selectedPhotos.map((p) => p.path).toList();
    if (refs.isEmpty) {
      setBanner('Select at least one photo first.', error: true);
      return false;
    }
    return runStudioAction(
      action: 'place_photos',
      label: 'Place ${refs.length} photo(s) in PS',
      params: {
        'photos': refs,
        'ending_numbers': selectedPhotos.map((p) => p.displayEnding).where((s) => s.isNotEmpty).toList(),
        if (selectedPsd != null) 'psd': selectedPsd!.path,
      },
      isPhotoshopEdit: true,
    );
  }

  Future<void> loadPsds({String? folder}) async {
    if (loadingPsds) return;
    final targetFolder = folder ?? prefs.lastPsdFolder;
    loadingPsds = true;
    psdsError = '';
    notifyListeners();
    try {
      final resp = await api.fetchPsds(folder: targetFolder);
      psds = resp.psds;
      if (resp.folders.isNotEmpty) psdFolders = resp.folders;
      if (folder != null && folder != prefs.lastPsdFolder) {
        await savePreferences(prefs.copyWith(lastPsdFolder: folder));
      }
    } catch (e) {
      psdsError = e.toString();
    } finally {
      loadingPsds = false;
      notifyListeners();
    }
  }

  void selectPsd(PsdItem psd) {
    selectedPsd = psd;
    notifyListeners();
  }

  Future<void> loadJobs() async {
    if (loadingJobs) return;
    loadingJobs = true;
    jobsError = '';
    notifyListeners();
    try {
      final snap = await api.fetchStatus();
      status = snap;
      currentJob = snap.currentJob;
      pendingJobs = snap.pendingJobs;
      completedJobs = snap.completedJobs;
      failedJobs = snap.failedJobs;
      if (snap.legacyOnly) {
        jobsError = 'PC server is running legacy mode (/ping & /cmd). Job queue requires GET /api/status.';
      }
    } catch (e) {
      jobsError = e.toString();
    } finally {
      loadingJobs = false;
      notifyListeners();
    }
  }

  void unawaitedRefreshJob(String jobId) {
    api.fetchJob(jobId).then((job) {
      currentJob = job;
      notifyListeners();
    }).catchError((_) {});
  }

  Future<bool> enqueueJob(String action, {String label = '', Map<String, dynamic>? params}) async {
    final key = 'job_$action';
    if (_busyKeys.contains(key)) return false;
    _busyKeys.add(key);
    notifyListeners();
    try {
      final job = await api.createJob(action, params: params);
      currentJob = job;
      setBanner('Queued job: ${label.isNotEmpty ? label : action}', success: true);
      return true;
    } catch (e) {
      setBanner('Failed to queue job: $e', error: true);
      return false;
    } finally {
      _busyKeys.remove(key);
      notifyListeners();
    }
  }

  Future<void> triggerEmergencyStop() async {
    if (_busyKeys.contains('emergency_stop')) return;
    _busyKeys.add('emergency_stop');
    notifyListeners();
    try {
      await voice.stopSpeaking();
      await voice.stopListening();
      listening = false;
      final res = await api.emergencyStop();
      photoshopEditInFlight = false;
      final msg = (res['reply_tamil'] ?? res['message'] ?? 'Emergency Stop sent to PC').toString();
      setBanner(msg, error: true);
    } catch (e) {
      setBanner('Emergency Stop error: $e', error: true);
    } finally {
      _busyKeys.remove('emergency_stop');
      notifyListeners();
    }
  }

  @override
  void dispose() {
    api.dispose();
    voice.stopListening();
    voice.stopSpeaking();
    super.dispose();
  }
}
