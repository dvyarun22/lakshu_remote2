import 'dart:async';

import 'package:flutter/material.dart';

import '../models/studio_models.dart';
import '../services/api_client.dart';
import '../services/storage_service.dart';
import '../services/update_service.dart';
import '../services/voice_command_router.dart';
import '../services/voice_service.dart';

enum StudioSection {
  home,
  flipbooks,
  manualAiAlbum,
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
    UpdateService? updater,
  })  : storage = storage ?? StorageService(),
        api = api ?? StudioApiClient(),
        voice = voice ?? VoiceService(),
        updater = updater ?? UpdateService();

  final StorageService storage;
  final StudioApiClient api;
  final VoiceService voice;
  final UpdateService updater;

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
  Map<String, dynamic> lastActionResult = const {};

  // Continuous Toggle Voice state
  bool listening = false;
  bool _manualStopRequested = false;
  bool _restartingListen = false;
  int _listenChunkId = 0;
  bool _chunkFinalized = false;
  String _committedTranscript = '';
  String _activeChunk = '';
  int listenSeconds = 0;
  Timer? _listenTimer;
  Timer? _restartTimer;

  String heardText = '';
  VoiceResult? lastVoiceResult;
  String voiceError = '';
  String voiceStatusText = 'Mic tap பண்ணுங்க — stop பண்ணும் வரை தொடர்ந்து கேட்கும்.';

  // In-app update state
  UpdateInfo? availableUpdate;
  bool checkingUpdate = false;
  bool downloadingUpdate = false;
  double updateProgress = 0;
  String updateStatus = '';
  String updateError = '';

  // Projects / Album manager
  List<ProjectInfo> projects = const [];
  ProjectInfo? activeProject;
  bool loadingProjects = false;
  String projectsError = '';

  // Photo browser
  List<PhotoItem> photos = const [];
  List<String> photoFolders = const [];
  final Set<String> selectedPhotoIds = {};
  final List<PhotoItem> _selectedPhotosOrdered = [];
  final Set<String> hiddenUsedPhotoKeys = {};
  bool showHiddenPhotos = false;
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

  // Placement & masking options (strict black rect + V<->V/H<->H by default, with user overrides)
  bool allowOrientationFallback = false;
  bool useSelectedMasks = false;
  bool strictBlackRect = true;
  bool autoMoveToFinishing = true;
  final Map<String, String> movedToFinishingMap = {};

  // Job queue
  JobItem? currentJob;
  List<JobItem> pendingJobs = const [];
  List<JobItem> completedJobs = const [];
  List<JobItem> failedJobs = const [];
  bool loadingJobs = false;
  String jobsError = '';

  // Navigation state
  StudioSection activeSection = StudioSection.home;

  bool isBusy(String key) => _busyKeys.contains(key);
  bool get hasAnyBusyAction => _busyKeys.isNotEmpty;

  VoiceTargetMode get voiceTargetMode {
    switch (prefs.voiceTargetMode) {
      case 'generativeFill':
        return VoiceTargetMode.generativeFill;
      case 'typeText':
        return VoiceTargetMode.typeText;
      case 'studioServer':
        return VoiceTargetMode.studioServer;
      default:
        return VoiceTargetMode.auto;
    }
  }

  String get formattedListenDuration {
    final m = (listenSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (listenSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> init() async {
    config = await storage.loadConnectionConfig();
    prefs = await storage.loadUiPreferences();
    final savedHidden = await storage.loadHiddenPhotoPaths();
    hiddenUsedPhotoKeys
      ..clear()
      ..addAll(savedHidden);
    api.updateConfig(config);
    initialized = true;
    notifyListeners();

    if (config.isConfigured) {
      await refreshStatus(silent: true);
    }
    // Check GitHub Releases quietly in the background for new APK builds.
    unawaited(checkForUpdates(silent: true));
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

  Future<void> checkForUpdates({bool silent = false}) async {
    if (checkingUpdate || downloadingUpdate) return;
    checkingUpdate = true;
    updateError = '';
    if (!silent) updateStatus = 'Checking GitHub Releases...';
    notifyListeners();
    try {
      final info = await updater.checkForUpdate();
      availableUpdate = info;
      if (info != null && info.hasUpdate) {
        updateStatus = 'Update available: v${info.versionName} (build ${info.buildNumber})';
      } else if (!silent) {
        updateStatus = 'App is up to date (v$kAppVersion).';
      }
    } catch (e) {
      if (!silent) {
        updateError = e.toString();
        updateStatus = 'Could not check updates.';
      }
    } finally {
      checkingUpdate = false;
      notifyListeners();
    }
  }

  Future<void> installAvailableUpdate() async {
    final info = availableUpdate;
    if (info == null || !info.hasUpdate || downloadingUpdate) return;
    downloadingUpdate = true;
    updateProgress = 0;
    updateError = '';
    updateStatus = 'Preparing update download...';
    notifyListeners();
    try {
      await updater.downloadAndInstall(
        info,
        onProgress: (prog, label) {
          updateProgress = prog;
          updateStatus = label;
          notifyListeners();
        },
      );
      updateStatus = 'Installer opened. Tap "Update" to finish.';
    } catch (e) {
      updateError = e.toString();
      updateStatus = 'Update failed.';
    } finally {
      downloadingUpdate = false;
      notifyListeners();
    }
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
      lastActionResult = res;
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

  /// Types Unicode text into whichever box is focused on the PC (e.g. Photoshop Generative Fill).
  Future<bool> typeTextOnPc(String text, {bool pressEnterAfter = false}) async {
    final clean = text.trim();
    if (clean.isEmpty) return false;
    try {
      await api.sendTouch({
        'type': 'text',
        'text': clean,
        'press_enter': pressEnterAfter,
      });
      if (pressEnterAfter) {
        await Future.delayed(const Duration(milliseconds: 220));
        await api.sendTouch({
          'type': 'hotkey',
          'keys': const ['enter'],
        });
      }
      final msg = pressEnterAfter
          ? 'PC-ல "$clean" டைப் பண்ணி Generate (Enter) அனுப்பியாச்சு!'
          : 'PC-ல டைப் பண்ணியாச்சு: "$clean"';
      lastVoiceResult = VoiceResult(
        ok: true,
        status: pressEnterAfter ? 'generative_fill' : 'typed',
        replyTamil: msg,
        action: pressEnterAfter ? 'generative_fill' : 'type_text',
      );
      voiceStatusText = msg;
      setBanner(msg, success: true);
      if (prefs.ttsEnabled) await voice.speakTamil(msg);
      return true;
    } catch (e) {
      final errMsg =
          'PC server இன்னும் "type text" support பண்ணல ($e). docs/pc_voice_all_control.py handler-ஐ PC server-ல add பண்ணுங்க.';
      voiceError = errMsg;
      lastVoiceResult = VoiceResult(
        ok: false,
        status: 'pc_upgrade_needed',
        replyTamil: errMsg,
        action: pressEnterAfter ? 'generative_fill' : 'type_text',
      );
      setBanner(errMsg, error: true);
      return false;
    } finally {
      notifyListeners();
    }
  }

  /// Routes voice command through smart all-PC router first (hotkeys, Save As,
  /// Save a Copy, Generative Fill, Unicode typing), then falls back to `POST /voice`.
  Future<VoiceResult?> sendVoiceText(
    String text, {
    VoiceTargetMode? overrideMode,
    bool forceStudioServer = false,
  }) async {
    final clean = text.trim();
    if (clean.isEmpty) return null;
    if (_busyKeys.contains('voice')) return null;

    _busyKeys.add('voice');
    heardText = clean;
    voiceError = '';
    final activeMode = forceStudioServer ? VoiceTargetMode.studioServer : (overrideMode ?? voiceTargetMode);
    final intent = VoiceCommandRouter.route(clean, mode: activeMode);
    voiceStatusText = 'Executing: ${intent.label}...';
    notifyListeners();

    try {
      // Destructive hotkey confirmation (e.g. Alt+F4)
      if (intent.requiresConfirmation && intent.kind == VoiceIntentKind.hotkey) {
        final result = VoiceResult(
          ok: true,
          status: 'needs_local_confirm',
          replyTamil: intent.replyTamil,
          action: 'hotkey:${intent.keys.join("+")}',
        );
        lastVoiceResult = result;
        voiceStatusText = intent.replyTamil;
        if (prefs.ttsEnabled) await voice.speakTamil(intent.replyTamil);
        return result;
      }

      if (intent.kind == VoiceIntentKind.hotkey) {
        await api.sendTouch({'type': 'hotkey', 'keys': intent.keys});
        final result = VoiceResult(
          ok: true,
          status: 'hotkey:${intent.keys.join("+")}',
          replyTamil: intent.replyTamil,
          action: intent.label,
        );
        lastVoiceResult = result;
        voiceStatusText = 'Done: ${intent.label}';
        setBanner(intent.replyTamil, success: true);
        if (prefs.ttsEnabled && intent.replyTamil.isNotEmpty) {
          await voice.speakTamil(intent.replyTamil);
        }
        return result;
      }

      if (intent.kind == VoiceIntentKind.typeText || intent.kind == VoiceIntentKind.generativeFill) {
        _busyKeys.remove('voice');
        final ok = await typeTextOnPc(intent.text, pressEnterAfter: intent.pressEnterAfter);
        return lastVoiceResult ??
            VoiceResult(
              ok: ok,
              status: ok ? 'ok' : 'failed',
              replyTamil: ok ? intent.replyTamil : voiceError,
              action: intent.label,
            );
      }

      if (intent.kind == VoiceIntentKind.studioAction) {
        _busyKeys.remove('voice');
        bool ok = false;
        if (intent.actionName == 'emergency_stop') {
          await triggerEmergencyStop();
          ok = true;
        } else if (intent.actionName == 'place_selected_or_default') {
          if (selectedPhotoIds.isNotEmpty) {
            ok = await sendSelectedPhotosToPhotoshop();
          } else {
            ok = await runLegacyCommand('place', 'Place in PS', text: clean);
          }
        } else {
          ok = await runStudioAction(
            action: intent.actionName,
            label: intent.label,
            allowLegacyFallback: intent.allowLegacyFallback,
            legacyCommand: intent.actionName,
            isPhotoshopEdit: true,
          );
        }
        final result = VoiceResult(
          ok: ok,
          status: ok ? 'ok:${intent.actionName}' : 'failed:${intent.actionName}',
          replyTamil: ok ? intent.replyTamil : statusBanner,
          action: intent.label,
        );
        lastVoiceResult = result;
        voiceStatusText = ok ? 'Done: ${intent.label}' : 'Failed: ${intent.label}';
        if (ok && prefs.ttsEnabled && intent.replyTamil.isNotEmpty) {
          await voice.speakTamil(intent.replyTamil);
        }
        return result;
      }

      // Studio / custom voice command -> PC server POST /voice
      final result = await api.sendVoice(clean, locale: prefs.voiceLocale);
      lastVoiceResult = result;
      voiceStatusText = result.ok ? 'Command status: ${result.status}' : 'PC server புரிஞ்சுக்கல — மறுபடியும் try பண்ணுங்க / Type mode use பண்ணுங்க.';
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
        final legacyCmd = VoiceService.matchLegacyCommand(clean);
        if (legacyCmd != null) {
          try {
            await api.sendLegacyCommand(legacyCmd, text: clean);
            final fallbackResult = VoiceResult(
              ok: true,
              status: 'legacy_cmd:$legacyCmd',
              replyTamil: 'Legacy command $legacyCmd அனுப்பப்பட்டது.',
              action: legacyCmd,
              usedLegacyFallback: true,
            );
            lastVoiceResult = fallbackResult;
            voiceStatusText = 'Executed via legacy /cmd ($legacyCmd)';
            if (prefs.ttsEnabled) await voice.speakTamil(fallbackResult.replyTamil);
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
    String actionId = '',
    String targetKey = '',
  }) async {
    final key = 'confirm_$confirmId';
    if (_busyKeys.contains(key)) return;
    _busyKeys.add(key);
    notifyListeners();
    try {
      final res = await api.sendConfirm(
        confirmId: confirmId,
        approved: approved,
        actionId: actionId.isNotEmpty ? actionId : (lastVoiceResult?.actionId ?? ''),
        targetKey: targetKey.isNotEmpty ? targetKey : (lastVoiceResult?.targetKey ?? ''),
      );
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

  void clearVoiceTranscript() {
    _committedTranscript = '';
    _activeChunk = '';
    heardText = '';
    voiceError = '';
    notifyListeners();
  }

  String _composeTranscript() {
    return VoiceCommandRouter.mergeTranscriptChunk(_committedTranscript, _activeChunk);
  }

  void _commitActiveChunk() {
    final combined = _composeTranscript();
    _committedTranscript = combined;
    _activeChunk = '';
    heardText = combined;
  }

  /// Toggles mic ON/OFF. In Manual Stop mode (default), mic stays continuously ON
  /// across Android silence pauses and ONLY stops & sends when tapped again!
  Future<void> toggleListening({
    bool autoSendOnStop = true,
    VoiceTargetMode? overrideMode,
    void Function(String transcript)? onStoppedWithText,
  }) async {
    if (listening) {
      await stopListening(
        send: autoSendOnStop,
        overrideMode: overrideMode,
        onStoppedWithText: onStoppedWithText,
      );
      return;
    }

    voiceError = '';
    _manualStopRequested = false;
    _chunkFinalized = false;
    _committedTranscript = '';
    _activeChunk = '';
    heardText = '';
    listenSeconds = 0;

    final ready = await voice.ensureSpeechReady(
      onError: (err) {
        final lower = err.toLowerCase();
        final transient = lower.contains('no_match') ||
            lower.contains('speech_timeout') ||
            lower.contains('timeout') ||
            lower.contains('busy');
        if (prefs.voiceManualStop && !_manualStopRequested && listening && transient) {
          _commitActiveChunk();
          _scheduleRestartListen(delayMs: 420);
          return;
        }
        if (!transient) {
          listening = false;
          _listenTimer?.cancel();
          _restartTimer?.cancel();
          voiceError = 'Speech error: $err';
          voiceStatusText = 'Microphone error. Use manual text input below.';
          notifyListeners();
        }
      },
      onStatus: (s) {
        if ((s == 'done' || s == 'notListening') && listening && !_manualStopRequested) {
          if (prefs.voiceManualStop) {
            _commitActiveChunk();
            _scheduleRestartListen(delayMs: 420);
          } else {
            _finishAutoListen(overrideMode: overrideMode, onStoppedWithText: onStoppedWithText);
          }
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
    voiceStatusText = prefs.voiceManualStop
        ? 'Listening ON — பேசிட்டே இருங்க, முடிச்சதும் மறுபடியும் Stop tap பண்ணுங்க!'
        : 'Listening (${VoiceService.localeLabels[prefs.voiceLocale] ?? prefs.voiceLocale})...';
    _startListenTimer();
    notifyListeners();
    await _startListenChunk();
  }

  Future<void> _startListenChunk() async {
    if (!listening || _manualStopRequested) return;
    _restartingListen = false;
    _chunkFinalized = false;
    final chunkId = ++_listenChunkId;
    try {
      await voice.listen(
        localeId: prefs.voiceLocale,
        continuous: prefs.voiceManualStop,
        onResult: (words, isFinal) {
          if (chunkId != _listenChunkId) return; // Ignore stale callbacks from previous chunk
          if (!listening && _manualStopRequested) return;
          if (_chunkFinalized && !isFinal) return;
          _activeChunk = words;
          heardText = _composeTranscript();
          notifyListeners();
          if (isFinal) {
            _chunkFinalized = true;
            _commitActiveChunk();
            if (prefs.voiceManualStop && !_manualStopRequested) {
              _scheduleRestartListen(delayMs: 420);
            } else if (!prefs.voiceManualStop && heardText.trim().isNotEmpty) {
              _finishAutoListen();
            }
          }
        },
      );
    } catch (_) {
      if (prefs.voiceManualStop && !_manualStopRequested && listening) {
        _scheduleRestartListen(delayMs: 600);
      }
    }
  }

  void _scheduleRestartListen({int delayMs = 420}) {
    if (_manualStopRequested || !listening || _restartingListen) return;
    _restartingListen = true;
    _restartTimer?.cancel();
    _restartTimer = Timer(Duration(milliseconds: delayMs), () {
      if (listening && !_manualStopRequested) {
        _startListenChunk();
      } else {
        _restartingListen = false;
      }
    });
  }

  void _startListenTimer() {
    _listenTimer?.cancel();
    _listenTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!listening) return;
      listenSeconds += 1;
      notifyListeners();
    });
  }

  void _finishAutoListen({
    VoiceTargetMode? overrideMode,
    void Function(String transcript)? onStoppedWithText,
  }) {
    _listenTimer?.cancel();
    _restartTimer?.cancel();
    _commitActiveChunk();
    listening = false;
    final text = heardText.trim();
    notifyListeners();
    if (text.isNotEmpty) {
      if (onStoppedWithText != null) {
        onStoppedWithText(text);
      } else {
        sendVoiceText(text, overrideMode: overrideMode);
      }
    }
  }

  Future<void> stopListening({
    bool send = true,
    VoiceTargetMode? overrideMode,
    void Function(String transcript)? onStoppedWithText,
  }) async {
    _manualStopRequested = true;
    _restartingListen = false;
    _listenTimer?.cancel();
    _restartTimer?.cancel();
    _commitActiveChunk();
    listening = false;
    await voice.stopListening();
    final fullText = heardText.trim();
    voiceStatusText = fullText.isEmpty ? 'Mic stopped — எந்த வார்த்தையும் பதிவாகல.' : 'Captured: "$fullText"';
    notifyListeners();

    if (fullText.isNotEmpty) {
      if (onStoppedWithText != null) {
        onStoppedWithText(fullText);
      } else if (send) {
        await sendVoiceText(fullText, overrideMode: overrideMode);
      }
    }
  }

  /// Sends current accumulated text while keeping or stopping mic.
  Future<void> sendCurrentTranscript({bool keepListening = false, VoiceTargetMode? overrideMode}) async {
    _commitActiveChunk();
    final text = heardText.trim();
    if (text.isEmpty) return;
    if (!keepListening && listening) {
      await stopListening(send: true, overrideMode: overrideMode);
      return;
    }
    _committedTranscript = '';
    _activeChunk = '';
    await sendVoiceText(text, overrideMode: overrideMode);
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
    await savePreferences(
      prefs.copyWith(
        lastProjectId: project.id,
        lastPhotoFolder: project.photoFolder.isNotEmpty ? project.photoFolder : prefs.lastPhotoFolder,
        lastPsdFolder: project.psdFolder.isNotEmpty ? project.psdFolder : prefs.lastPsdFolder,
      ),
    );
    await runStudioAction(
      action: 'open_project',
      label: 'Open ${project.name}',
      params: {
        if (project.path.isNotEmpty) 'path': project.path,
        'project_id': project.id,
      },
    );
  }

  void setPlacementOptions({
    bool? allowFallback,
    bool? selectedMasks,
    bool? strictBlack,
    bool? moveToFinishing,
  }) {
    if (allowFallback != null) allowOrientationFallback = allowFallback;
    if (selectedMasks != null) useSelectedMasks = selectedMasks;
    if (strictBlack != null) strictBlackRect = strictBlack;
    if (moveToFinishing != null) autoMoveToFinishing = moveToFinishing;
    notifyListeners();
  }

  Future<bool> moveSelectedToFinishing() async {
    final ordered = List<PhotoItem>.from(_selectedPhotosOrdered);
    final refs = ordered.map((p) => p.path).toList();
    if (refs.isEmpty) {
      setBanner('Select at least one photo first.', error: true);
      return false;
    }
    lastActionResult = const {};
    final ok = await runStudioAction(
      action: 'move_to_finishing',
      label: 'Move ${refs.length} to Finishing/',
      params: {'photo_paths': refs, 'photos': refs},
    );
    if (ok) {
      final rawMap = lastActionResult['moved_map'];
      final rawMoved = lastActionResult['moved_paths'];
      final movedSet = <String>{};
      if (rawMap is Map) {
        for (final entry in rawMap.entries) {
          final k = entry.key.toString().replaceAll('\\', '/').toLowerCase();
          movedToFinishingMap[k] = entry.value.toString();
          movedSet.add(k);
        }
      }
      if (rawMoved is List) {
        for (final m in rawMoved) {
          movedSet.add(m.toString().replaceAll('\\', '/').toLowerCase());
        }
      }
      if (movedSet.isEmpty) {
        for (final p in ordered) {
          movedSet.add(p.path.replaceAll('\\', '/').toLowerCase());
        }
      }
      photos = photos.where((p) => !movedSet.contains(p.path.replaceAll('\\', '/').toLowerCase())).toList();
      for (final p in ordered) {
        if (movedSet.contains(p.path.replaceAll('\\', '/').toLowerCase())) {
          hiddenUsedPhotoKeys.add(_photoHiddenKey(p));
        }
      }
      await storage.saveHiddenPhotoPaths(hiddenUsedPhotoKeys);
      selectedPhotoIds.clear();
      _selectedPhotosOrdered.clear();
      setBanner('Moved ${movedSet.length} photo(s) to Finishing/ subfolder.', success: true);
      notifyListeners();
    }
    return ok;
  }

  Future<bool> openManualAiAlbumOnPc() {
    return runStudioAction(
      action: 'open_manual_auto',
      label: 'Open Manual Auto Album (PC)',
    );
  }

  Future<bool> openDesignLibraryOnPc() {
    return runStudioAction(
      action: 'open_design_library',
      label: 'Open Design Library (PC)',
    );
  }

  Future<bool> openOneClickQueueOnPc() {
    return runStudioAction(
      action: 'open_one_click_queue',
      label: 'Open One-Click Queue (PC)',
    );
  }

  Future<bool> runQuickBarAction(String action, String label) {
    return runStudioAction(
      action: action,
      label: label,
      isPhotoshopEdit: true,
    );
  }

  Future<bool> setPcPhotoFolder(String folderPath, {String kind = 'trad'}) {
    return runStudioAction(
      action: 'set_photo_folder',
      label: 'Set ${kind == 'candid' ? 'Candid' : 'Photo'} Folder',
      params: {'path': folderPath, 'kind': kind},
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

  String _photoHiddenKey(PhotoItem p) {
    final raw = p.path.trim().isNotEmpty ? p.path.trim() : p.filename.trim();
    return raw.toLowerCase();
  }

  bool isPhotoHidden(PhotoItem p) {
    final k = _photoHiddenKey(p);
    return k.isNotEmpty && hiddenUsedPhotoKeys.contains(k);
  }

  int get hiddenPhotosCount => hiddenUsedPhotoKeys.length;

  int selectionOrderOf(String photoId) {
    final idx = _selectedPhotosOrdered.indexWhere((p) => p.id == photoId);
    return idx >= 0 ? idx + 1 : 0;
  }

  void toggleShowHiddenPhotos([bool? value]) {
    showHiddenPhotos = value ?? !showHiddenPhotos;
    notifyListeners();
  }

  Future<void> unhidePhoto(PhotoItem photo) async {
    hiddenUsedPhotoKeys.remove(_photoHiddenKey(photo));
    await storage.saveHiddenPhotoPaths(hiddenUsedPhotoKeys);
    notifyListeners();
  }

  Future<void> unhideAllPhotos() async {
    hiddenUsedPhotoKeys.clear();
    showHiddenPhotos = false;
    await storage.saveHiddenPhotoPaths(hiddenUsedPhotoKeys);
    setBanner('All hidden photos restored.', success: true);
    notifyListeners();
  }

  void togglePhotoSelection(String photoId) {
    if (selectedPhotoIds.contains(photoId)) {
      selectedPhotoIds.remove(photoId);
      _selectedPhotosOrdered.removeWhere((p) => p.id == photoId);
    } else {
      PhotoItem? found;
      for (final p in photos) {
        if (p.id == photoId) {
          found = p;
          break;
        }
      }
      if (found != null) {
        selectedPhotoIds.add(photoId);
        _selectedPhotosOrdered.add(found);
      }
    }
    notifyListeners();
  }

  void clearPhotoSelection() {
    selectedPhotoIds.clear();
    _selectedPhotosOrdered.clear();
    notifyListeners();
  }

  /// Returns selected photos in EXACT pick order (1st, 2nd, 3rd, 4th...)
  /// preserved across Traditional/Candid filters and search changes.
  List<PhotoItem> get selectedPhotos => List<PhotoItem>.unmodifiable(_selectedPhotosOrdered);

  Future<bool> sendSelectedPhotosToPhotoshop({
    PsdItem? targetPsd,
    bool? strictOrientationOverride,
    bool? allowOrientationFallbackOverride,
    bool? useSelectedMasksOverride,
    bool? strictBlackRectOverride,
    bool candidBigFrame = true,
    String albumMode = 'manual',
  }) async {
    final psd = targetPsd ?? selectedPsd;
    if (targetPsd != null) {
      selectedPsd = targetPsd;
      notifyListeners();
    }
    final ordered = List<PhotoItem>.from(_selectedPhotosOrdered);
    final refs = ordered.map((p) => p.path).toList();
    if (refs.isEmpty) {
      setBanner('Select at least one photo first.', error: true);
      return false;
    }
    final useManualMasks = useSelectedMasksOverride ?? useSelectedMasks;
    final allowFallback = allowOrientationFallbackOverride ?? allowOrientationFallback;
    final useStrictOrient = strictOrientationOverride ?? !useManualMasks;
    final useStrictBlack = strictBlackRectOverride ?? strictBlackRect;

    final photoMeta = ordered
        .map((p) => <String, dynamic>{
              'path': p.path,
              'width': p.width,
              'height': p.height,
              'orientation': p.orientCode,
              'kind': (p.effectiveCandid || albumMode == 'candid') ? 'candid' : 'traditional',
              'is_candid': p.effectiveCandid || albumMode == 'candid',
              'is_group': p.effectiveGroup,
            })
        .toList();
    final photoKinds = <String, String>{
      for (final p in ordered) p.path: (p.effectiveCandid || albumMode == 'candid') ? 'candid' : 'traditional',
    };

    lastActionResult = const {};
    final ok = await runStudioAction(
      action: 'place_photos',
      label: useManualMasks
          ? 'Fill ${refs.length} selected mask(s)'
          : (psd != null
              ? 'Place ${refs.length} photo(s) in ${psd.filename}'
              : 'Place ${refs.length} photo(s) in PS'),
      params: {
        'photos': refs,
        'photo_paths': refs,
        'paths': refs,
        'photo_count': refs.length,
        'photo_meta': photoMeta,
        'photo_kinds': photoKinds,
        'order': List<int>.generate(refs.length, (i) => i + 1),
        'priority_order': true,
        'strict_orientation': useStrictOrient,
        'allow_orientation_fallback': allowFallback,
        'strict_rect_black_mask': useStrictBlack,
        'use_selected_masks': useManualMasks,
        'candid_big_frame': candidBigFrame,
        'keep_group_together': true,
        'move_to_finishing': autoMoveToFinishing,
        'exclude_non_frame_layers': true,
        'album_mode': albumMode,
        'fill_mode': useManualMasks ? 'manual_selected' : 'selected_order',
        'partial_fill': true,
        'allow_fewer_photos': true,
        'leave_remaining_empty': true,
        'exact_psd_only': psd != null && !useManualMasks,
        'ending_numbers': ordered.map((p) => p.displayEnding).where((s) => s.isNotEmpty).toList(),
        if (psd != null) ...{
          'psd': psd.path,
          'psd_path': psd.path,
          'path': psd.path,
          'filename': psd.filename,
        },
      },
      isPhotoshopEdit: true,
    );

    if (ok) {
      // ONLY hide/move photos that Photoshop ACTUALLY placed (never touch skipped orientation mismatches!).
      final rawPlaced = lastActionResult['placed_paths'];
      final skippedRaw = lastActionResult['skipped_orientation'];
      final skippedList = skippedRaw is List ? skippedRaw.map((e) => e.toString()).toList() : const <String>[];
      final modeUsed = (lastActionResult['detection_mode'] ?? '').toString();
      final rawMovedMap = lastActionResult['moved_map'];
      final rawMovedPaths = lastActionResult['moved_paths'];
      final movedCountRaw = lastActionResult['moved_to_finishing'];

      final Set<String>? placedNormSet = rawPlaced is List
          ? rawPlaced.map((e) => e.toString().replaceAll('\\', '/').toLowerCase()).toSet()
          : null;

      final movedNormSet = <String>{};
      if (rawMovedMap is Map) {
        for (final entry in rawMovedMap.entries) {
          final k = entry.key.toString().replaceAll('\\', '/').toLowerCase();
          movedToFinishingMap[k] = entry.value.toString();
          movedNormSet.add(k);
        }
      }
      if (rawMovedPaths is List) {
        for (final mp in rawMovedPaths) {
          movedNormSet.add(mp.toString().replaceAll('\\', '/').toLowerCase());
        }
      }

      int hiddenNow = 0;
      for (final p in ordered) {
        final norm = p.path.replaceAll('\\', '/').toLowerCase();
        if (placedNormSet != null && !placedNormSet.contains(norm)) {
          continue;
        }
        final key = _photoHiddenKey(p);
        if (key.isNotEmpty) {
          hiddenUsedPhotoKeys.add(key);
          hiddenNow++;
        }
      }
      // Remove files already physically moved into Finishing/ so thumbnails never 404
      if (movedNormSet.isNotEmpty) {
        photos = photos.where((p) => !movedNormSet.contains(p.path.replaceAll('\\', '/').toLowerCase())).toList();
      }
      await storage.saveHiddenPhotoPaths(hiddenUsedPhotoKeys);
      selectedPhotoIds.clear();
      _selectedPhotosOrdered.clear();

      final movedCnt = movedCountRaw is num
          ? movedCountRaw.toInt()
          : movedNormSet.length;
      final modeTag = modeUsed.isNotEmpty ? ' [$modeUsed]' : '';
      final finishTag = movedCnt > 0 ? ' • Moved $movedCnt to Finishing/' : '';
      if (skippedList.isNotEmpty) {
        setBanner(
          'Placed $hiddenNow photo(s)$modeTag$finishTag • Skipped ${skippedList.length} (orientation mismatch: ${skippedList.join(", ")}).',
          error: hiddenNow == 0,
          success: hiddenNow > 0,
        );
      } else {
        setBanner(
          'Placed $hiddenNow photo(s)$modeTag${psd != null ? " into ${psd.filename}" : ""}$finishTag.',
          success: true,
        );
      }
      notifyListeners();
    }
    return ok;
  }

  /// Saves the current/selected PSD and instructs the PC server to close it.
  Future<bool> saveAndClosePsd({PsdItem? targetPsd}) async {
    final psd = targetPsd ?? selectedPsd;
    return runStudioAction(
      action: 'save',
      label: psd != null ? 'Save & Close ${psd.filename}' : 'Save & Close PSD',
      params: {
        'close_after_save': true,
        'save_as': true,
        if (psd != null) ...{
          'psd': psd.path,
          'psd_path': psd.path,
          'path': psd.path,
          'filename': psd.filename,
        },
      },
      allowLegacyFallback: true,
      legacyCommand: 'save',
      isPhotoshopEdit: true,
    );
  }

  Future<bool> openPsd(PsdItem psd) async {
    selectedPsd = psd;
    notifyListeners();
    return runStudioAction(
      action: 'open_psd',
      label: 'Open ${psd.filename}',
      params: {
        'psd': psd.path,
        'psd_path': psd.path,
        'path': psd.path,
        'filename': psd.filename,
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
      if (!snap.legacyOnly) {
        try {
          final allJobs = await api.fetchJobs();
          if (allJobs.isNotEmpty) {
            JobItem? running;
            final pend = <JobItem>[];
            final done = <JobItem>[];
            final fail = <JobItem>[];
            for (final j in allJobs) {
              if (j.isRunning && running == null) {
                running = j;
              } else if (j.isPending) {
                pend.add(j);
              } else if (j.isFailed) {
                fail.add(j);
              } else {
                done.add(j);
              }
            }
            currentJob = running ?? currentJob;
            pendingJobs = pend;
            failedJobs = fail;
            completedJobs = done;
          }
        } catch (_) {
          // Keep status snapshot job lists if /api/jobs is absent.
        }
      } else {
        jobsError = 'PC server is running legacy mode (/ping & /cmd). Job queue requires GET /api/status.';
      }
    } catch (e) {
      jobsError = e.toString();
    } finally {
      loadingJobs = false;
      notifyListeners();
    }
  }

  Future<bool> cancelJob(String jobId) async {
    try {
      await api.cancelJob(jobId);
      setBanner('Cancelled job $jobId', success: true);
      await loadJobs();
      return true;
    } catch (e) {
      setBanner('Cancel job failed: $e', error: true);
      return false;
    }
  }

  Future<bool> retryJob(String jobId) async {
    try {
      await api.retryJob(jobId);
      setBanner('Retrying job $jobId', success: true);
      await loadJobs();
      return true;
    } catch (e) {
      setBanner('Retry job failed: $e', error: true);
      return false;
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
      _manualStopRequested = true;
      _listenTimer?.cancel();
      _restartTimer?.cancel();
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
    _listenTimer?.cancel();
    _restartTimer?.cancel();
    api.dispose();
    updater.dispose();
    voice.stopListening();
    voice.stopSpeaking();
    super.dispose();
  }
}
