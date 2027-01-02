import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakshu_remote/main.dart';
import 'package:lakshu_remote/models/flipbook_models.dart';
import 'package:lakshu_remote/models/studio_models.dart';
import 'package:lakshu_remote/screens/flipbook_showcase_screen.dart';
import 'package:lakshu_remote/services/api_client.dart';
import 'package:lakshu_remote/services/flipbook_service.dart';
import 'package:lakshu_remote/services/screen_coords.dart';
import 'package:lakshu_remote/services/storage_service.dart';
import 'package:lakshu_remote/services/studio_controller.dart';
import 'package:lakshu_remote/services/update_service.dart';
import 'package:lakshu_remote/services/voice_command_router.dart';
import 'package:lakshu_remote/services/voice_service.dart';

class _MemoryStorage extends StorageService {
  ConnectionConfig _cfg = const ConnectionConfig();
  UiPreferences _prefs = const UiPreferences();
  Set<String> _hidden = {};

  @override
  Future<ConnectionConfig> loadConnectionConfig() async => _cfg;

  @override
  Future<void> saveConnectionConfig(ConnectionConfig cfg) async {
    _cfg = cfg;
  }

  @override
  Future<UiPreferences> loadUiPreferences() async => _prefs;

  @override
  Future<void> saveUiPreferences(UiPreferences p) async {
    _prefs = p;
  }

  @override
  Future<Set<String>> loadHiddenPhotoPaths() async => Set<String>.from(_hidden);

  @override
  Future<void> saveHiddenPhotoPaths(Set<String> paths) async {
    _hidden = Set<String>.from(paths);
  }
}

