import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/studio_controller.dart';
import '../services/voice_command_router.dart';
import '../services/voice_service.dart';
import '../theme/studio_theme.dart';
import '../widgets/common_widgets.dart';

class VoiceControlScreen extends StatefulWidget {
  const VoiceControlScreen({super.key, required this.ctrl});

  final StudioController ctrl;

  @override
  State<VoiceControlScreen> createState() => _VoiceControlScreenState();
}

class _VoiceControlScreenState extends State<VoiceControlScreen> {
  final TextEditingController _manualCtrl = TextEditingController();

  static const List<String> _pcExamples = [
    'Save As (Ctrl+Shift+S)',
    'Save a Copy (Ctrl+Alt+S)',
    'Undo pannu',
    'Layers panel open pannu',
    'Generative fill temple sunset bokeh background',
    'Switch window',
    'Enter',
    'Escape',
    'Auto PSD',
    'Build all sheets',
    '7878, 7883, 7890 photos mask la podu',
    'Stop automation',
  ];

  @override
  void dispose() {
    _manualCtrl.dispose();
    super.dispose();
  }

  void _sendManual({VoiceTargetMode? overrideMode}) {
    final text = _manualCtrl.text.trim();
    if (text.isEmpty) return;
    FocusScope.of(context).unfocus();
    widget.ctrl.sendVoiceText(text, overrideMode: overrideMode);
    _manualCtrl.clear();
  }

