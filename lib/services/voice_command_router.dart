/// Smart Tamil / Tanglish / English voice command router for full PC & Photoshop control.
///
/// Never invents fake success: it produces concrete PC actions (POST /touch hotkeys,
/// POST /touch Unicode text dictation, Generative Fill prompt + Enter, or POST /voice).

enum VoiceTargetMode { auto, generativeFill, typeText, studioServer }

enum VoiceIntentKind {
  hotkey,
  typeText,
  generativeFill,
  studioAction,
  studioVoice,
}

class VoiceIntent {
  const VoiceIntent({
    required this.kind,
    required this.label,
    required this.replyTamil,
    this.keys = const [],
    this.text = '',
    this.actionName = '',
    this.allowLegacyFallback = false,
    this.pressEnterAfter = false,
    this.requiresConfirmation = false,
  });

  final VoiceIntentKind kind;
  final String label;
  final String replyTamil;
  final List<String> keys;
  final String text;
  final String actionName;
  final bool allowLegacyFallback;
  final bool pressEnterAfter;
  final bool requiresConfirmation;
}

class VoiceCommandRouter {
  VoiceCommandRouter._();

  /// Merges a new Android SpeechRecognizer chunk into the committed transcript
  /// without duplicating overlapping words, repeated tails, or cumulative replays.
  static String mergeTranscriptChunk(String committed, String incoming) {
    final base = committed.trim();
    final next = incoming.trim();
    if (base.isEmpty) return next;
    if (next.isEmpty) return base;

    final baseWords = base.split(RegExp(r'\s+'));
    final nextWords = next.split(RegExp(r'\s+'));
    final baseNorm = baseWords.map((w) => w.toLowerCase()).toList();
    final nextNorm = nextWords.map((w) => w.toLowerCase()).toList();

    // Case 1: Incoming chunk is a full cumulative replay starting with base.
    if (nextNorm.length >= baseNorm.length &&
        _sliceEquals(nextNorm, 0, baseNorm, 0, baseNorm.length)) {
      return next;
    }

    // Case 2: Incoming chunk is already at the end of base (stale duplicate final).
    if (baseNorm.length >= nextNorm.length &&
        _sliceEquals(
          baseNorm,
          baseNorm.length - nextNorm.length,
          nextNorm,
          0,
          nextNorm.length,
        )) {
      return base;
    }

    // Case 3: Word-level suffix/prefix overlap (e.g. "la change" + "change the bg").
    final maxOverlap = baseNorm.length < nextNorm.length ? baseNorm.length : nextNorm.length;
    for (var k = maxOverlap; k > 0; k--) {
      if (_sliceEquals(baseNorm, baseNorm.length - k, nextNorm, 0, k)) {
        final tail = nextWords.sublist(k);
        if (tail.isEmpty) return base;
        return '$base ${tail.join(' ')}';
      }
    }

    return '$base $next';
  }

  static bool _sliceEquals(
    List<String> a,
    int aStart,
    List<String> b,
    int bStart,
    int length,
  ) {
    for (var i = 0; i < length; i++) {
      if (a[aStart + i] != b[bStart + i]) return false;
    }
    return true;
  }

  static const Map<VoiceTargetMode, String> modeLabels = {
    VoiceTargetMode.auto: 'Auto (PC + Studio)',
    VoiceTargetMode.generativeFill: 'Generative Fill',
    VoiceTargetMode.typeText: 'Type on PC',
    VoiceTargetMode.studioServer: 'Studio Only',
  };

