import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const LakshuApp());
}

class LakshuApp extends StatelessWidget {
  const LakshuApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Lakshu Studio',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFF5C542),
          brightness: Brightness.dark,
        ),
      ),
      home: const RemoteHome(),
    );
  }
}

class RemoteHome extends StatefulWidget {
  const RemoteHome({super.key});

  @override
  State<RemoteHome> createState() => _RemoteHomeState();
}

class _RemoteHomeState extends State<RemoteHome> {
  final TextEditingController _hostCtrl = TextEditingController();
  final TextEditingController _tokenCtrl = TextEditingController();
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _speechReady = false;
  bool _listening = false;
  String _heard = '';
  String _status = 'PC address kudunga (More > Phone Remote)';
  Color _statusColor = Colors.white70;

  static const List<List<String>> _buttons = [
    ['Auto PSD', 'auto_psd'],
    ['Place in PS', 'place'],
    ['Build All Sheets', 'build_all'],
    ['Save PSD+JPG', 'save'],
    ['Undo', 'undo'],
    ['One-Click Album', 'one_click'],
  ];

  @override
  void initState() {
    super.initState();
    _loadHost();
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadHost() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final h = prefs.getString('host') ?? '';
      final t = prefs.getString('token') ?? '';
      if (mounted) {
        setState(() {
          _hostCtrl.text = h;
          _tokenCtrl.text = t;
        });
      }
    } catch (_) {}
  }

  Future<void> _saveHost() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('host', _hostCtrl.text.trim());
      await prefs.setString('token', _tokenCtrl.text.trim());
    } catch (_) {}
  }

  void _setStatus(String text, Color color) {
    if (!mounted) return;
    setState(() {
      _status = text;
      _statusColor = color;
    });
  }

  Uri? _uri(String path) {
    var h = _hostCtrl.text.trim();
    if (h.isEmpty) return null;
    if (!h.startsWith('http://') && !h.startsWith('https://')) h = 'http://$h';
    if (h.endsWith('/')) h = h.substring(0, h.length - 1);
    return Uri.tryParse('$h$path');
  }

  Future<void> _ping() async {
    final u = _uri('/ping');
    if (u == null) {
      _setStatus('PC address kudunga', Colors.orangeAccent);
      return;
    }
    await _saveHost();
    try {
      final r = await http.get(u, headers: {'X-Token': _tokenCtrl.text.trim()}).timeout(const Duration(seconds: 5));
      if (r.statusCode == 200) {
        _setStatus('PC connected ✔', Colors.greenAccent);
      } else {
        _setStatus(r.statusCode == 401 ? 'PIN thappu' : 'PC reply: ${r.statusCode}', Colors.orangeAccent);
      }
    } catch (e) {
      _setStatus('PC connect aagala: $e', Colors.redAccent);
    }
  }

  Future<void> _send(String command, {String text = ''}) async {
    final u = _uri('/cmd');
    if (u == null) {
      _setStatus('PC address kudunga', Colors.orangeAccent);
      return;
    }
    await _saveHost();
    _setStatus('Anuppuren: $command ...', Colors.amber);
    try {
      final r = await http
          .post(
            u,
            headers: {
              'Content-Type': 'application/json',
              'X-Token': _tokenCtrl.text.trim(),
            },
            body: jsonEncode({'command': command, 'text': text}),
          )
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 200) {
        _setStatus('Done: $command ✔', Colors.greenAccent);
      } else {
        _setStatus('Failed ($command): ${r.statusCode}', Colors.redAccent);
      }
    } catch (e) {
      _setStatus('Error: $e', Colors.redAccent);
    }
  }

  String? _matchVoice(String t) {
    final s = t.toLowerCase();
    bool has(List<String> k) => k.any((w) => s.contains(w));
    if (has(['auto psd', 'auto p s d', 'ஆட்டோ'])) return 'auto_psd';
    if (has(['build all', 'build this all', 'பில்டு'])) return 'build_all';
    if (has(['place', 'பிளேஸ்'])) return 'place';
    if (has(['save', 'சேவ்'])) return 'save';
    if (has(['undo', 'அன்டூ'])) return 'undo';
    if (has(['one click', 'ஒன் கிளிக்'])) return 'one_click';
    return null;
  }

  Future<void> _toggleListen() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    if (!_speechReady) {
      try {
        _speechReady = await _speech.initialize(
          onError: (e) => _setStatus('Voice error: ${e.errorMsg}', Colors.redAccent),
          onStatus: (s) {
            if ((s == 'done' || s == 'notListening') && mounted) {
              setState(() => _listening = false);
            }
          },
        );
      } catch (e) {
        _speechReady = false;
      }
    }
    if (!_speechReady) {
      _setStatus('Microphone permission / speech service illa', Colors.redAccent);
      return;
    }
    setState(() {
      _listening = true;
      _heard = '';
    });
    await _speech.listen(
      localeId: 'en_IN',
      listenOptions: stt.SpeechListenOptions(partialResults: true),
      onResult: (res) {
        if (!mounted) return;
        setState(() => _heard = res.recognizedWords);
        if (res.finalResult) {
          final cmd = _matchVoice(res.recognizedWords);
          if (cmd != null) {
            _send(cmd, text: res.recognizedWords);
          } else {
            _setStatus('Puriyala: "${res.recognizedWords}"', Colors.orangeAccent);
          }
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Lakshu Studio Remote')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _hostCtrl,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'PC address (IP:port)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: _ping, child: const Text('Connect')),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _tokenCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'PIN (PC app: More > Phone Remote)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Text(_status, style: TextStyle(color: _statusColor)),
              const SizedBox(height: 12),
              Expanded(
                child: GridView.count(
                  crossAxisCount: 2,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 2.4,
                  children: [
                    for (final b in _buttons)
                      FilledButton.tonal(
                        onPressed: () => _send(b[1]),
                        child: Text(b[0], textAlign: TextAlign.center),
                      ),
                  ],
                ),
              ),
              if (_heard.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('🎤 $_heard', textAlign: TextAlign.center),
                ),
              SizedBox(
                height: 64,
                child: FilledButton.icon(
                  onPressed: _toggleListen,
                  icon: Icon(_listening ? Icons.stop : Icons.mic),
                  label: Text(_listening ? 'Listening... (tap to stop)' : 'Voice command'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
