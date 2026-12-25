import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

/// Handles Tamil / Tanglish / English speech recognition and Tamil TTS output.
class VoiceService {
  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();

  bool _speechReady = false;
  bool _ttsReady = false;
  List<stt.LocaleName> _locales = const [];
  String _activeTtsLang = 'ta-IN';

  bool get isListening => _speech.isListening;
  List<stt.LocaleName> get availableLocales => _locales;
  String get activeTtsLanguage => _activeTtsLang;

  static const Map<String, String> localeLabels = {
    'ta_IN': 'Tamil (தமிழ்)',
    'en_IN': 'Tanglish / English (India)',
    'en_US': 'English (US)',
  };

  Future<bool> ensureSpeechReady({
    void Function(String error)? onError,
    void Function(String status)? onStatus,
  }) async {
    if (_speechReady) return true;
    try {
      _speechReady = await _speech.initialize(
        onError: (e) => onError?.call(e.errorMsg),
        onStatus: (s) => onStatus?.call(s),
      );
      if (_speechReady) {
        try {
          _locales = await _speech.locales();
        } catch (_) {
          _locales = const [];
        }
      }
    } catch (_) {
      _speechReady = false;
    }
    return _speechReady;
  }

  /// Resolves the best available recognition locale from installed speech packs.
  String resolveLocaleId(String preferred) {
    if (_locales.isEmpty) return preferred;
    final prefNorm = preferred.replaceAll('-', '_').toLowerCase();
    for (final l in _locales) {
      if (l.localeId.replaceAll('-', '_').toLowerCase() == prefNorm) {
        return l.localeId;
      }
    }
    if (prefNorm.startsWith('ta')) {
      for (final l in _locales) {
        if (l.localeId.toLowerCase().startsWith('ta')) return l.localeId;
      }
    }
    for (final l in _locales) {
      if (l.localeId.toLowerCase().startsWith('en_in') ||
          l.localeId.toLowerCase().startsWith('en-in')) {
        return l.localeId;
      }
    }
    return preferred;
  }

  Future<void> listen({
    required String localeId,
    required void Function(String words, bool isFinal) onResult,
    bool continuous = true,
  }) async {
    final resolved = resolveLocaleId(localeId);
    await _speech.listen(
      localeId: resolved,
      listenFor: continuous ? const Duration(minutes: 5) : const Duration(seconds: 30),
      pauseFor: continuous ? const Duration(seconds: 15) : const Duration(seconds: 4),
      listenOptions: stt.SpeechListenOptions(
        partialResults: true,
        cancelOnError: false,
        listenMode: continuous ? stt.ListenMode.dictation : stt.ListenMode.confirmation,
      ),
      onResult: (res) => onResult(res.recognizedWords, res.finalResult),
    );
  }

  Future<void> stopListening() async {
    try {
      await _speech.stop();
    } catch (_) {}
  }

  Future<void> cancelListening() async {
    try {
      await _speech.cancel();
    } catch (_) {}
  }

  Future<void> ensureTtsReady() async {
    if (_ttsReady) return;
    try {
      await _tts.setVolume(1.0);
      await _tts.setSpeechRate(0.48);
      await _tts.setPitch(1.0);

      final isTamilAvailable = await _tts.isLanguageAvailable('ta-IN');
      if (isTamilAvailable == true || isTamilAvailable == 1) {
        _activeTtsLang = 'ta-IN';
      } else {
        final isEnIn = await _tts.isLanguageAvailable('en-IN');
        _activeTtsLang = (isEnIn == true || isEnIn == 1) ? 'en-IN' : 'en-US';
      }
      await _tts.setLanguage(_activeTtsLang);
      _ttsReady = true;
    } catch (_) {
      _ttsReady = false;
    }
  }

  Future<void> speakTamil(String text) async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    await ensureTtsReady();
    try {
      await _tts.stop();
      await _tts.speak(clean);
    } catch (_) {}
  }

  Future<void> stopSpeaking() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }

  /// Preserved legacy local keyword matcher (used ONLY when PC server is in legacy /cmd mode).
  static String? matchLegacyCommand(String text) {
    final s = text.toLowerCase();
    bool has(List<String> k) => k.any(s.contains);
    if (has(['auto psd', 'auto p s d', 'ஆட்டோ'])) return 'auto_psd';
    if (has(['build all', 'build this all', 'build pannu', 'பில்டு'])) return 'build_all';
    if (has(['place', 'பிளேஸ்', 'mask la podu'])) return 'place';
    if (has(['save', 'சேவ்'])) return 'save';
    if (has(['undo', 'அன்டூ'])) return 'undo';
    if (has(['one click', 'ஒன் கிளிக்'])) return 'one_click';
    return null;
  }
}