void main() {
  group('ConnectionConfig', () {
    test('normalizes Tailscale IP with port and prefers Tailscale', () {
      const cfg = ConnectionConfig(
        tailscaleIp: '100.64.10.20',
        lanIp: '192.168.1.50',
        port: 8765,
        preferredMode: ConnectionMode.tailscale,
      );
      expect(cfg.activeBaseUrl, 'http://100.64.10.20:8765');
    });

    test('falls back to LAN IP when Tailscale is empty', () {
      const cfg = ConnectionConfig(
        lanIp: '192.168.1.50',
        port: 8765,
      );
      expect(cfg.activeBaseUrl, 'http://192.168.1.50:8765');
    });

    test('preserves explicit port in URL', () {
      const cfg = ConnectionConfig(
        tailscaleIp: 'http://100.64.10.20:9000/',
        port: 8765,
      );
      expect(cfg.activeBaseUrl, 'http://100.64.10.20:9000');
    });
  });

  group('screen_coords letterbox mapping', () {
    test('letterboxes 16:9 PC screen inside tall portrait viewport', () {
      const viewport = Size(400, 800);
      const img = Size(1920, 1080);
      final rect = computeContainedImageRect(viewportSize: viewport, imageSize: img);
      expect(rect.width, closeTo(400, 0.01));
      expect(rect.height, closeTo(225, 0.01));
      expect(rect.top, closeTo(287.5, 0.01));

      // Center of viewport hits center of PC screen (0.5, 0.5)
      final center = mapScenePointToRemote(
        scenePoint: const Offset(200, 400),
        viewportSize: viewport,
        imageSize: img,
        remoteWidth: 1920,
        remoteHeight: 1080,
      );
      expect(center.insideImage, isTrue);
      expect(center.nx, closeTo(0.5, 0.001));
      expect(center.ny, closeTo(0.5, 0.001));
      expect(center.pixelX, 960);
      expect(center.pixelY, 540);

      // Black bar tap is flagged as outside image
      final barTap = mapScenePointToRemote(
        scenePoint: const Offset(200, 50),
        viewportSize: viewport,
        imageSize: img,
      );
      expect(barTap.insideImage, isFalse);
    });

    test('pillarboxes 4:3 image inside wide landscape viewport', () {
      const viewport = Size(1000, 500);
      const img = Size(800, 600);
      final rect = computeContainedImageRect(viewportSize: viewport, imageSize: img);
      expect(rect.height, closeTo(500, 0.01));
      expect(rect.width, closeTo(666.67, 0.1));
      expect(rect.left, closeTo(166.67, 0.1));
    });
  });

  group('StudioApiClient', () {
    test('always sends X-Token header and strips token from query params', () async {
      late http.Request captured;
      final client = StudioApiClient(
        client: MockClient((req) async {
          captured = req;
          return http.Response(jsonEncode({'ok': true}), 200);
        }),
      );
      client.updateConfig(const ConnectionConfig(
        tailscaleIp: '100.88.1.5',
        port: 8765,
        token: '4321',
      ));

      final uri = client.resolveUri('/api/photos', {'folder': 'wedding', 'token': 'leak'});
      expect(uri.queryParameters.containsKey('token'), isFalse);
      expect(uri.queryParameters['folder'], 'wedding');

      await client.fetchStatus();
      expect(captured.headers['X-Token'], '4321');
      expect(captured.url.queryParameters.containsKey('token'), isFalse);
    });

    test('falls back to legacy GET /ping when GET /api/status returns 404', () async {
      final seen = <String>[];
      final client = StudioApiClient(
        client: MockClient((req) async {
          seen.add('${req.method} ${req.url.path}');
          if (req.url.path == '/api/status') return http.Response('Not found', 404);
          if (req.url.path == '/ping') return http.Response('ok', 200);
          return http.Response('Unexpected', 500);
        }),
      );
      client.updateConfig(const ConnectionConfig(lanIp: '192.168.1.10', port: 8765, token: '9999'));

      final snap = await client.fetchStatus();
      expect(snap.connected, isTrue);
      expect(snap.legacyOnly, isTrue);
      expect(seen, ['GET /api/status', 'GET /ping']);
    });

    test('falls back to legacy POST /cmd for Auto PSD when /action returns 404', () async {
      String? cmdBody;
      final client = StudioApiClient(
        client: MockClient((req) async {
          if (req.url.path == '/action') return http.Response('missing', 404);
          if (req.url.path == '/cmd') {
            cmdBody = req.body;
            return http.Response(jsonEncode({'ok': true}), 200);
          }
          return http.Response('err', 500);
        }),
      );
      client.updateConfig(const ConnectionConfig(lanIp: '192.168.1.10', port: 8765, token: '1111'));

      await client.postAction('auto_psd', allowLegacyFallback: true, legacyCommand: 'auto_psd');
      expect(jsonDecode(cmdBody!)['command'], 'auto_psd');
    });

    test('reports 401 authentication failure cleanly without fake success', () async {
      final client = StudioApiClient(
        client: MockClient((req) async => http.Response('Unauthorized', 401)),
      );
      client.updateConfig(const ConnectionConfig(lanIp: '192.168.1.10', port: 8765, token: 'wrong'));

      expect(
        () => client.fetchStatus(),
        throwsA(predicate<ApiException>((e) => e.isAuthError && e.statusCode == 401)),
      );
    });

    test('parses Tamil voice reply and confirmation request from POST /voice', () async {
      final client = StudioApiClient(
        client: MockClient((req) async {
          if (req.url.path == '/voice') {
            return http.Response(
              jsonEncode({
                'ok': true,
                'status': 'needs_confirmation',
                'reply_tamil': '8வது PSD திறக்கவா?',
                'action': 'open_psd',
                'requires_confirmation': true,
                'confirm_id': 'c123',
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response('ok', 200);
        }),
      );
      client.updateConfig(const ConnectionConfig(tailscaleIp: '100.88.1.5', port: 8765, token: '1234'));

      final res = await client.sendVoice('8வது PSD Photoshop la open pannu');
      expect(res.ok, isTrue);
      expect(res.replyTamil, '8வது PSD திறக்கவா?');
      expect(res.requiresConfirmation, isTrue);
      expect(res.confirmId, 'c123');
    });

    test('handles GET /screen binary response with remote dimension headers', () async {
      final client = StudioApiClient(
        client: MockClient((req) async {
          return http.Response.bytes(
            Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]),
            200,
            headers: {
              'x-screen-width': '1920',
              'x-screen-height': '1080',
            },
          );
        }),
      );
      client.updateConfig(const ConnectionConfig(tailscaleIp: '100.88.1.5', port: 8765, token: '1234'));

      final frame = await client.fetchScreen(const LiveScreenSettings(quality: 70, width: 1280));
      expect(frame.bytes.length, 4);
      expect(frame.remoteWidth, 1920);
      expect(frame.remoteHeight, 1080);
    });
  });

  group('VoiceService legacy matcher', () {
    test('matches Tamil and Tanglish legacy commands', () {
      expect(VoiceService.matchLegacyCommand('auto psd podu'), 'auto_psd');
      expect(VoiceService.matchLegacyCommand('ஆட்டோ'), 'auto_psd');
      expect(VoiceService.matchLegacyCommand('build all sheets'), 'build_all');
      expect(VoiceService.matchLegacyCommand('7878 mask la podu'), 'place');
      expect(VoiceService.matchLegacyCommand('சேவ்'), 'save');
      expect(VoiceService.matchLegacyCommand('undo pannu'), 'undo');
      expect(VoiceService.matchLegacyCommand('one click album'), 'one_click');
      expect(VoiceService.matchLegacyCommand('something unknown'), isNull);
    });
  });

  group('VoiceCommandRouter', () {
    test('routes Save As, Save a Copy, Generative Fill, Type Text, and OS hotkeys', () {
      final saveCopy = VoiceCommandRouter.route('save as copy');
      expect(saveCopy.kind, VoiceIntentKind.hotkey);
      expect(saveCopy.keys, ['ctrl', 'alt', 's']);

      final saveOrig = VoiceCommandRouter.route('shift control s save as original');
      expect(saveOrig.kind, VoiceIntentKind.hotkey);
      expect(saveOrig.keys, ['ctrl', 'shift', 's']);

      final tamilSaveAs = VoiceCommandRouter.route('சேவ் அஸ்');
      expect(tamilSaveAs.keys, ['ctrl', 'shift', 's']);

      final fill = VoiceCommandRouter.route('Generative fill temple sunset bokeh background');
      expect(fill.kind, VoiceIntentKind.generativeFill);
      expect(fill.text, 'temple sunset bokeh background');
      expect(fill.pressEnterAfter, isTrue);

      final forcedFill = VoiceCommandRouter.route(
        'warm floral stage lighting',
        mode: VoiceTargetMode.generativeFill,
      );
      expect(forcedFill.kind, VoiceIntentKind.generativeFill);
      expect(forcedFill.text, 'warm floral stage lighting');
      expect(forcedFill.pressEnterAfter, isTrue);

      final typeCmd = VoiceCommandRouter.route('type Wedding_Sheet_08');
      expect(typeCmd.kind, VoiceIntentKind.typeText);
      expect(typeCmd.text, 'Wedding_Sheet_08');
      expect(typeCmd.pressEnterAfter, isFalse);

      final layers = VoiceCommandRouter.route('layers panel open pannu');
      expect(layers.keys, ['f7']);

      final closeWin = VoiceCommandRouter.route('close window');
      expect(closeWin.keys, ['alt', 'f4']);
      expect(closeWin.requiresConfirmation, isTrue);

      final studio = VoiceCommandRouter.route('8வது PSD Photoshop la open pannu');
      expect(studio.kind, VoiceIntentKind.studioVoice);

      // Direct album-build commands bypass PC /voice HTTP 400
      final buildAlbum = VoiceCommandRouter.route('ஆல்பம் பில்ட் பண்ணு');
      expect(buildAlbum.kind, VoiceIntentKind.studioAction);
      expect(buildAlbum.actionName, 'build_all');

      final oneClick = VoiceCommandRouter.route('one click album');
      expect(oneClick.kind, VoiceIntentKind.studioAction);
      expect(oneClick.actionName, 'one_click');

      final autoPsd = VoiceCommandRouter.route('auto psd');
      expect(autoPsd.kind, VoiceIntentKind.studioAction);
      expect(autoPsd.actionName, 'auto_psd');

      final placeMask = VoiceCommandRouter.route('mask la podu');
      expect(placeMask.kind, VoiceIntentKind.studioAction);
      expect(placeMask.actionName, 'place_selected_or_default');

      // Auto-build /api/thumb?path=... when PC omits thumbnail_url
      final photo = PhotoItem.fromJson({
        'filename': 'SEL07634.JPG',
        'full_path': r'E:\Wedding\SEL07634.JPG',
        'kind': 'trad',
      });
      expect(photo.path, r'E:\Wedding\SEL07634.JPG');
      expect(photo.thumbnailUrl.startsWith('/api/thumb?path='), isTrue);

      final psd = PsdItem.fromJson({
        'filename': '002.psd',
        'path': r'E:\PSD\002.psd',
        'masks': ['m1', 'm2', 'm3', 'm4', 'm5', 'm6'],
      });
      expect(psd.frameCount, 6);
      expect(psd.thumbnailUrl.startsWith('/api/thumb?path='), isTrue);
    });

    test('deduplicates cumulative replays, repeated tails, and overlapping words', () {
      expect(
        VoiceCommandRouter.mergeTranscriptChunk('prompt to edit', 'prompt to edit la change'),
        'prompt to edit la change',
      );
      expect(
        VoiceCommandRouter.mergeTranscriptChunk(
          'prompt to edit la change',
          'change the cinematic background',
        ),
        'prompt to edit la change the cinematic background',
      );
      expect(
        VoiceCommandRouter.mergeTranscriptChunk(
          'change the cinematic background',
          'background',
        ),
        'change the cinematic background',
      );
      expect(
        VoiceCommandRouter.mergeTranscriptChunk(
          'change the cinematic background',
          'change the cinematic background',
        ),
        'change the cinematic background',
      );
    });
  });

  group('UpdateService', () {
    test('detects newer GitHub Release build via version.json', () async {
      final svc = UpdateService(
        client: MockClient((req) async {
          if (req.url.path.endsWith('/releases/latest')) {
            return http.Response(
              jsonEncode({
                'tag_name': 'v0.3.12',
                'body': 'New voice controls',
                'assets': [
                  {
                    'name': 'app-release.apk',
                    'browser_download_url': 'https://example.com/app-release.apk',
                  },
                  {
                    'name': 'version.json',
                    'browser_download_url': 'https://example.com/version.json',
                  },
                ],
              }),
              200,
            );
          }
          if (req.url.path.endsWith('/version.json')) {
            return http.Response(
              jsonEncode({'version_name': '0.3.12', 'build_number': 12}),
              200,
            );
          }
          return http.Response('not found', 404);
        }),
      );

      final info = await svc.checkForUpdate(currentBuild: 5, currentVersion: '0.3.5');
      expect(info, isNotNull);
      expect(info!.hasUpdate, isTrue);
      expect(info.buildNumber, 12);
      expect(info.versionName, '0.3.12');
      expect(info.apkDownloadUrl, 'https://example.com/app-release.apk');
    });
  });

  group('Priority order & auto-hide', () {
    test('preserves tap order, sends exact PSD partial-fill params, hides used photos, and supports unhide', () async {
      Map<String, dynamic>? sentBody;
      final memStorage = _MemoryStorage();
      final ctrl = StudioController(
        storage: memStorage,
        api: StudioApiClient(
          client: MockClient((req) async {
            if (req.url.path == '/action') {
              sentBody = jsonDecode(req.body) as Map<String, dynamic>;
              return http.Response(jsonEncode({'status': 'ok', 'message': 'Placed'}), 200);
            }
            return http.Response('{}', 200);
          }),
        ),
        updater: UpdateService(client: MockClient((_) async => http.Response('{}', 404))),
      );
      ctrl.api.updateConfig(const ConnectionConfig(tailscaleIp: '100.91.181.8', port: 8765, token: '1234'));

      final p1 = const PhotoItem(id: '1', filename: 'SEL01.JPG', path: r'E:\P\SEL01.JPG', category: 'traditional');
      final p2 = const PhotoItem(id: '2', filename: 'SEL02.JPG', path: r'E:\P\SEL02.JPG', category: 'traditional');
      final p3 = const PhotoItem(id: '3', filename: 'SEL03.JPG', path: r'E:\P\SEL03.JPG', category: 'candid');
      ctrl.photos = [p1, p2, p3];

      // Pick in intentional order: 3rd -> 1st -> 2nd
      ctrl.togglePhotoSelection('3');
      ctrl.togglePhotoSelection('1');
      ctrl.togglePhotoSelection('2');
      expect(ctrl.selectionOrderOf('3'), 1);
      expect(ctrl.selectionOrderOf('1'), 2);
      expect(ctrl.selectionOrderOf('2'), 3);
      expect(ctrl.selectedPhotos.map((p) => p.id).toList(), ['3', '1', '2']);

      final target = const PsdItem(id: 'psd8', filename: '008.psd', path: r'E:\PSD\008.psd', frameCount: 8);
      final ok = await ctrl.sendSelectedPhotosToPhotoshop(targetPsd: target);
      expect(ok, isTrue);

      final params = Map<String, dynamic>.from(sentBody!['params'] as Map);
      expect(params['photos'], [r'E:\P\SEL03.JPG', r'E:\P\SEL01.JPG', r'E:\P\SEL02.JPG']);
      expect(params['order'], [1, 2, 3]);
      expect(params['priority_order'], isTrue);
      expect(params['partial_fill'], isTrue);
      expect(params['leave_remaining_empty'], isTrue);
      expect(params['exact_psd_only'], isTrue);
      expect(params['psd_path'], r'E:\PSD\008.psd');

      // Placed photos must now be auto-hidden and selection cleared
      expect(ctrl.selectedPhotoIds, isEmpty);
      expect(ctrl.isPhotoHidden(p1), isTrue);
      expect(ctrl.isPhotoHidden(p2), isTrue);
      expect(ctrl.isPhotoHidden(p3), isTrue);
      expect(ctrl.hiddenPhotosCount, 3);
      expect((await memStorage.loadHiddenPhotoPaths()).length, 3);

      // Unhide single photo & unhide all
      await ctrl.unhidePhoto(p2);
      expect(ctrl.isPhotoHidden(p2), isFalse);
      expect(ctrl.hiddenPhotosCount, 2);

      await ctrl.unhideAllPhotos();
      expect(ctrl.hiddenPhotosCount, 0);
      expect(ctrl.isPhotoHidden(p1), isFalse);
    });
  });

  group('Widget smoke test', () {
    testWidgets('renders Studio Pro home with preserved buttons and switches tabs', (tester) async {
      final ctrl = StudioController(
        storage: _MemoryStorage(),
        api: StudioApiClient(client: MockClient((_) async => http.Response('offline', 503))),
        updater: UpdateService(client: MockClient((_) async => http.Response('{}', 404))),
      );

      await tester.pumpWidget(LakshuApp(controller: ctrl));
      await tester.pumpAndSettle();

      // New owner-private 3D Album Showcase card must be prominently visible on HOME
      expect(find.text('MY 3D ALBUMS • SHOWCASE'), findsOneWidget);

      // Preserved existing buttons must be present on HOME (scroll in 600px test viewport)
      await tester.scrollUntilVisible(
        find.text('One-Click Album'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Auto PSD'), findsOneWidget);
      expect(find.text('Place in PS'), findsOneWidget);
      expect(find.text('Build All Sheets'), findsOneWidget);
      expect(find.text('Save PSD+JPG'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      expect(find.text('One-Click Album'), findsOneWidget);

      // Navigate to Voice tab
      await tester.tap(find.text('Voice'));
      await tester.pumpAndSettle();
      expect(find.text('VOICE CONTROL'), findsOneWidget);
      expect(find.text('Tap Once to Start Mic'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('MANUAL COMMAND INPUT'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('MANUAL COMMAND INPUT'), findsOneWidget);

      // Navigate to Studio hub and verify sub-sections
      await tester.tap(find.text('Studio'));
      await tester.pumpAndSettle();
      expect(find.text('ALBUM MANAGER'), findsWidgets);

      await tester.tap(find.text('AI Album'));
      await tester.pumpAndSettle();
      expect(find.text('MANUAL AI ALBUM'), findsOneWidget);
      expect(find.text('AI Album 2'), findsOneWidget);
      expect(find.text('Candid'), findsWidgets);
      await tester.tap(find.text('AI Album 2'));
      await tester.pumpAndSettle();
      expect(find.text('2A • Smart Match'), findsOneWidget);
      expect(find.text('2B • Manual Masks'), findsOneWidget);

      await tester.tap(find.text('Photos'));
      await tester.pumpAndSettle();
      expect(find.text('PHOTO BROWSER'), findsOneWidget);

      await tester.tap(find.text('PSDs'));
      await tester.pumpAndSettle();
      expect(find.text('PSD BROWSER'), findsOneWidget);

      await tester.tap(find.text('PS Ctrl'));
      await tester.pumpAndSettle();
      expect(find.text('PHOTOSHOP CONTROL'), findsOneWidget);

      await tester.ensureVisible(find.text('Jobs'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Jobs'));
      await tester.pumpAndSettle();
      expect(find.text('JOB QUEUE'), findsWidgets);

      // Navigate to Settings tab
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('PC CONNECTION SETTINGS'), findsOneWidget);
      expect(find.text('Tailscale IP (e.g. 100.x.x.x)'), findsOneWidget);
    });
  });

  group('PSD masking & Manual AI Album alignment', () {
    test('parses PC trad_count/trad_folder aliases and Map document status', () async {
      final client = StudioApiClient(
        client: MockClient((req) async {
          return http.Response(
            jsonEncode({
              'status': 'ok',
              'photoshop_running': true,
              'document': {'has_document': true, 'document': '002.psd'},
              'project': {
                'name': 'Tamil Lab',
                'album_size': '12x36',
                'current_sheet': '007',
                'trad_count': 42,
                'candid_count': 18,
                'used_count': 5,
                'trad_folder': r'E:\Photos\Trad',
                'candid_folder': r'E:\Photos\Candid',
                'psd_folder': r'E:\PSDs\12x36',
              },
            }),
            200,
          );
        }),
      );
      client.updateConfig(const ConnectionConfig(tailscaleIp: '100.91.181.8', port: 8765, token: '1234'));
      final snap = await client.fetchStatus();
      expect(snap.activeDocument, '002.psd');
      expect(snap.currentProject!.traditionalCount, 42);
      expect(snap.currentProject!.candidCount, 18);
      expect(snap.currentProject!.usedCount, 5);
      expect(snap.currentProject!.photoFolder, r'E:\Photos\Trad');
      expect(snap.currentProject!.candidFolder, r'E:\Photos\Candid');
    });

    test('forwards use_selected_masks, allow_orientation_fallback, and album_mode', () async {
      Map<String, dynamic>? sent;
      final ctrl = StudioController(
        storage: _MemoryStorage(),
        api: StudioApiClient(
          client: MockClient((req) async {
            sent = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({'status': 'ok', 'detection_mode': 'manual_selected', 'placed_paths': [r'E:\P\1.JPG']}),
              200,
            );
          }),
        ),
        updater: UpdateService(client: MockClient((_) async => http.Response('{}', 404))),
      );
      ctrl.api.updateConfig(const ConnectionConfig(tailscaleIp: '100.91.181.8', port: 8765, token: '1234'));
      final p1 = const PhotoItem(id: '1', filename: '1.JPG', path: r'E:\P\1.JPG', category: 'candid');
      ctrl.photos = [p1];
      ctrl.togglePhotoSelection('1');

      final ok = await ctrl.sendSelectedPhotosToPhotoshop(
        useSelectedMasksOverride: true,
        allowOrientationFallbackOverride: true,
        albumMode: 'ai_album_2_manual',
      );
      expect(ok, isTrue);
      final params = Map<String, dynamic>.from(sent!['params'] as Map);
      expect(params['use_selected_masks'], isTrue);
      expect(params['allow_orientation_fallback'], isTrue);
      expect(params['album_mode'], 'ai_album_2_manual');
      expect(params['move_to_finishing'], isTrue);
      expect(ctrl.statusBanner.contains('manual_selected'), isTrue);
    });

    test('removes placed photos moved to Finishing/ and supports manual moveSelectedToFinishing', () async {
      final actions = <Map<String, dynamic>>[];
      final ctrl = StudioController(
        storage: _MemoryStorage(),
        api: StudioApiClient(
          client: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            actions.add(body);
            if (body['action'] == 'place_photos') {
              return http.Response(
                jsonEncode({
                  'status': 'ok',
                  'placed_paths': [r'E:\Trad\1.JPG'],
                  'moved_to_finishing': 1,
                  'moved_paths': [r'E:\Trad\1.JPG'],
                  'moved_map': {r'E:\Trad\1.JPG': r'E:\Trad\Finishing\1.JPG'},
                }),
                200,
              );
            }
            if (body['action'] == 'move_to_finishing') {
              return http.Response(
                jsonEncode({
                  'status': 'ok',
                  'moved_to_finishing': 1,
                  'moved_paths': [r'E:\Group\2.JPG'],
                  'moved_map': {r'E:\Group\2.JPG': r'E:\Group\Finishing\2.JPG'},
                }),
                200,
              );
            }
            return http.Response('{}', 200);
          }),
        ),
        updater: UpdateService(client: MockClient((_) async => http.Response('{}', 404))),
      );
      ctrl.api.updateConfig(const ConnectionConfig(tailscaleIp: '100.91.181.8', port: 8765, token: '1234'));
      final p1 = const PhotoItem(id: '1', filename: '1.JPG', path: r'E:\Trad\1.JPG', category: 'traditional');
      final p2 = const PhotoItem(id: '2', filename: '2.JPG', path: r'E:\Group\2.JPG', category: 'traditional');
      ctrl.photos = [p1, p2];

      ctrl.togglePhotoSelection('1');
      final okPlace = await ctrl.sendSelectedPhotosToPhotoshop();
      expect(okPlace, isTrue);
      expect(ctrl.photos.map((p) => p.id).toList(), ['2']);
      expect(ctrl.statusBanner.contains('Finishing/'), isTrue);
      expect(ctrl.movedToFinishingMap[r'e:/trad/1.jpg'], r'E:\Trad\Finishing\1.JPG');

      ctrl.togglePhotoSelection('2');
      final okMove = await ctrl.moveSelectedToFinishing();
      expect(okMove, isTrue);
      expect(ctrl.photos, isEmpty);
      expect(ctrl.movedToFinishingMap[r'e:/group/2.jpg'], r'E:\Group\Finishing\2.JPG');
      expect(actions.last['action'], 'move_to_finishing');
    });
  });

  group('Private 3D Album Flipbook Showcase', () {
    test('parses albums/projects.json including stopped projects for owner view', () {
      const sampleJson = '''
      {
        "projects": {
          "puberty-32s": {
            "slug": "puberty-32s",
            "title": "Puberty (32 Sheets)",
            "sheet_count": 32,
            "has_cover": true,
            "active": true
          },
          "wedding-stopped": {
            "slug": "wedding-stopped",
            "title": "Wedding Sample",
            "sheet_count": 20,
            "has_cover": false,
            "active": false
          }
        }
      }
      ''';
      final list = FlipbookService.parseProjectsRegistryJson(sampleJson);
      expect(list.length, 2);
      expect(list[0].slug, 'puberty-32s');
      expect(list[0].hasCover, isTrue);
      expect(list[1].active, isFalse);
      expect(list[1].sheetCount, 20);
    });

    test('parses CFG manifest from published album index.html', () {
      const sampleHtml = '''
      <script>
      const CFG = {"slug": "puberty", "title": "Puberty Showcase", "studio": "Lakshu Trendz", "cover": {"has_cover": true, "front": "cover_front.jpg", "back": "cover_back.jpg", "front_hash": "aaa", "back_hash": "bbb"}, "sheets": [{"index": 1, "label": "Sheet 001", "file": "001.jpg", "hash": "111"}, {"index": 2, "label": "Sheet 002", "file": "002.jpg", "hash": "222"}]};
      </script>
      ''';
      final p = FlipbookService.parseFlipbookHtmlManifest(
        sampleHtml,
        slug: 'puberty',
        sheetsBaseUrl: 'https://example.com/albums/puberty/sheets',
      );
      expect(p, isNotNull);
      expect(p!.title, 'Puberty Showcase');
      expect(p.sheets.length, 2);
      expect(p.hasCover, isTrue);
      expect(p.coverFrontUrl.contains('cover_front.jpg?v=aaa'), isTrue);
      expect(p.sheets.first.remoteUrl, 'https://example.com/albums/puberty/sheets/001.jpg?v=111');
    });

    test('auto orientation maps straight (portrait) to 16:24 and horizontal (landscape) to 12:36', () {
      expect(FlipbookProject.isRatio16x24(mode: FlipbookViewMode.auto, isLandscapeDevice: false), isTrue);
      expect(FlipbookProject.isRatio16x24(mode: FlipbookViewMode.auto, isLandscapeDevice: true), isFalse);
      expect(FlipbookProject.isRatio16x24(mode: FlipbookViewMode.ratio16x24, isLandscapeDevice: true), isTrue);
      expect(FlipbookProject.isRatio16x24(mode: FlipbookViewMode.ratio12x36, isLandscapeDevice: false), isFalse);
    });

    testWidgets('FlipbookViewerPage shows 16:24 in portrait, 12:36 in landscape, and flips pages', (tester) async {
      final project = const FlipbookProject(
        slug: 'sample-album',
        title: 'Sample Wedding',
        studio: 'Lakshu Trendz',
        hasCover: false,
        sheets: [
          FlipbookSheet(index: 1, label: 'Sheet 001', file: '001.jpg'),
          FlipbookSheet(index: 2, label: 'Sheet 002', file: '002.jpg'),
        ],
        manifestLoaded: true,
      );

      // Straight (portrait) -> 16:24 with half-page slicing (Front + 2*2 + Back = 6 pages)
      tester.view.physicalSize = const Size(420, 880);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(MaterialApp(home: FlipbookViewerPage(project: project)));
      await tester.pumpAndSettle();
      expect(find.text('Sample Wedding'), findsWidgets);
      expect(find.text('AUTO 16:24'), findsOneWidget);
      expect(find.textContaining('1 / 6'), findsOneWidget);

      // Tap Next Page chevron -> flips smoothly to Sheet 001 Left Page
      await tester.tap(find.byIcon(Icons.chevron_right_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.textContaining('2 / 6'), findsOneWidget);

      // Rotate horizontal (landscape) -> 12:36 full spread (Front + 2 + Back = 4 pages)
      tester.view.physicalSize = const Size(880, 420);
      await tester.pumpAndSettle();
      expect(find.text('AUTO 12:36'), findsOneWidget);
      expect(find.textContaining('/ 4'), findsOneWidget);
    });
  });
}
