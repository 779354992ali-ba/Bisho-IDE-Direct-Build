import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> openWorkbench(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_data_api')));
    await tester.pumpAndSettle();
    expect(find.text('محاكي API وربط البيانات'), findsOneWidget);
  }

  testWidgets('saves a mock endpoint, receives Success JSON and binds a Text widget in live preview', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await openWorkbench(tester);
    final save = find.byKey(const ValueKey('visual_mock_api_save_endpoint'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('visual_builder_mock_endpoints_v1'), isNotNull);

    final success = find.byKey(const ValueKey('visual_mock_api_test_success'));
    await tester.ensureVisible(success);
    await tester.tap(success);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.pumpAndSettle(const Duration(milliseconds: 350));

    final bindText = find.byKey(const ValueKey('visual_bind_selected_text'));
    await tester.ensureVisible(bindText);
    await tester.tap(bindText);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('visual_builder_live_preview_toggle')));
    await tester.pumpAndSettle();
    expect(find.text('سارة'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('binds a JSON collection to a ListView and renders repeated item templates', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await openWorkbench(tester);
    final bindingField = find.byType(TextField).last;
    await tester.enterText(bindingField, 'products');

    final success = find.byKey(const ValueKey('visual_mock_api_test_success'));
    await tester.ensureVisible(success);
    await tester.tap(success);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.pumpAndSettle(const Duration(milliseconds: 350));

    final bindList = find.byKey(const ValueKey('visual_bind_selected_list'));
    await tester.ensureVisible(bindList);
    await tester.tap(bindList);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('visual_builder_live_preview_toggle')));
    await tester.pumpAndSettle();
    expect(find.text('قلم'), findsOneWidget);
    expect(find.text('دفتر'), findsOneWidget);
    expect(tester.takeException(), isNull);

  testWidgets('shows Loading immediately then the configured Error state', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await openWorkbench(tester);
    final errorButton = find.byKey(const ValueKey('visual_mock_api_test_error'));
    await tester.ensureVisible(errorButton);
    await tester.tap(errorButton);
    await tester.pump();
    expect(find.text('Loading...'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.textContaining('Error 500: تعذر تحميل البيانات'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  });
}
