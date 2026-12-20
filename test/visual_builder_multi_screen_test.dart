import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

Finder _canvasNode(Finder target)=>find.descendant(of:find.byKey(const ValueKey('visual_builder_phone_canvas')),matching:target);

Future<void> _ensureCanvasNodeVisible(WidgetTester tester, Finder target) async {
  final canvasTarget=_canvasNode(target);
  await tester.pumpAndSettle();
  if(canvasTarget.evaluate().isEmpty){
    final list=find.byKey(const ValueKey('visual_builder_canvas_nodes'));
    expect(list,findsOneWidget,reason:'The active phone canvas must expose its node list.');
    final scrollables=find.descendant(of:list,matching:find.byType(Scrollable));
    expect(scrollables,findsAtLeastNWidgets(1),reason:'The reorderable canvas must expose its internal Scrollable.');
    // ReorderableListView has an outer drag scrollable and an inner viewport.
    // Jump the real viewport to its extent so lazy children are materialized
    // deterministically without depending on gesture hit-testing.
    for(var index=0;index<scrollables.evaluate().length;index++){
      final state=tester.state<ScrollableState>(scrollables.at(index));
      if(state.position.maxScrollExtent>state.position.minScrollExtent){
        state.position.jumpTo(state.position.maxScrollExtent);
      }
    }
    await tester.pumpAndSettle();
  }
  expect(canvasTarget,findsOneWidget,reason:'The requested node must be present in the active phone canvas, not only in the layer tree.');
  await tester.ensureVisible(canvasTarget);
  await tester.pumpAndSettle();
}

