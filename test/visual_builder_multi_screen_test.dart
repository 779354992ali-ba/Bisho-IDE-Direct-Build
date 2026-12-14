import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

void main() {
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

    expect(find.text('ابدأ الآن'), findsOneWidget);
  });

  testWidgets('multi-screen store template wires preview navigation', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byTooltip('قوالب جاهزة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تطبيق متجر متكامل · 3 شاشات'));
    await tester.pumpAndSettle();

    expect(find.text('مصمم التطبيقات · 3 شاشات'), findsOneWidget);
    await tester.tap(find.text('تصفح المنتجات'));
    await tester.pumpAndSettle();
    expect(find.text('منتج مميز · 49 ر.س'), findsOneWidget);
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
    await tester.tap(find.byTooltip('قوالب جاهزة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تطبيق متجر متكامل · 3 شاشات'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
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
    tester.view.physicalSize = const Size(753, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const targets = <(int, String, String, String, String, String, String)>[
      (0, 'Flutter', 'Navigator.of(context).push', 'lib/main.dart', 'EdgeInsets.symmetric(vertical: 6.0)', 'AlignmentDirectional.center', 'SizedBox(width: 80.0'),
      (1, 'HTML / CSS', 'showScreen(', 'index.html', 'width:80.0px', 'justify-content:center', 'height:'),
      (2, 'React', 'setActiveScreen', 'package.json', 'width:"80.0px"', 'justifyContent:"center"', 'fontSize:'),
      (3, 'Vue 3', 'activeScreen =', 'package.json', 'width:80.0px', 'justify-content:center', 'font-size:'),
      (4, 'SwiftUI', 'NavigationLink', 'Package.swift', '.padding(.vertical, 6.0)', '.center', '.frame(width: 80.0'),
      (5, 'Jetpack Compose', 'activeScreen =', 'settings.gradle.kts', '.width(80.0.dp)', 'Arrangement.Center', 'RoundedCornerShape'),
    ];
    for (final target in targets) {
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
      await tester.tap(find.byTooltip('قوالب جاهزة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تطبيق متجر متكامل · 3 شاشات'));
      // The generated preview includes a remote image. Do not wait for the
      // image/network animation to become idle; the template state is applied
      // synchronously and one frame is sufficient before editing properties.
      await tester.pump(const Duration(milliseconds: 250));
      // Explicitly focus the first canvas node so the inspector is active
      // on both compact and wide layouts before changing its properties.
      await tester.tap(find.byWidgetPredicate(
        (widget) => widget is GestureDetector &&
            widget.key is ValueKey<String> &&
            (widget.key as ValueKey<String>).value.startsWith(
              'visual_builder_canvas_node_',
            ),
      ).first);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('خصائص العنصر'), findsOneWidget);
      await tester.tap(find.byType(DropdownButton<String>).first);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('توسيط').last);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.drag(find.byType(Slider).at(4), const Offset(320, 0));
      await tester.pump(const Duration(milliseconds: 250));
      // Select the export target through its stable key. Tapping the
      // already-selected label alone opens the menu and leaves its barrier
      // over the export action.
      await tester.tap(find.byKey(const ValueKey('visual_builder_target')));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text(target.$2).last);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byTooltip('توليد الكود'));
      await tester.pump(const Duration(milliseconds: 250));

      final pendingExport = exported;
      expect(pendingExport, isNotNull, reason: 'Export action was not opened for ${target.$2}');
      final result = await pendingExport!.timeout(
        const Duration(seconds: 45),
        onTimeout: () => throw TimeoutException('Export did not return for ${target.$2}'),
      );
      expect(result, isNotNull);
      expect(result!.language, isNotEmpty);
      expect(result.source, contains(target.$3), reason: target.$2);
      expect(result.files.keys, contains(target.$4), reason: target.$2);
      expect(result.source, contains(target.$5), reason: '${target.$2} layout styling');
      expect(result.source, contains(target.$6), reason: '${target.$2} alignment');
      expect(result.source, contains(target.$7), reason: '${target.$2} custom width and styling');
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
        final projectDirectory = Directory('$fixtureRoot/${fixtureNames[target.$1]}');
        for (final entry in result.files.entries) {
          final output = File('${projectDirectory.path}/${entry.key}');
          await output.parent.create(recursive: true);
          await output.writeAsString(entry.value);
        }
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
    expect(find.byTooltip('اسحب لإعادة الترتيب'), findsNWidgets(3));
    await tester.dragFrom(
      tester.getCenter(handle),
      tester.getCenter(find.text('ابدأ الآن')),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('توليد الكود'));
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
    await tester.enterText(find.byType(TextFormField).first, r'السعر $25' + '\n"عرض"');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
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
    final field = find.byType(TextFormField).first;
    final original = tester.widget<TextFormField>(field).initialValue;
    expect(original, isNotNull);

    await tester.tap(field);
    await tester.enterText(field, 'نص جديد بالكامل');
    await tester.pumpAndSettle();
    expect(find.text('نص جديد بالكامل'), findsWidgets);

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
    await tester.tap(find.text('تمدد بعرض المساحة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('توسيط').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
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
    await tester.tap(find.text('مرحباً بك 👋').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('تكرار العنصر المحدد'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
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
    await tester.longPress(find.text('مرحباً بك 👋').first);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('ابدأ الآن').first);
    await tester.pumpAndSettle();

    expect(find.text('أدوات المجموعة · 2 عناصر'), findsOneWidget);
    expect(find.text('المسافة الخارجية'), findsOneWidget);
    await tester.tap(find.text('توسيط').last);
    await tester.pumpAndSettle();
    expect(find.text('أدوات المجموعة · 2 عناصر'), findsOneWidget);
    await tester.tap(find.text('توحيد المسافات'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('توحيد العرض'));
    await tester.pumpAndSettle();
    expect(find.text('أدوات المجموعة · 2 عناصر'), findsOneWidget);
    await tester.tap(find.text('رفع طبقة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('خفض طبقة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تكرار المجموعة'));
    await tester.pumpAndSettle();
    expect(find.text('أدوات المجموعة · 2 عناصر'), findsOneWidget);
    expect(find.byWidgetPredicate((widget) => widget is Text && widget.data == 'مرحباً بك 👋'), findsNWidgets(2));
    await tester.tap(find.text('حذف المجموعة'));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((widget) => widget is Text && widget.data == 'مرحباً بك 👋'), findsOneWidget);
    await tester.tap(find.byTooltip('تراجع'));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((widget) => widget is Text && widget.data == 'مرحباً بك 👋'), findsNWidgets(2));
    await tester.tap(find.byTooltip('إعادة'));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((widget) => widget is Text && widget.data == 'مرحباً بك 👋'), findsOneWidget);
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
    await tester.tap(find.text('مرحباً بك 👋').first);
    await tester.pumpAndSettle();

    await tester.drag(find.byType(Slider).at(4), const Offset(220, 0));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('مرحباً بك 👋').first);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('ابدأ الآن').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('توحيد العرض'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    final result = await exported;
    expect(result, isNotNull);
    final List<String?> widths = RegExp(r'SizedBox\(width: ([^,]+), child:')
        .allMatches(result!.source)
        .map((match) => match.group(1))
        .toList();
    expect(widths.length, 3);
    expect(widths[0], isNot('double.infinity'));
    expect(widths[0], widths[2]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('undo and redo restore complete screen creation and deletion', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byTooltip('إضافة شاشة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'شاشة قابلة للاستعادة');
    await tester.tap(find.text('إنشاء'));
    await tester.pumpAndSettle();
    expect(find.text('مصمم التطبيقات · 2 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('تراجع'));
    await tester.pumpAndSettle();
    expect(find.text('مصمم التطبيقات · 1 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('إعادة'));
    await tester.pumpAndSettle();
    expect(find.text('مصمم التطبيقات · 2 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('حذف الشاشة الحالية'));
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
    final textField = find.byType(TextFormField).first;
    await tester.enterText(textField, 'محتوى محفوظ');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).first, 'تغيير مؤقت');
    await tester.pumpAndSettle();
    expect(find.text('تغيير مؤقت'), findsWidgets);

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
    await tester.longPress(find.text('مرحباً بك 👋').first);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('ابدأ الآن').first);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('حفظ كمكوّن قابل لإعادة الاستخدام'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'بطاقة ترحيب');
    await tester.tap(find.text('حفظ').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إدراج مكوّن محفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('بطاقة ترحيب'));
    await tester.pumpAndSettle();

    expect(find.byWidgetPredicate((widget) => widget is Text && widget.data == 'مرحباً بك 👋'), findsNWidgets(2));
    expect(find.byWidgetPredicate((widget) => widget is Text && widget.data == 'ابدأ الآن'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

}
