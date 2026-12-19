import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

class _Phase6TestAssetBundle extends AssetBundle {
  _Phase6TestAssetBundle(this.assets);
  final Map<String, ByteData> assets;

  @override
  Future<ByteData> load(String key) {
    final data = assets[key];
    if (data == null) throw FlutterError('Missing test asset: $key');
    return SynchronousFuture<ByteData>(data);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('all six export targets produce complete multi-screen project artifacts', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const requiredFiles = <int, List<String>>{
      0: ['pubspec.yaml', 'lib/main.dart', 'web/index.html', 'web/manifest.json'],
      1: ['index.html'],
      2: ['package.json', 'index.html', 'src/main.jsx', 'src/App.jsx', 'vite.config.js'],
      3: ['package.json', 'index.html', 'src/main.js', 'src/App.vue', 'vite.config.js'],
      4: ['Package.swift', 'Sources/VisualApp/VisualScreen.swift'],
      5: [
        'settings.gradle.kts',
        'build.gradle.kts',
        'app/build.gradle.kts',
        'app/src/main/AndroidManifest.xml',
        'app/src/main/java/com/example/visualapp/MainActivity.kt',
        'app/src/main/java/com/example/visualapp/VisualScreen.kt',
      ],
    };
    const fontPaths = <int, String>{
      0: 'assets/fonts/Cairo.ttf',
      1: 'fonts/Cairo.ttf',
      2: 'public/fonts/Cairo.ttf',
      3: 'public/fonts/Cairo.ttf',
      4: 'Sources/VisualApp/Resources/Cairo.ttf',
      5: 'app/src/main/res/font/cairo.ttf',
    };

    // Read real asset bytes synchronously: testWidgets uses a fake-async zone,
    // so awaiting platform asset I/O here can leave the test without a pending
    // event-loop turn. The export receives the same checked-in font/license bytes.
    final assetData = <String, ByteData>{
      'assets/fonts/Cairo.ttf':
          ByteData.sublistView(Uint8List.fromList(File('assets/fonts/Cairo.ttf').readAsBytesSync())),
      'assets/fonts/OFL.txt':
          ByteData.sublistView(Uint8List.fromList(File('assets/fonts/OFL.txt').readAsBytesSync())),
    };
    final testBundle = _Phase6TestAssetBundle(assetData);

    for (var target = 0; target < 6; target++) {
      VisualBuilderExport? exported;
      await tester.pumpWidget(DefaultAssetBundle(
        bundle: testBundle,
        child: MaterialApp(
        home: VisualAppBuilderScreen(
          key: ValueKey('phase6-export-target-$target'),
          initialTarget: target,
          initialTemplateKey: 'app_store',
          exportOnInit: false,
          onExport: (value) => exported = value,
        ),
      )));
      // Exercise the same explicit action a user takes. The designer has
      // repeating animations, so avoid pumpAndSettle and advance bounded frames.
      await tester.tap(find.text('توليد الكود'));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();

      expect(find.byType(AlertDialog), findsNothing,
          reason: 'target $target must pass design validation without opening a blocking report');
      final exportFailure = tester.widgetList<SnackBar>(find.byType(SnackBar))
          .map((snackBar) => snackBar.content is Text ? (snackBar.content as Text).data ?? '' : '')
          .join(' | ');
      expect(exported, isNotNull,
          reason: 'target $target should export; visible export feedback: $exportFailure');
      final artifact = exported!;
      expect(artifact.source, isNotEmpty);
      expect(artifact.files[artifact.fileName], artifact.source);
      for (final path in requiredFiles[target]!) {
        expect(artifact.files[path], isNotNull, reason: 'missing $path for target $target');
        expect(artifact.files[path]!.trim(), isNotEmpty);
      }
      final font = artifact.binaryFiles[fontPaths[target]];
      expect(font, isNotNull, reason: 'missing bundled font for target $target');
      expect(font!.length, greaterThan(4));
      expect(artifact.binaryFiles['LICENSES/Cairo-OFL.txt'], isNotNull);
      expect(artifact.binaryFiles['LICENSES/Cairo-OFL.txt'], isNotEmpty);
      expect(artifact.files.values.every((value) => value.trim().isNotEmpty), isTrue);
      expect(
        [...artifact.files.keys, ...artifact.binaryFiles.keys].toSet().length,
        artifact.files.length + artifact.binaryFiles.length,
        reason: 'project paths must be unique',
      );

      if (target == 2 || target == 3) {
        final package = jsonDecode(artifact.files['package.json']!) as Map<String, dynamic>;
        expect(package['scripts']['build'], 'vite build');
      }
      if (target == 0) {
        expect(artifact.files['pubspec.yaml'], contains('flutter:'));
      }
      if (target == 5) {
        expect(artifact.files['app/src/main/AndroidManifest.xml'], contains('android.intent.action.MAIN'));
      }

      final fixtureRoot = Directory('.dart_tool/visual_builder_phase6_fixtures/target_$target');
      if (fixtureRoot.existsSync()) fixtureRoot.deleteSync(recursive: true);
      for (final entry in artifact.files.entries) {
        final output = File('${fixtureRoot.path}/${entry.key}');
        output.parent.createSync(recursive: true);
        output.writeAsStringSync(entry.value, flush: true);
      }
      for (final entry in artifact.binaryFiles.entries) {
        final output = File('${fixtureRoot.path}/${entry.key}');
        output.parent.createSync(recursive: true);
        output.writeAsBytesSync(entry.value, flush: true);
      }
    }
  });

  testWidgets('multi-screen design restores page contents and navigation targets', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    VisualBuilderExport? exported;
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(
        initialTemplateKey: 'app_store',
        onExport: (value) => exported = value,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إضافة شاشة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'شاشة مؤقتة');
    await tester.tap(find.text('إنشاء').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('4 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.fileName, 'lib/main.dart');
    expect(exported!.files.keys, containsAll([
      'lib/main.dart',
      'pubspec.yaml',
      'web/index.html',
      'web/manifest.json',
    ]));
    expect(exported!.source, contains('class VisualScreen2'));
    expect(exported!.source, contains('class VisualScreen3'));
    expect(exported!.source, contains('class VisualScreen4'));
    expect(exported!.source, contains('متجري'));
    expect(exported!.source, contains('المنتجات'));
    expect(exported!.source, contains('حسابي'));
    expect(exported!.source, contains('تصفح المنتجات'));
    expect(exported!.source, contains('Navigator.of(context).push'));
    expect(exported!.source, contains('VisualScreen3'));
    expect(exported!.source, contains('VisualScreen4'));
    expect(tester.takeException(), isNull);
  });
}
