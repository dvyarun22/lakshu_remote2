import 'package:flutter/material.dart';

import '../services/studio_controller.dart';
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

  static const List<String> _examples = [
    'Hi Lakshu, Photoshop open pannu',
    '12x36 folder open pannu',
    '8வது PSD Photoshop la open pannu',
    'Layers panel open pannu',
    'Moonu masks select pannu',
    '7878, 7883, 7890 photos mask la podu',
    'PSD save pannu',
    'JPG export pannu',
    'Album build pannu',
    'Undo pannu',
    'Next sheet po',
    'Stop automation',
  ];

  @override
  void dispose() {
    _manualCtrl.dispose();
    super.dispose();
  }

  void _sendManual() {
    final text = _manualCtrl.text.trim();
    if (text.isEmpty) return;
    FocusScope.of(context).unfocus();
    widget.ctrl.sendVoiceText(text);
    _manualCtrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final res = ctrl.lastVoiceResult;
    final busy = ctrl.isBusy('voice');

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        // Language selector + TTS toggle
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(
                title: 'Speech & Tamil Reply',
                subtitle: 'Supports Tamil, Tanglish, English & mixed commands',
              ),
              const SizedBox(height: 10),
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
              const SizedBox(height: 8),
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

        const SizedBox(height: 18),

        // Large Mic Button
        Center(
          child: Column(
            children: [
              GestureDetector(
                onTap: busy ? null : () => ctrl.toggleListening(),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: ctrl.listening ? 132 : 120,
                  height: ctrl.listening ? 132 : 120,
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
                        blurRadius: ctrl.listening ? 28 : 18,
                        spreadRadius: ctrl.listening ? 4 : 1,
                      ),
                    ],
                  ),
                  child: busy
                      ? const Center(
                          child: CircularProgressIndicator(color: Color(0xFF141108), strokeWidth: 3),
                        )
                      : Icon(
                          ctrl.listening ? Icons.stop_rounded : Icons.mic_rounded,
                          size: 56,
                          color: ctrl.listening ? Colors.white : const Color(0xFF141108),
                        ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                ctrl.listening
                    ? 'Listening... Tap to Stop'
                    : (busy ? 'Sending to POST /voice...' : 'Tap to Speak Command'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                ctrl.voiceStatusText,
                textAlign: TextAlign.center,
                style: const TextStyle(color: StudioColors.textSecondary, fontSize: 12.5),
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        if (ctrl.voiceError.isNotEmpty) ...[
          ErrorBanner(message: ctrl.voiceError),
          const SizedBox(height: 12),
        ],

        // Recognized text & Tamil assistant reply
        StudioCard(
          highlightGold: res != null && res.ok,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: SectionHeader(title: 'Voice Console'),
                  ),
                  if (res != null)
                    StatusPill(
                      label: res.ok ? 'Success' : 'Failed',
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
                ),
                child: Text(
                  ctrl.heardText.isEmpty ? 'No speech captured yet.' : ctrl.heardText,
                  style: const TextStyle(fontSize: 14, color: StudioColors.textPrimary),
                ),
              ),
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
                if (res.action.isNotEmpty || res.jobId.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      if (res.action.isNotEmpty)
                        StatusPill(label: 'Action: ${res.action}', color: StudioColors.info),
                      if (res.jobId.isNotEmpty)
                        StatusPill(label: 'Job: ${res.jobId}', color: StudioColors.goldBright),
                      if (res.usedLegacyFallback)
                        const StatusPill(label: 'Legacy /cmd', color: StudioColors.warning),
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

        // Manual text fallback
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(
                title: 'Manual Command Input',
                subtitle: 'Fallback when microphone is unavailable',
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
                        hintText: 'e.g. 7878, 7883 photos mask la podu',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: busy ? null : _sendManual,
                    child: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Example commands
        const SectionHeader(
          title: 'Quick Voice Commands',
          subtitle: 'Tap any phrase to send directly to POST /voice',
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _examples.map((phrase) {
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
