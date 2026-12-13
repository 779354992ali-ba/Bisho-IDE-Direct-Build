import 'package:flutter/material.dart';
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
    await tester.enterText(find.byType(TextField).last, 'تفاصيل المنتج');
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
}
