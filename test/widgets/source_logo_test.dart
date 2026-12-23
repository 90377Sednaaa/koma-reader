import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/widgets/source_logo.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Valid 1x1 transparent PNG.
final Uint8List _kTinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    SourceLogo.clearMemoryProviderCacheForTesting();
    MihonExtensionService.debugMockAndroid = false;
  });

  testWidgets('SourceLogo renders folder badge for local source without bundled scraper assets', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SourceLogo(sourceId: 'local', size: 24),
        ),
      ),
    );
    expect(find.byType(SourceLogo), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.folder_outlined), findsOneWidget);
  });

  testWidgets('SourceLogo falls back gracefully for unknown source', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SourceLogo(sourceId: 'unknown_source', size: 24),
        ),
      ),
    );
    expect(find.byType(SourceLogo), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets(
      'SourceLogo hydrates cached extension icon from disk without invoking native icon decode',
      (tester) async {
    final prevInstance = MihonExtensionService.instance;
    addTearDown(() => MihonExtensionService.setInstanceForTesting(prevInstance));

    final tempDir =
        Directory.systemTemp.createTempSync('koma_source_logo_cache_test_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    final cachedIcon =
        File('${tempDir.path}${Platform.pathSeparator}eu.kanade.test_5.png');
    cachedIcon.writeAsBytesSync(_kTinyPng);

    var nativeIconCalls = 0;
    const channel = MethodChannel('app.koma.reader/mihon_extensions');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'listExtensions') {
        final args = call.arguments as Map?;
        if (args?['includeIcons'] == true) {
          nativeIconCalls++;
        }
        return [
          {
            'name': 'Test Ext',
            'pkg': 'eu.kanade.test',
            'versionName': '1.5',
            'versionCode': 5,
            'lang': 'en',
            'isNsfw': false,
            'apkPath': '/tmp/test.apk',
            'sources': [
              {'id': '12345', 'name': 'Test Source', 'lang': 'en'},
            ],
            'icon': args?['includeIcons'] == true ? _kTinyPng : null,
          },
        ];
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    MihonExtensionService.debugMockAndroid = true;
    final service = MihonExtensionService(channel: channel);
    service.debugIconCacheDir = tempDir;
    MihonExtensionService.setInstanceForTesting(service);

    await service.loadInstalled(includeIcons: false);
    expect(service.installed.single.iconBytes, isNull);

    // Hydrate from disk before mounting SourceLogo so no FakeAsync dart:io
    // callback races with the real filesystem read.
    await tester.runAsync(
      () => service.ensureIconLoaded('eu.kanade.test'),
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SourceLogo(sourceId: 'mihon_12345', size: 24),
        ),
      ),
    );
    await tester.pump();

    expect(nativeIconCalls, 0);
    expect(service.cachedIconBytesFor('eu.kanade.test'), isNotNull);
    expect(find.byType(Image), findsOneWidget);
    final img = tester.widget<Image>(find.byType(Image));
    expect(img.gaplessPlayback, isTrue);
    expect(service.installed.single, isA<MihonExtension>());
  });
}