void main() {
  test('Arabic OCR model and Cairo font are bundled as real binary assets', () async {
    final arabicModel = await rootBundle.load('assets/tessdata/ara.traineddata');
    final cairoFont = await rootBundle.load('assets/fonts/Cairo.ttf');
    final fontLicense = await rootBundle.load('assets/fonts/OFL.txt');
    expect(arabicModel.lengthInBytes, greaterThan(1000000));
    expect(cairoFont.lengthInBytes, greaterThan(100000));
    expect(fontLicense.lengthInBytes, greaterThan(1000));
  });

  testWidgets('phone workspace switches between a full-height Arabic canvas and the components panel', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    expect(find.byKey(const ValueKey('visual_builder_mobile_tab_0')), findsOneWidget);
    expect(find.text('مرحباً بك 👋'), findsOneWidget);
    await _ensureCanvasNodeVisible(tester, find.text('ابدأ الآن'));
    expect(_canvasNode(find.text('ابدأ الآن')), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
    expect(find.text('تشغيل'), findsOneWidget);
    expect(find.text('بناء APK'), findsOneWidget);
    expect(find.text('تصدير'), findsOneWidget);
    final canvas = tester.getRect(find.byKey(const ValueKey('visual_builder_phone_canvas')));
    expect(canvas.height, greaterThan(400));

    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_1')));
    await tester.pumpAndSettle();
    expect(find.text('Layouts'), findsOneWidget);
    expect(find.text('Widgets'), findsOneWidget);
    expect(find.text('Lists'), findsOneWidget);
    expect(find.text('Material'), findsOneWidget);
    expect(find.byKey(const ValueKey('visual_builder_widget_palette')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('palette click nests a new widget inside the selected container', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    VisualBuilderExport? exported;
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));

    await tester.ensureVisible(find.byKey(const ValueKey('visual_builder_add_container')));
    await tester.tap(find.byKey(const ValueKey('visual_builder_add_container')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('visual_builder_add_button')));
    await tester.tap(find.byKey(const ValueKey('visual_builder_add_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تصدير').last);
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    final source = exported!.source;
    final containerStart = source.indexOf('Container(width:');
    expect(containerStart, greaterThanOrEqualTo(0));
    final nestedButton = source.indexOf('FilledButton', containerStart);
    expect(nestedButton, greaterThan(containerStart));
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact inspector opens layers and events and collapses by default expanded', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    for (final label in const ['العرض', 'الارتفاع', 'المحاذاة', 'الحشو', 'الهامش', 'اللون', 'الخط']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_1')));
    await tester.pumpAndSettle();
    expect(find.text('طبقات الشاشة'), findsOneWidget);
    await tester.tap(find.byTooltip('إغلاق اللوحة'));
    await tester.pumpAndSettle();
    expect(tester.takeException(),isNull,reason:'Layer panel must fit the phone sheet.');

    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_2')));
    await tester.pumpAndSettle();
    expect(find.text('الحدث المستهدف'), findsOneWidget);
    await tester.tap(find.byTooltip('إغلاق اللوحة'));
    await tester.pumpAndSettle();
    expect(tester.takeException(),isNull,reason:'Event editor must fit the phone sheet.');

    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('visual_builder_inspector_tab_1')), findsNothing);
    expect(tester.takeException(),isNull,reason:'Collapsing the compact inspector must not overflow.');
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('visual_builder_inspector_tab_1')), findsOneWidget);
    expect(tester.takeException(), isNull,reason:'Expanding the compact inspector must not overflow.');
  });

  testWidgets('message logic block is committed and exported from the phone workspace', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    VisualBuilderExport? exported;
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_1')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('visual_builder_layer_node_5')),
      60,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('visual_builder_layer_tree_list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('visual_builder_layer_node_5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_2')));
    await tester.pumpAndSettle();

    // Use the visible tool button in this test so block persistence is tested
    // independently from Flutter's drag gesture recognizer.
    await tester.tap(find.text('رسالة').last);
    await tester.pumpAndSettle();
    expect(find.text('كتلة عرض رسالة'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('visual_builder_request_text_field')),
      'تم بنجاح',
    );
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();
    // Verify persistence through the public export contract rather than a
    // transient widget label. This checks the data consumed by real projects.
    // Switching tabs must not discard the JSON-backed event block.
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_2')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('تصدير'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('تم بنجاح'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('manual event code is synced into the generated Flutter source', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    VisualBuilderExport? exported;
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_1')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('visual_builder_layer_node_5')),
      60,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('visual_builder_layer_tree_list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('visual_builder_layer_node_5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_2')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('event_onPressed_5_0')),
      "debugPrint('manual event works');",
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('تصدير').last);
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    expect(exported!.source, contains("debugPrint('manual event works');"));
    expect(tester.takeException(), isNull);
  });

  testWidgets('dragging a message block opens its configuration dialog', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_1')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('visual_builder_layer_node_5')),
      60,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('visual_builder_layer_tree_list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('visual_builder_layer_node_5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_2')));
    await tester.pumpAndSettle();

    final messageTool = find.byKey(
      const ValueKey('visual_builder_logic_tool_showMessage'),
    );
    final blockDropZone = find.byKey(const ValueKey('visual_builder_logic_drop_zone'));
    expect(messageTool, findsOneWidget);
    expect(blockDropZone, findsOneWidget);
    final drag = await tester.startGesture(tester.getCenter(messageTool));
    await tester.pump(const Duration(milliseconds: 250));
    await drag.moveTo(tester.getCenter(blockDropZone));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(find.text('كتلة عرض رسالة'), findsOneWidget);
  });

  testWidgets('visual builder creates and switches between screens', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    expect(find.text('مصمم التطبيقات · 1 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('إضافة شاشة'));
    await tester.pumpAndSettle();
    expect(find.text('إنشاء شاشة جديدة'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).last, 'تفاصيل المنتج');
    await tester.tap(find.text('إنشاء'));
    await tester.pumpAndSettle();

    expect(find.text('مصمم التطبيقات · 2 شاشات'), findsOneWidget);
    expect(find.text('تفاصيل المنتج'), findsWidgets);

    await tester.tap(find.byTooltip('الشاشات والتنقل'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('شاشتي الجديدة').last);
    await tester.pumpAndSettle();

    await _ensureCanvasNodeVisible(tester, find.text('ابدأ الآن'));
    expect(_canvasNode(find.text('ابدأ الآن')), findsOneWidget);
  });

  testWidgets('multi-screen store template wires preview navigation', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byKey(const ValueKey('visual_builder_templates')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تطبيق متجر متكامل · 3 شاشات'));
    await tester.pumpAndSettle();

    expect(find.text('مصمم التطبيقات · 3 شاشات'), findsOneWidget);
    await _ensureCanvasNodeVisible(tester, find.text('تصفح المنتجات'));
    await tester.tap(_canvasNode(find.text('تصفح المنتجات')));
    await tester.pumpAndSettle();
    await _ensureCanvasNodeVisible(tester, find.text('منتج مميز · 49 ر.س'));
    expect(_canvasNode(find.text('منتج مميز · 49 ر.س')), findsOneWidget);
  });
  testWidgets('Flutter export contains every screen and cross-screen routes', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<VisualBuilderExport?>? exported;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () {
            exported = Navigator.of(context).push<VisualBuilderExport>(
              MaterialPageRoute(builder: (_) => const VisualAppBuilderScreen()),
            );
          },
          child: const Text('فتح المصمم'),
        ),
      )),
    ));
    await tester.tap(find.text('فتح المصمم'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_templates')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تطبيق متجر متكامل · 3 شاشات'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تصدير').last);
    await tester.pumpAndSettle();

    final result = await exported;
    expect(result, isNotNull);
    expect(result!.language, 'Dart');
    expect(RegExp(r'class VisualScreen\d+').allMatches(result.source).length, 3);
    expect(result.source, contains('Navigator.of(context).push'));
    expect(result.files.keys, contains('lib/main.dart'));
    expect(result.files.keys, contains('pubspec.yaml'));
  });

  testWidgets('all supported targets export multi-screen navigation', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const targets = <(int, String, String, String, String)>[
      (0, 'Flutter', 'Navigator.of(context).push', 'lib/main.dart', 'EdgeInsets.symmetric(vertical: 6.0)'),
      (1, 'HTML / CSS', 'showScreen(', 'index.html', 'margin:6.0 0'),
      (2, 'React', 'setActiveScreen', 'package.json', 'margin:"6.0px 0"'),
      (3, 'Vue 3', 'activeScreen =', 'package.json', 'margin:6.0 0'),
      (4, 'SwiftUI', 'NavigationLink', 'Package.swift', '.padding(.vertical, 6.0)'),
      (5, 'Jetpack Compose', 'activeScreen =', 'settings.gradle.kts', '.padding(vertical = 6.0.dp)'),
    ];
    for (final target in targets) {
      VisualBuilderExport? exported;
      await tester.pumpWidget(MaterialApp(
        home: VisualAppBuilderScreen(
          key: ValueKey('export-target-${target.$1}'),
          initialTemplateKey: 'app_store',
          initialTarget: target.$1,
          onExport: (value) => exported = value,
          exportOnInit: true,
        ),
      ));
      await tester.pump();
      final result = exported;
      expect(result, isNotNull, reason: 'Export action was not opened for ${target.$2}');
      expect(result!.language, isNotEmpty);
      expect(result.source, contains(target.$3), reason: target.$2);
      expect(result.files.keys, contains(target.$4), reason: target.$2);
      expect(result.files['README.md'], isNotEmpty, reason: '${target.$2} project setup instructions');
      const fontPaths = <String>['assets/fonts/Cairo.ttf', 'fonts/Cairo.ttf', 'public/fonts/Cairo.ttf', 'public/fonts/Cairo.ttf', 'Sources/VisualApp/Resources/Cairo.ttf', 'app/src/main/res/font/cairo.ttf'];
      expect(result.binaryFiles.keys, contains(fontPaths[target.$1]), reason: '${target.$2} bundled Arabic font');
      expect(result.binaryFiles[fontPaths[target.$1]]!.length, greaterThan(100000));
      expect(result.binaryFiles.keys, contains('LICENSES/Cairo-OFL.txt'), reason: '${target.$2} font license');
      expect(result.source, contains(target.$5), reason: '${target.$2} layout styling');
      if (target.$1 == 5) {
        expect(result.files['gradle.properties'], contains('android.useAndroidX=true'));
        expect(result.files['gradle.properties'], contains('org.gradle.jvmargs='));
        expect(result.files['app/build.gradle.kts'], contains('sourceCompatibility = JavaVersion.VERSION_17'));
        expect(result.files['app/build.gradle.kts'], contains('targetCompatibility = JavaVersion.VERSION_17'));
        expect(result.files['app/build.gradle.kts'], contains('kotlinOptions { jvmTarget = "17" }'));
        expect(result.source, contains('import androidx.compose.ui.text.TextStyle'));
        expect(result.source, contains('import androidx.compose.ui.text.font.FontWeight'));
        expect(result.source, contains('import androidx.compose.ui.text.font.FontFamily'));
        expect(result.source, contains('FontFamily(Font(R.font.cairo))'));
      }
      if (target.$1 == 0) {
        expect(result.source, contains('fontFamilyFallback: const ['));
        expect(result.source, contains('Noto Sans Arabic'));
      }
      if (target.$2 == 'HTML / CSS' || target.$2 == 'Vue 3') {
        expect(result.source, contains('Noto Naskh Arabic'));
      }
      if (target.$2 == 'SwiftUI') {
        expect(result.source, contains('#elseif canImport(UIKit)'));
        expect(result.source, contains('UIImage(data: data)'));
        expect(result.source, contains('Image(uiImage: image)'));
        expect(result.source, contains('private func visualImage(from data: Data) -> Image?'));
        expect(result.source, contains('#if os(macOS)'));
        expect(result.source, contains('#endif'));
        expect(result.files['README.md'], contains('first generated VisualScreen<ID>'));
      }

      final fixtureRoot = Platform.environment['VISUAL_BUILDER_FIXTURE_DIR'];
      if (fixtureRoot != null && fixtureRoot.isNotEmpty) {
        const fixtureNames = ['flutter', 'html', 'react', 'vue', 'swiftui', 'compose'];
        await tester.runAsync(() async {
          final projectDirectory = Directory('$fixtureRoot/${fixtureNames[target.$1]}');
          for (final entry in result.files.entries) {
            final output = File('${projectDirectory.path}/${entry.key}');
            await output.parent.create(recursive: true);
            await output.writeAsString(entry.value);
          }
          for (final entry in result.binaryFiles.entries) {
            final output = File('${projectDirectory.path}/${entry.key}');
            await output.parent.create(recursive: true);
            await output.writeAsBytes(entry.value);
          }
        });
      }
    }
  });


  testWidgets('canvas drag handle reorders widgets and export keeps the new order', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<VisualBuilderExport?>? exported;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () {
            exported = Navigator.of(context).push<VisualBuilderExport>(
              MaterialPageRoute(builder: (_) => const VisualAppBuilderScreen()),
            );
          },
          child: const Text('فتح المصمم'),
        ),
      )),
    ));
    await tester.tap(find.text('فتح المصمم'));
    await tester.pumpAndSettle();

    final handle = find.byTooltip('اسحب لإعادة الترتيب').first;
    expect(find.byTooltip('اسحب لإعادة الترتيب'), findsNWidgets(6));
    await _ensureCanvasNodeVisible(tester, find.text('ابدأ الآن'));
    await tester.dragFrom(
      tester.getCenter(handle),
      tester.getCenter(_canvasNode(find.text('ابدأ الآن'))),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('تصدير').last);
    await tester.pumpAndSettle();
    final result = await exported;
    expect(result, isNotNull);
    expect(
      result!.source.indexOf('ابدأ ببناء'),
      lessThan(result.source.indexOf('مرحباً بك')),
    );
  });


  testWidgets('Flutter export safely escapes dollar signs, quotes, and newlines', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<VisualBuilderExport?>? exported;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () {
            exported = Navigator.of(context).push<VisualBuilderExport>(
              MaterialPageRoute(builder: (_) => const VisualAppBuilderScreen()),
            );
          },
          child: const Text('فتح المصمم'),
        ),
      )),
    ));
    await tester.tap(find.text('فتح المصمم'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_0')));
    await tester.pumpAndSettle();
    final exportTextField = find.byType(TextFormField).first;
    await tester.ensureVisible(exportTextField);
    await tester.enterText(exportTextField, r'السعر $25' + '\\n\"عرض\"');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إغلاق اللوحة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تصدير').last);
    await tester.pumpAndSettle();

    final result = await exported;
    expect(result, isNotNull);
    expect(result!.source, contains(r'السعر \$25\n' + '"عرض"'));
  });


  testWidgets('typing into a property field is one undoable edit', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_0')));
    await tester.pumpAndSettle();
    final field = find.byType(TextFormField).first;
    await tester.ensureVisible(field);
    final original = tester.widget<TextFormField>(field).initialValue;
    expect(original, isNotNull);

    await tester.tap(field);
    await tester.enterText(field, 'نص جديد بالكامل');
    await tester.pumpAndSettle();
    expect(find.text('نص جديد بالكامل'), findsWidgets);
    await tester.tap(find.byTooltip('إغلاق اللوحة'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('تراجع'));
    await tester.pumpAndSettle();
    expect(find.text(original!), findsWidgets);
  });

  testWidgets('Flutter canvas alignment is reflected in generated layout code', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<VisualBuilderExport?>? exported;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () {
            exported = Navigator.of(context).push<VisualBuilderExport>(
              MaterialPageRoute(builder: (_) => const VisualAppBuilderScreen()),
            );
          },
          child: const Text('فتح المصمم'),
        ),
      )),
    ));
    await tester.tap(find.text('فتح المصمم'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تمدد بعرض المساحة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('توسيط').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إغلاق اللوحة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تصدير').last);
    await tester.pumpAndSettle();

    final result = await exported;
    expect(result, isNotNull);
    expect(result!.source, contains('AlignmentDirectional.center'));
    expect(result.source, contains('EdgeInsets.symmetric(vertical: 6.0)'));
  });

  testWidgets('selected canvas element can be duplicated with its design properties', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<VisualBuilderExport?>? exported;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () {
            exported = Navigator.of(context).push<VisualBuilderExport>(
              MaterialPageRoute(builder: (_) => const VisualAppBuilderScreen()),
            );
          },
          child: const Text('فتح المصمم'),
        ),
      )),
    ));
    await tester.tap(find.text('فتح المصمم'));
    await tester.pumpAndSettle();
    await _ensureCanvasNodeVisible(tester, find.text('مرحباً بك 👋'));
    await tester.tap(_canvasNode(find.text('مرحباً بك 👋')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('أدوات المصمم'));
    await tester.tap(find.byTooltip('أدوات المصمم'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تكرار العنصر المحدد'));
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    await tester.tap(find.text('تصدير').last);
    await tester.pumpAndSettle();

    final result = await exported;
    expect(result, isNotNull);
    expect('مرحباً بك 👋'.allMatches(result!.source).length, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('group selection applies alignment and equal spacing to all selected elements', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.longPress(_canvasNode(find.text('مرحباً بك 👋')));
    await tester.pumpAndSettle();
    await _ensureCanvasNodeVisible(tester, find.text('ابدأ الآن'));
    await tester.longPress(_canvasNode(find.text('ابدأ الآن')));
    await tester.pumpAndSettle();

    expect(find.text('تم تحديد 2 عناصر · اضغط خصائص العنصر لإدارة المجموعة'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_0')));
    await tester.pumpAndSettle();
    expect(find.text('أدوات المجموعة · 2 عناصر'), findsOneWidget);
    expect(find.text('المسافة الخارجية'), findsOneWidget);
    await tester.tap(find.text('توسيط').last);
    await tester.pumpAndSettle();
    expect(find.text('أدوات المجموعة · 2 عناصر'), findsOneWidget);
    await tester.tap(find.text('توزيع رأسي متساوٍ'));
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    await tester.tap(find.text('توحيد العرض'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('توحيد الارتفاع'));
    await tester.pumpAndSettle();
    expect(find.text('أدوات المجموعة · 2 عناصر'), findsOneWidget);
    await tester.tap(find.text('رفع طبقة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('خفض طبقة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تكرار المجموعة'));
    await tester.pumpAndSettle();
    expect(find.text('أدوات المجموعة · 2 عناصر'), findsOneWidget);
    expect(_canvasNode(find.byWidgetPredicate((widget) => widget is Text && widget.data == 'مرحباً بك 👋')), findsNWidgets(2));
    await tester.tap(find.text('حذف المجموعة'));
    await tester.pumpAndSettle();
    expect(_canvasNode(find.byWidgetPredicate((widget) => widget is Text && widget.data == 'مرحباً بك 👋')), findsOneWidget);
    await tester.tap(find.byTooltip('إغلاق اللوحة'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('تراجع'));
    await tester.pumpAndSettle();
    expect(_canvasNode(find.byWidgetPredicate((widget) => widget is Text && widget.data == 'مرحباً بك 👋')), findsNWidgets(2));
    await tester.tap(find.byTooltip('إعادة'));
    await tester.pumpAndSettle();
    expect(_canvasNode(find.byWidgetPredicate((widget) => widget is Text && widget.data == 'مرحباً بك 👋')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });


  testWidgets('group width matching applies the widest selected width', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<VisualBuilderExport?>? exported;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () {
            exported = Navigator.of(context).push<VisualBuilderExport>(
              MaterialPageRoute(builder: (_) => const VisualAppBuilderScreen()),
            );
          },
          child: const Text('فتح المصمم'),
        ),
      )),
    ));
    await tester.tap(find.text('فتح المصمم'));
    await tester.pumpAndSettle();
    await tester.tap(_canvasNode(find.text('مرحباً بك 👋')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_0')));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Slider).at(4), const Offset(220, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إغلاق اللوحة'));
    await tester.pumpAndSettle();
    await tester.longPress(_canvasNode(find.text('مرحباً بك 👋')));
    await tester.pumpAndSettle();
    await _ensureCanvasNodeVisible(tester, find.text('ابدأ الآن'));
    await tester.longPress(_canvasNode(find.text('ابدأ الآن')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('توحيد العرض'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إغلاق اللوحة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تصدير').last);
    await tester.pumpAndSettle();

    final result = await exported;
    expect(result, isNotNull);
    final List<String?> widths = RegExp(r'SizedBox\(width: ([^,]+), height:')
        .allMatches(result!.source)
        .map((match) => match.group(1))
        .toList();
    expect(widths.length, greaterThanOrEqualTo(3));
    expect(widths[0], isNot('double.infinity'));
    // Generated wrappers contribute both outer and inner width expressions;
    // the selected heading and button are the first and fifth template nodes.
    expect(widths[0], widths[4]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('equal height is applied to selected non-image elements in every export target', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final targets = <(int, String, String)>[
      (0, 'Flutter', 'height: 320.0'),
      (1, 'HTML / CSS', 'height:320.0px'),
      (2, 'React', 'height:320.0'),
      (3, 'Vue 3', 'height:320.0px'),
      (4, 'SwiftUI', '.frame(height: 320.0)'),
      (5, 'Jetpack Compose', '.height(320.0.dp)'),
    ];

    for (final target in targets) {
      VisualBuilderExport? exported;
      await tester.pumpWidget(MaterialApp(
        home: VisualAppBuilderScreen(
          key: ValueKey('visual-builder-target-' + target.$1.toString()),
          initialTarget: target.$1,
          onExport: (value) => exported = value,
        ),
      ));
      await tester.pumpAndSettle();

      // Give the heading a large height and the button a small height.
      await tester.tap(_canvasNode(find.text('مرحباً بك 👋')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_0')));
      await tester.pumpAndSettle();
      final headingSliderFinder=find.byKey(const ValueKey('visual_builder_slider_ارتفاع العنصر · 0 تلقائي'));
      final headingHeightSlider=tester.getRect(headingSliderFinder);
      final headingSlider=tester.widget<Slider>(headingSliderFinder);
      // Exercise the complete Slider callback lifecycle in RTL. The widget's
      // visual track is mirrored, so this avoids coordinate assumptions.
      headingSlider.onChangeStart?.call(headingSlider.value);
      headingSlider.onChanged!(320);
      headingSlider.onChangeEnd?.call(320);
      await tester.pumpAndSettle();
      expect(find.text('320'),findsOneWidget,reason:'Heading height callback must update the selected node.');
      await tester.tap(find.byTooltip('إغلاق اللوحة'));
      await tester.pumpAndSettle();

      await _ensureCanvasNodeVisible(tester, find.text('ابدأ الآن'));
      await tester.tap(_canvasNode(find.text('ابدأ الآن')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_0')));
      await tester.pumpAndSettle();
      // Keep the second node at its default height; group matching must
      // propagate the larger, explicitly configured heading height to it.
      await tester.tap(find.byTooltip('إغلاق اللوحة'));
      await tester.pumpAndSettle();

      await tester.longPress(_canvasNode(find.text('مرحباً بك 👋')));
      await tester.pumpAndSettle();
      final secondNodeText = _canvasNode(find.text('ابدأ الآن'));
      await _ensureCanvasNodeVisible(tester, secondNodeText);
      await tester.pumpAndSettle();
      await tester.longPress(secondNodeText);
      await tester.pumpAndSettle();
      expect(find.text('تم تحديد 2 عناصر · اضغط خصائص العنصر لإدارة المجموعة'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_0')));
      await tester.pumpAndSettle();
      expect(find.text('أدوات المجموعة · 2 عناصر'), findsOneWidget);
      await tester.pumpAndSettle();
      await tester.tap(find.text('توحيد الارتفاع'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('إغلاق اللوحة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تصدير').last);
      await tester.pumpAndSettle();

      expect(exported, isNotNull, reason: target.$2);
      final generated = exported!.source;
      expect(
        target.$3.allMatches(generated).length,
        greaterThanOrEqualTo(2),
        reason: 'Both selected nodes must export the matched height for ' + target.$2 + '; generated length=' + generated.length.toString() + '; screen body=' + generated.substring(generated.indexOf('class VisualScreen').clamp(0,generated.length), (generated.indexOf('class VisualScreen')+1800).clamp(0,generated.length)),
      );
      expect(tester.takeException(), isNull, reason: target.$2);
    }
  });

  testWidgets('undo and redo restore complete screen creation and deletion', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byTooltip('إضافة شاشة'));
    await tester.pumpAndSettle();
    final newScreenField = find.byType(TextFormField).last;
    await tester.ensureVisible(newScreenField);
    await tester.enterText(newScreenField, 'شاشة قابلة للاستعادة');
    await tester.ensureVisible(find.text('إنشاء').last);
    await tester.tap(find.text('إنشاء').last);
    await tester.pumpAndSettle();
    expect(find.text('مصمم التطبيقات · 2 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('تراجع'));
    await tester.pumpAndSettle();
    expect(find.text('مصمم التطبيقات · 1 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('إعادة'));
    await tester.pumpAndSettle();
    expect(find.text('مصمم التطبيقات · 2 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('أدوات المصمم'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حذف الشاشة الحالية'));
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    expect(find.text('مصمم التطبيقات · 1 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('تراجع'));
    await tester.pumpAndSettle();
    expect(find.text('مصمم التطبيقات · 2 شاشات'), findsOneWidget);
    expect(find.text('شاشة قابلة للاستعادة'), findsWidgets);
    expect(tester.takeException(), isNull);
  });


  testWidgets('saved design restores element edits', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_0')));
    await tester.pumpAndSettle();
    final textField = find.byType(TextFormField).first;
    await tester.ensureVisible(textField);
    await tester.enterText(textField, 'محتوى محفوظ');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إغلاق اللوحة'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_0')));
    await tester.pumpAndSettle();
    final temporaryField = find.byType(TextFormField).first;
    await tester.ensureVisible(temporaryField);
    await tester.enterText(temporaryField, 'تغيير مؤقت');
    await tester.pumpAndSettle();
    expect(find.text('تغيير مؤقت'), findsWidgets);
    await tester.tap(find.byTooltip('إغلاق اللوحة'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    expect(find.text('محتوى محفوظ'), findsWidgets);
    expect(find.text('تغيير مؤقت'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reusable component groups can be saved and inserted', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.longPress(_canvasNode(find.text('مرحباً بك 👋')));
    await tester.pumpAndSettle();
    await _ensureCanvasNodeVisible(tester, find.text('ابدأ الآن'));
    await tester.longPress(_canvasNode(find.text('ابدأ الآن')));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('حفظ كمكوّن قابل لإعادة الاستخدام'));
    await tester.pumpAndSettle();
    final componentNameField = find.byType(TextFormField).last;
    await tester.ensureVisible(componentNameField);
    await tester.enterText(componentNameField, 'بطاقة ترحيب');
    await tester.ensureVisible(find.text('حفظ').last);
    await tester.tap(find.text('حفظ').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byTooltip('إدراج مكوّن محفوظ'));
    await tester.tap(find.byTooltip('إدراج مكوّن محفوظ'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('بطاقة ترحيب'));
    await tester.tap(find.text('بطاقة ترحيب'));
    await tester.pumpAndSettle();

    expect(_canvasNode(find.byWidgetPredicate((widget) => widget is Text && widget.data == 'مرحباً بك 👋')), findsNWidgets(2));
    expect(_canvasNode(find.byWidgetPredicate((widget) => widget is Text && widget.data == 'ابدأ الآن')), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });


  testWidgets('export is blocked when design validation finds an empty screen', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    VisualBuilderExport? exported;
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));

    await tester.tap(find.byTooltip('إضافة شاشة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'شاشة غير مكتملة');
    await tester.tap(find.text('إنشاء'));
    await tester.pumpAndSettle();

    final exportAction = find.byKey(const ValueKey('visual_builder_export_action'));
    await tester.ensureVisible(exportAction);
    await tester.tap(exportAction);
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('الشاشة "شاشة غير مكتملة" فارغة'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('design validation reports a clean design and empty screens', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));

    await tester.tap(find.byTooltip('فحص التصميم قبل التصدير'));
    await tester.pumpAndSettle();
    expect(find.text('فحص التصميم: سليم'), findsOneWidget);
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إضافة شاشة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'شاشة فارغة');
    await tester.tap(find.text('إنشاء'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('فحص التصميم قبل التصدير'));
    await tester.pumpAndSettle();
    expect(find.textContaining('الشاشة "شاشة فارغة" فارغة'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });


  testWidgets('saved multi-screen design restores every page and its navigation before export', (tester) async {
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
    expect(find.text('مصمم التطبيقات · 3 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byTooltip('إضافة شاشة'));
    await tester.tap(find.byTooltip('إضافة شاشة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'شاشة مؤقتة');
    await tester.tap(find.text('إنشاء'));
    await tester.pumpAndSettle();
    expect(find.text('مصمم التطبيقات · 4 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    expect(find.text('مصمم التطبيقات · 3 شاشات'), findsOneWidget);
    expect(find.text('شاشة مؤقتة'), findsNothing);

    await tester.ensureVisible(find.byKey(const ValueKey('visual_builder_export_action')));
    await tester.tap(find.byKey(const ValueKey('visual_builder_export_action')));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(RegExp(r'class VisualScreen\d+').allMatches(exported!.source).length, 3);
    expect(exported!.source, contains('Navigator.of(context).push'));
    expect(exported!.source, contains('المنتجات'));
    expect(exported!.source, contains('حسابي'));
    expect(tester.takeException(), isNull);
  });


  testWidgets('equal spacing distributes selected vertical elements consistently in export', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<VisualBuilderExport?>? exported;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () {
            exported = Navigator.of(context).push<VisualBuilderExport>(
              MaterialPageRoute(builder: (_) => const VisualAppBuilderScreen()),
            );
          },
          child: const Text('فتح المصمم'),
        ),
      )),
    ));
    await tester.tap(find.text('فتح المصمم'));
    await tester.pumpAndSettle();

    await tester.tap(_canvasNode(find.text('مرحباً بك 👋')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_0')));
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(const ValueKey('visual_builder_slider_المسافة الخارجية')), const Offset(100, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إغلاق اللوحة'));
    await tester.pumpAndSettle();

    await tester.longPress(_canvasNode(find.text('مرحباً بك 👋')));
    await tester.pumpAndSettle();
    await _ensureCanvasNodeVisible(tester, find.text('ابدأ الآن'));
    await tester.longPress(_canvasNode(find.text('ابدأ الآن')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('توزيع رأسي متساوٍ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إغلاق اللوحة'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('تصدير').last);
    await tester.pumpAndSettle();
    final result = await exported;
    expect(result, isNotNull);
    final spacing = RegExp(r'EdgeInsets.symmetric\(vertical: ([0-9.]+)\)')
        .allMatches(result!.source)
        .map((match) => match.group(1))
        .toList();
    expect(spacing.length, greaterThanOrEqualTo(6));
    // The selected heading and button occupy the first and fifth top-level
    // positions in the six-node login template and must receive equal spacing.
    expect(spacing[0], spacing[4]);
    expect(spacing[0], isNot('6.0'));
    expect(spacing[1], '6.0');
    expect(tester.takeException(), isNull);
  });



  testWidgets('nested container children export recursively to all six targets', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const targets = <(int, String, String)>[
      (0, 'Column(', "اكتب النص هنا"),
      (1, 'flex-direction:column', "اكتب النص هنا"),
      (2, 'flexDirection:"column"', "اكتب النص هنا"),
      (3, 'flex-direction:column', "اكتب النص هنا"),
      (4, 'VStack(', "اكتب النص هنا"),
      (5, 'Column(', "اكتب النص هنا"),
    ];

    var selectedTarget = targets.first.$1;
    Future<VisualBuilderExport?>? exported;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () {
            exported = Navigator.of(context).push<VisualBuilderExport>(
              MaterialPageRoute(
                builder: (_) => VisualAppBuilderScreen(initialTarget: selectedTarget),
              ),
            );
          },
          child: const Text('فتح المصمم'),
        ),
      )),
    ));

    for (final target in targets) {
      selectedTarget = target.$1;
      exported = null;
      await tester.tap(find.text('فتح المصمم'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('visual_builder_add_container')));
      await tester.pumpAndSettle();

      // Use the mobile inspector's explicit nested-add action. This exercises
      // the same tree mutation/export path without depending on platform-
      // sensitive long-press drag coordinates.
      await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('إضافة عنصر داخل الحاوية'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('visual_builder_nested_choice_text')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('تصدير').last);
      await tester.pumpAndSettle();
      final result = await exported;
      // The export future resolves as pop begins; finish the route transition
      // before looking for the launcher on the underlying page.
      await tester.pumpAndSettle();
      expect(result, isNotNull, reason: 'No export result for ${target.$1}');
      expect(result!.source, contains(target.$2), reason: 'Missing nested layout in ${target.$1}');
      expect(result.source, contains(target.$3), reason: 'Missing nested child in ${target.$1}');

      // _export() already pops the pushed MaterialPageRoute after producing
      // the result. Do not pop again: that would remove the root test route
      // and make the launcher disappear on the next target iteration.
      expect(find.text('فتح المصمم'), findsOneWidget);
    }
  });


  testWidgets('reusable component insertion preserves nested children and event blocks', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({
      'bisho_visual_builder_widgets': jsonEncode([
        {
          'name': 'بطاقة مركبة',
          'nodes': [
            {
              'schemaVersion': 1,
              'id': 900,
              'type': 'listView',
              'properties': {
                'text': '',
                'color': 0xFF1F2937,
                'background': 0xFF2563EB,
                'padding': 12,
                'spacing': 6,
                'alignment': 'stretch',
              },
              'events': {},
              'children': [
                {
                  'schemaVersion': 1,
                  'id': 901,
                  'type': 'card',
                  'properties': {
                    'text': 'بطاقة محفوظة',
                    'color': 0xFF1F2937,
                    'background': 0xFF2563EB,
                    'padding': 12,
                    'spacing': 6,
                    'alignment': 'stretch',
                  },
                  'events': {},
                  'children': [
                    {
                      'schemaVersion': 1,
                      'id': 902,
                      'type': 'button',
                      'properties': {
                        'text': 'زر المكوّن المحفوظ',
                        'color': 0xFFFFFFFF,
                        'background': 0xFF2563EB,
                        'padding': 12,
                        'spacing': 6,
                        'alignment': 'stretch',
                      },
                      'events': {
                        '__visualBlocks_onPressed': jsonEncode([
                          {
                            'id': 'saved-message',
                            'type': 'showMessage',
                            'inputs': {'message': 'تم الحفاظ على الحدث'},
                          },
                        ]),
                      },
                      'children': [],
                    },
                  ],
                },
              ],
            },
          ],
        },
      ]),
    });

    VisualBuilderExport? exported;
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));

    await tester.tap(find.byTooltip('إدراج مكوّن محفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('بطاقة مركبة'));
    await tester.pumpAndSettle();

    expect(_canvasNode(find.text('زر المكوّن المحفوظ')), findsOneWidget);
    expect(_canvasNode(find.text('بطاقة محفوظة')), findsOneWidget);
    await tester.tap(find.text('تصدير').last);
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    expect(exported!.source, contains('زر المكوّن المحفوظ'));
    expect(exported!.source, contains('بطاقة محفوظة'));
    expect(exported!.source, contains('تم الحفاظ على الحدث'));
  });

}
