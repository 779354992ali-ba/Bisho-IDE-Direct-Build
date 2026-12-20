import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('visual designer mounts on a phone viewport without exceptions',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: VisualAppBuilderScreen(),
      ),
    );
    await tester.pump();

    expect(find.byType(VisualAppBuilderScreen), findsOneWidget);
    expect(find.text('مرحباً بك 👋'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('visual designer survives a narrow phone viewport',
      (tester) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: VisualAppBuilderScreen(),
      ),
    );
    await tester.pump();

    expect(find.byType(VisualAppBuilderScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