  /// Routes recognized speech according to the active target mode.
  static VoiceIntent route(
    String rawText, {
    VoiceTargetMode mode = VoiceTargetMode.auto,
  }) {
    final text = rawText.trim();
    if (text.isEmpty) {
      return const VoiceIntent(
        kind: VoiceIntentKind.studioVoice,
        label: 'Empty',
        replyTamil: 'எந்த வார்த்தையும் கேட்கல. மறுபடியும் சொல்லுங்க.',
      );
    }

    if (mode == VoiceTargetMode.generativeFill) {
      return VoiceIntent(
        kind: VoiceIntentKind.generativeFill,
        label: 'Generative Fill',
        text: _stripFillPrefix(text),
        pressEnterAfter: true,
        replyTamil: 'Generative Fill prompt போட்டு Generate பண்ணுறேன்.',
      );
    }

    if (mode == VoiceTargetMode.typeText) {
      return VoiceIntent(
        kind: VoiceIntentKind.typeText,
        label: 'Type on PC',
        text: _stripTypePrefix(text),
        pressEnterAfter: false,
        replyTamil: 'PC-ல focus ஆயிருக்கிற box-ல டைப் பண்ணுறேன்.',
      );
    }

    if (mode == VoiceTargetMode.studioServer) {
      return VoiceIntent(
        kind: VoiceIntentKind.studioVoice,
        label: 'Studio Voice',
        text: text,
        replyTamil: '',
      );
    }

    // ---- Auto Mode: Smart Tamil / Tanglish / English PC + Photoshop routing ----
    final s = text.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    bool has(List<String> patterns) => patterns.any((p) => s.contains(p));

    // 1. Explicit Generative Fill / Background prompt dictation
    final fillMatch = RegExp(
      r'^(?:generative fill|gen fill|generative|genfill|ஜெனரேட்டிவ் ஃபில்|ஜெனரேட்டிவ் ஃபுல்|ஜெனரேட்டிவ்|ஜெனரேட் பேக்ரவுண்ட்)\s*[:,-]?\s*(.+)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (fillMatch != null) {
      final prompt = (fillMatch.group(1) ?? '').trim();
      final cleaned = _stripFillSuffix(prompt);
      if (cleaned.isNotEmpty) {
        return VoiceIntent(
          kind: VoiceIntentKind.generativeFill,
          label: 'Generative Fill',
          text: cleaned,
          pressEnterAfter: true,
          replyTamil: 'Generative Fill-ல "$cleaned" போட்டு Generate பண்ணுறேன்.',
        );
      }
    }

    // 2. Explicit Type / Write dictation into any focused PC input box
    final typeMatch = RegExp(
      r'^(?:type|write|enter text|dictate|டைப் பண்ணு|டைப்|எழுது)\s*[:,-]?\s*(.+)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (typeMatch != null) {
      final content = (typeMatch.group(1) ?? '').trim();
      if (content.isNotEmpty) {
        return VoiceIntent(
          kind: VoiceIntentKind.typeText,
          label: 'Type Text',
          text: content,
          pressEnterAfter: false,
          replyTamil: 'டைப் பண்ணுறேன்: "$content"',
        );
      }
    }

    // 2b. Direct Studio Album Build commands (bypasses PC /voice 400 errors!)
    if (has([
      'one click album',
      'one-click album',
      'one click',
      'full album',
      'முழு ஆல்பம்',
      'ஒன் கிளிக்',
    ])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.studioAction,
        label: 'One-Click Album',
        actionName: 'one_click',
        allowLegacyFallback: true,
        replyTamil: 'One-Click முழு ஆல்பம் பில்ட் தொடங்குறேன்.',
      );
    }