  String _modeKey(VoiceTargetMode m) {
    switch (m) {
      case VoiceTargetMode.auto:
        return 'auto';
      case VoiceTargetMode.generativeFill:
        return 'generativeFill';
      case VoiceTargetMode.typeText:
        return 'typeText';
      case VoiceTargetMode.studioServer:
        return 'studioServer';
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final res = ctrl.lastVoiceResult;
    final busy = ctrl.isBusy('voice');
    final targetMode = ctrl.voiceTargetMode;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        // Big Continuous Toggle Mic Hero (first thing visible on screen!)
        Center(
          child: Column(
            children: [
              GestureDetector(
                onTap: busy ? null : () => ctrl.toggleListening(),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: ctrl.listening ? 136 : 122,
                  height: ctrl.listening ? 136 : 122,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      colors: ctrl.listening
                          ? [StudioColors.danger, const Color(0xFF991B1B)]
                          : [StudioColors.goldBright, StudioColors.goldMuted],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: (ctrl.listening ? StudioColors.danger : StudioColors.gold).withOpacity(0.45),
                        blurRadius: ctrl.listening ? 30 : 18,
                        spreadRadius: ctrl.listening ? 5 : 1,
                      ),
                    ],
                  ),
                  child: busy
                      ? const Center(
                          child: CircularProgressIndicator(color: Color(0xFF141108), strokeWidth: 3),
                        )
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              ctrl.listening ? Icons.stop_rounded : Icons.mic_rounded,
                              size: 52,
                              color: ctrl.listening ? Colors.white : const Color(0xFF141108),
                            ),
                            if (ctrl.listening)
                              Text(
                                ctrl.formattedListenDuration,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                          ],
                        ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                ctrl.listening
                    ? 'MIC ON — Tap Again to Stop & Send'
                    : (busy ? 'Sending command...' : 'Tap Once to Start Mic'),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: ctrl.listening ? StudioColors.danger : StudioColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                ctrl.voiceStatusText,
                textAlign: TextAlign.center,
                style: const TextStyle(color: StudioColors.textSecondary, fontSize: 12.5),
              ),
              if (ctrl.listening) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: ctrl.clearVoiceTranscript,
                      icon: const Icon(Icons.backspace_outlined, size: 16),
                      label: const Text('Clear'),
                    ),
                    FilledButton.icon(
                      onPressed: ctrl.heardText.trim().isEmpty
                          ? null
                          : () => ctrl.sendCurrentTranscript(keepListening: false),
                      icon: const Icon(Icons.send_rounded, size: 16),
                      label: const Text('Stop & Send'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 16),

        if (ctrl.voiceError.isNotEmpty) ...[
          ErrorBanner(message: ctrl.voiceError),
          const SizedBox(height: 12),
        ],

        // Target Mode Selector (All PC / Generative Fill / Type / Studio)
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(
                title: 'Voice Target Mode',
                subtitle: 'Control Photoshop Generative Fill, Save As, any PC input box, or Album Studio',
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: VoiceCommandRouter.modeLabels.entries.map((e) {
                  final selected = targetMode == e.key;
                  return ChoiceChip(
                    label: Text(e.value),
                    selected: selected,
                    selectedColor: StudioColors.gold,
                    labelStyle: TextStyle(
                      color: selected ? const Color(0xFF141108) : StudioColors.textPrimary,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                    onSelected: (_) => ctrl.savePreferences(
                      ctrl.prefs.copyWith(voiceTargetMode: _modeKey(e.key)),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeColor: StudioColors.goldBright,
                title: const Text('Keep Mic ON until I tap Stop', style: TextStyle(fontSize: 13.5)),
                subtitle: const Text(
                  'Recommended: pauses won’t cut off your Tamil/English sentence',
                  style: TextStyle(fontSize: 11.5, color: StudioColors.textSecondary),
                ),
                value: ctrl.prefs.voiceManualStop,
                onChanged: (v) => ctrl.savePreferences(ctrl.prefs.copyWith(voiceManualStop: v)),
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Recognized text & Tamil assistant reply
        StudioCard(
          highlightGold: res != null && res.ok,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(child: SectionHeader(title: 'Voice Console')),
                  if (res != null)
                    StatusPill(
                      label: res.ok ? 'Success' : 'Retry',
                      color: res.ok ? StudioColors.success : StudioColors.danger,
                      icon: res.ok ? Icons.check_circle_outline : Icons.error_outline,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              const Text('Recognized text', style: TextStyle(color: StudioColors.textMuted, fontSize: 11.5)),
              const SizedBox(height: 3),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: StudioColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: ctrl.listening ? StudioColors.danger.withOpacity(0.6) : StudioColors.border,
                  ),
                ),
                child: Text(
                  ctrl.heardText.isEmpty ? 'No speech captured yet.' : ctrl.heardText,
                  style: const TextStyle(fontSize: 14.5, color: StudioColors.textPrimary),
                ),
              ),
              // Quick retry actions if PC server didn't recognize a free-form prompt
              if (ctrl.heardText.isNotEmpty && !ctrl.listening) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: ctrl.heardText));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Copied recognized text')),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Copy'),
                    ),
                    OutlinedButton.icon(
                      onPressed: busy ? null : () => ctrl.typeTextOnPc(ctrl.heardText, pressEnterAfter: false),
                      icon: const Icon(Icons.keyboard_outlined, size: 16),
                      label: const Text('Type on PC'),
                    ),
                    FilledButton.icon(
                      onPressed: busy ? null : () => ctrl.typeTextOnPc(ctrl.heardText, pressEnterAfter: true),
                      icon: const Icon(Icons.auto_awesome, size: 16),
                      label: const Text('Gen Fill + Enter'),
                    ),
                    OutlinedButton.icon(
                      onPressed: busy ? null : () => ctrl.runLegacyCommand('build_all', 'Build All Sheets'),
                      icon: const Icon(Icons.grid_view_rounded, size: 16),
                      label: const Text('Build All'),
                    ),
                    OutlinedButton.icon(
                      onPressed: busy ? null : () => ctrl.runLegacyCommand('one_click', 'One-Click Album'),
                      icon: const Icon(Icons.bolt_rounded, size: 16),
                      label: const Text('One-Click Album'),
                    ),
                  ],
                ),
              ],
              if (res != null) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Assistant Reply (Tamil)',
                        style: TextStyle(color: StudioColors.gold, fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (res.replyTamil.isNotEmpty)
                      TextButton.icon(
                        onPressed: () => ctrl.voice.speakTamil(res.replyTamil),
                        icon: const Icon(Icons.volume_up_rounded, size: 18),
                        label: const Text('Speak'),
                      ),
                  ],
                ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: StudioColors.goldSoft,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: StudioColors.borderGold),
                  ),
                  child: Text(
                    res.replyTamil.isNotEmpty
                        ? res.replyTamil
                        : (res.replyEnglish.isNotEmpty ? res.replyEnglish : 'Status: ${res.status}'),
                    style: const TextStyle(fontSize: 14.5, color: StudioColors.textPrimary),
                  ),
                ),
                if (res.status == 'needs_local_confirm' && res.action.startsWith('hotkey:')) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: ctrl.clearVoiceTranscript,
                          icon: const Icon(Icons.close),
                          label: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(backgroundColor: StudioColors.danger, foregroundColor: Colors.white),
                          onPressed: () async {
                            final keys = res.action.substring(7).split('+');
                            await ctrl.api.sendTouch({'type': 'hotkey', 'keys': keys});
                            ctrl.setBanner('Sent ${keys.join('+').toUpperCase()}', success: true);
                          },
                          icon: const Icon(Icons.check),
                          label: const Text('Confirm Close'),
                        ),
                      ),
                    ],
                  ),
                ],
                if (res.requiresConfirmation && res.confirmId.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => ctrl.respondToConfirmation(
                            confirmId: res.confirmId,
                            actionId: res.actionId,
                            targetKey: res.targetKey,
                            approved: false,
                          ),
                          icon: const Icon(Icons.close),
                          label: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () => ctrl.respondToConfirmation(
                            confirmId: res.confirmId,
                            actionId: res.actionId,
                            targetKey: res.targetKey,
                            approved: true,
                          ),
                          icon: const Icon(Icons.check),
                          label: const Text('Confirm'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Language & TTS Card
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(title: 'Speech Language & Tamil TTS'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: VoiceService.localeLabels.entries.map((e) {
                  final selected = ctrl.prefs.voiceLocale == e.key;
                  return ChoiceChip(
                    label: Text(e.value),
                    selected: selected,
                    selectedColor: StudioColors.gold,
                    labelStyle: TextStyle(
                      color: selected ? const Color(0xFF141108) : StudioColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                    onSelected: (_) => ctrl.savePreferences(ctrl.prefs.copyWith(voiceLocale: e.key)),
                  );
                }).toList(),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeColor: StudioColors.goldBright,
                title: const Text('Speak reply_tamil aloud (Tamil TTS)', style: TextStyle(fontSize: 13.5)),
                subtitle: Text(
                  'Voice engine: ${ctrl.voice.activeTtsLanguage}',
                  style: const TextStyle(fontSize: 11.5, color: StudioColors.textSecondary),
                ),
                value: ctrl.prefs.ttsEnabled,
                onChanged: (v) => ctrl.savePreferences(ctrl.prefs.copyWith(ttsEnabled: v)),
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Manual text fallback
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(
                title: 'Manual Command Input',
                subtitle: 'Type a command or Generative Fill prompt directly',
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _manualCtrl,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendManual(),
                      decoration: const InputDecoration(
                        hintText: 'e.g. temple sunset background / save as copy',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: busy ? null : () => _sendManual(),
                    child: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        const SectionHeader(
          title: 'Quick All-PC Voice Commands',
          subtitle: 'Tap any command to run immediately',
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _pcExamples.map((phrase) {
            return ActionChip(
              backgroundColor: StudioColors.surfaceElevated,
              side: const BorderSide(color: StudioColors.border),
              label: Text(phrase, style: const TextStyle(fontSize: 12, color: StudioColors.textPrimary)),
              onPressed: busy ? null : () => ctrl.sendVoiceText(phrase),
            );
          }).toList(),
        ),
      ],
    );
  }
}