    if (has([
      'build all',
      'build album',
      'album build',
      'album ready',
      'build sheet',
      'build pannu',
      'ready pannu',
      'ஆல்பம் பில்ட்',
      'ஆல்பம் பில்',
      'ஆல்பம் ரெடி',
      'பில்ட் ஆல்',
      'ஷீட் பில்ட்',
    ])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.studioAction,
        label: 'Build All Sheets',
        actionName: 'build_all',
        allowLegacyFallback: true,
        replyTamil: 'ஆல்பம் ஷீட்ஸ் பில்ட் தொடங்குறேன்.',
      );
    }

    if (has([
      'auto psd',
      'auto p s d',
      'auto template',
      'ஆட்டோ பிஎஸ்டி',
      'ஆட்டோ பி எஸ் டி',
      'ஆட்டோ psd',
    ])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.studioAction,
        label: 'Auto PSD',
        actionName: 'auto_psd',
        allowLegacyFallback: true,
        replyTamil: 'Auto PSD ஓபன் பண்ணுறேன்.',
      );
    }

    if (has([
      'place in ps',
      'place photos',
      'place photo',
      'mask la podu',
      'mask-la podu',
      'போட்டோ பிளேஸ்',
      'மாஸ்க்ல போடு',
      'பிளேஸ் பண்ணு',
    ])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.studioAction,
        label: 'Place Photos in PS',
        actionName: 'place_selected_or_default',
        allowLegacyFallback: true,
        replyTamil: 'செலக்ட் பண்ண போட்டோக்களை Photoshop-ல பிளேஸ் பண்ணுறேன்.',
      );
    }

    if (has(['save psd+jpg', 'save psd and jpg', 'save sheet', 'psd save', 'சேவ் பிஎஸ்டி', 'எக்ஸ்போர்ட் ஜேபிஜி', 'jpg export'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.studioAction,
        label: 'Save PSD+JPG',
        actionName: 'save',
        allowLegacyFallback: true,
        replyTamil: 'PSD மற்றும் JPG சேவ் பண்ணுறேன்.',
      );
    }

    if (has(['stop automation', 'emergency stop', 'ஆட்டோமேஷன் நிறுத்து', 'நிறுத்து'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.studioAction,
        label: 'Emergency Stop',
        actionName: 'emergency_stop',
        replyTamil: 'ஆட்டோமேஷனை உடனே நிறுத்துறேன்.',
      );
    }

    // 3. Save a Copy (Ctrl+Alt+S in Photoshop)
    if (has([
      'save as copy',
      'save a copy',
      'save copy',
      'copy save',
      'காப்பி சேவ்',
      'சேவ் அஸ் காப்பி',
      'ctrl alt s',
      'control alt s',
      'alt ctrl s',
      'alt control s',
    ])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Save a Copy (Ctrl+Alt+S)',
        keys: ['ctrl', 'alt', 's'],
        replyTamil: 'Save a Copy (Ctrl+Alt+S) open பண்ணுறேன்.',
      );
    }

    // 4. Save As / Save Original / Shift+Ctrl+S
    if (has([
      'save as original',
      'save original',
      'original save',
      'ஒரிஜினல் சேவ்',
      'சேவ் அஸ் ஒரிஜினல்',
      'save as',
      'சேவ் அஸ்',
      'shift ctrl s',
      'shift control s',
      'ctrl shift s',
      'control shift s',
      'ஷிப்ட் கண்ட்ரோல் எஸ்',
      'கண்ட்ரோல் ஷிப்ட் எஸ்',
    ])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Save As (Ctrl+Shift+S)',
        keys: ['ctrl', 'shift', 's'],
        replyTamil: 'Save As (Ctrl+Shift+S) open பண்ணுறேன்.',
      );
    }

    // 5. Simple Save (Ctrl+S)
    if (has(['ctrl s', 'control s', 'கண்ட்ரோல் எஸ்']) ||
        (has(['save', 'சேவ்']) && !has(['auto', 'build', 'psd+jpg', 'all']))) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Save (Ctrl+S)',
        keys: ['ctrl', 's'],
        replyTamil: 'Save (Ctrl+S) அழுத்துறேன்.',
      );
    }

    // 6. Undo / Redo
    if (has(['redo', 'ரீடூ', 'ctrl shift z', 'control shift z', 'ctrl y'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Redo (Ctrl+Shift+Z)',
        keys: ['ctrl', 'shift', 'z'],
        replyTamil: 'Redo பண்ணுறேன்.',
      );
    }
    if (has(['undo', 'அன்டூ', 'ctrl z', 'control z', 'பின்னாடி போ'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Undo (Ctrl+Z)',
        keys: ['ctrl', 'z'],
        replyTamil: 'Undo பண்ணுறேன்.',
      );
    }

    // 7. Layers panel (F7)
    if (has(['layers panel', 'layer panel', 'open layers', 'layers open', 'f7', 'லேயர்ஸ்'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Layers Panel (F7)',
        keys: ['f7'],
        replyTamil: 'Layers panel (F7) open பண்ணுறேன்.',
      );
    }

    // 8. Editing hotkeys
    if (has(['free transform', 'transform', 'டிரான்ஸ்பார்ம்', 'ctrl t'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Free Transform (Ctrl+T)',
        keys: ['ctrl', 't'],
        replyTamil: 'Free Transform (Ctrl+T) open பண்ணுறேன்.',
      );
    }
    if (has(['deselect', 'ctrl d', 'டீசெலக்ட்'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Deselect (Ctrl+D)',
        keys: ['ctrl', 'd'],
        replyTamil: 'Deselect (Ctrl+D) பண்ணுறேன்.',
      );
    }
    if (has(['select all', 'ctrl a', 'ஆல் செலக்ட்'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Select All (Ctrl+A)',
        keys: ['ctrl', 'a'],
        replyTamil: 'Select All (Ctrl+A) பண்ணுறேன்.',
      );
    }
    if (has(['fit screen', 'zoom fit', 'ctrl 0', 'ஃபிட் ஸ்க்ரீன்'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Fit Screen (Ctrl+0)',
        keys: ['ctrl', '0'],
        replyTamil: 'Fit Screen (Ctrl+0) பண்ணுறேன்.',
      );
    }
    if (has(['zoom in', 'ஜூம் இன்', 'ctrl +'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Zoom In (Ctrl+=)',
        keys: ['ctrl', '='],
        replyTamil: 'Zoom In பண்ணுறேன்.',
      );
    }
    if (has(['zoom out', 'ஜூம் அவுட்', 'ctrl -'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Zoom Out (Ctrl+-)',
        keys: ['ctrl', '-'],
        replyTamil: 'Zoom Out பண்ணுறேன்.',
      );
    }
    if (has(['new layer', 'புது லேயர்', 'ctrl shift n'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'New Layer (Ctrl+Shift+N)',
        keys: ['ctrl', 'shift', 'n'],
        replyTamil: 'New Layer உருவாக்குறேன்.',
      );
    }
    if (has(['merge visible', 'flatten', 'லேயர் மெர்ஜ்'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Merge Visible (Ctrl+Shift+E)',
        keys: ['ctrl', 'shift', 'e'],
        replyTamil: 'Merge Visible (Ctrl+Shift+E) பண்ணுறேன்.',
      );
    }
    if (has(['copy pannu', 'ctrl c', 'காப்பி பண்ணு']) || s == 'copy') {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Copy (Ctrl+C)',
        keys: ['ctrl', 'c'],
        replyTamil: 'Copy (Ctrl+C) பண்ணுறேன்.',
      );
    }
    if (has(['paste pannu', 'ctrl v', 'பேஸ்ட் பண்ணு']) || s == 'paste') {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Paste (Ctrl+V)',
        keys: ['ctrl', 'v'],
        replyTamil: 'Paste (Ctrl+V) பண்ணுறேன்.',
      );
    }
    if (has(['cut pannu', 'ctrl x', 'கட் பண்ணு']) || s == 'cut') {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Cut (Ctrl+X)',
        keys: ['ctrl', 'x'],
        replyTamil: 'Cut (Ctrl+X) பண்ணுறேன்.',
      );
    }

    // 9. Basic navigation / dialog keys
    if (s == 'enter' || s == 'ok' || s == 'generate' || s == 'ஜெனரேட்' || s == 'அனுப்பு' || has(['press enter', 'enter pannu'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Enter',
        keys: ['enter'],
        replyTamil: 'Enter அழுத்துறேன்.',
      );
    }
    if (s == 'escape' || s == 'esc' || s == 'cancel' || has(['press escape', 'கேன்சல்'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Escape',
        keys: ['esc'],
        replyTamil: 'Escape அழுத்துறேன்.',
      );
    }
    if (s == 'tab' || has(['next field', 'டேப்'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Tab',
        keys: ['tab'],
        replyTamil: 'Tab அழுத்துறேன்.',
      );
    }
    if (s == 'backspace' || has(['delete text', 'பேக்ஸ்பேஸ்'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Backspace',
        keys: ['backspace'],
        replyTamil: 'Backspace அழுத்துறேன்.',
      );
    }
    if (s == 'delete' || has(['delete key', 'டெலீட்'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Delete',
        keys: ['delete'],
        replyTamil: 'Delete அழுத்துறேன்.',
      );
    }

    // 10. Windows OS control hotkeys
    if (has(['alt tab', 'switch window', 'next window', 'விண்டோ மாத்து', 'ஆல்ட் டேப்'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Switch Window (Alt+Tab)',
        keys: ['alt', 'tab'],
        replyTamil: 'அடுத்த window-க்கு மாத்துறேன்.',
      );
    }
    if (has(['show desktop', 'desktop kaattu', 'டெஸ்க்டாப்'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Show Desktop (Win+D)',
        keys: ['win', 'd'],
        replyTamil: 'Desktop காட்டுறேன்.',
      );
    }
    if (has(['maximize window', 'பெருசாக்கு'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Maximize Window (Win+Up)',
        keys: ['win', 'up'],
        replyTamil: 'Window maximize பண்ணுறேன்.',
      );
    }
    if (has(['minimize window', 'சின்னதாக்கு'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Minimize Window (Win+Down)',
        keys: ['win', 'down'],
        replyTamil: 'Window minimize பண்ணுறேன்.',
      );
    }
    if (has(['open run', 'run dialog', 'win r'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Run Dialog (Win+R)',
        keys: ['win', 'r'],
        replyTamil: 'Run dialog open பண்ணுறேன்.',
      );
    }
    if (has(['task manager', 'டாஸ்க் மேனேஜர்'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Task Manager',
        keys: ['ctrl', 'shift', 'esc'],
        replyTamil: 'Task Manager open பண்ணுறேன்.',
      );
    }
    if (has(['close window', 'close app', 'alt f4', 'விண்டோ க்ளோஸ்'])) {
      return const VoiceIntent(
        kind: VoiceIntentKind.hotkey,
        label: 'Close Window (Alt+F4)',
        keys: ['alt', 'f4'],
        requiresConfirmation: true,
        replyTamil: 'தற்போதைய window-ஐ க்ளோஸ் பண்ணவா (Alt+F4)?',
      );
    }

    // Default: forward full clean transcript to PC POST /voice
    return VoiceIntent(
      kind: VoiceIntentKind.studioVoice,
      label: 'Studio Voice',
      text: text,
      replyTamil: '',
    );
  }

  static String _stripFillPrefix(String raw) {
    return raw
        .replaceFirst(
          RegExp(
            r'^(?:generative fill|gen fill|generative|genfill|ஜெனரேட்டிவ் ஃபில்|ஜெனரேட்டிவ் ஃபுல்|ஜெனரேட்டிவ்)\s*[:,-]?\s*',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
  }

  static String _stripFillSuffix(String raw) {
    return raw
        .replaceFirst(
          RegExp(
            r'\s*(?:generate pannu|background create pannu|podu|போடு|ஜெனரேட் பண்ணு)$',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
  }

  static String _stripTypePrefix(String raw) {
    return raw
        .replaceFirst(
          RegExp(
            r'^(?:type|write|enter text|dictate|டைப் பண்ணு|டைப்|எழுது)\s*[:,-]?\s*',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
  }
}
