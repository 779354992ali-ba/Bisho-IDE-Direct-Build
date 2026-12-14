import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tesseract_ocr/ocr_engine_config.dart';
import 'package:tesseract_ocr/tesseract_ocr.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Tesseract extracts Arabic words from a real rendered image', (tester) async {
    const sample = 'اختبار';
    final painter = TextPainter(
      text: const TextSpan(
        text: sample,
        style: TextStyle(
          fontFamily: 'Cairo',
          color: Colors.black,
          fontSize: 76,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.rtl,
    )..layout();

    final width = (painter.width + 80).ceil();
    final height = (painter.height + 80).ceil();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()));
    canvas.drawColor(Colors.white, BlendMode.src);
    painter.paint(canvas, const Offset(40, 40));
    final image = await recorder.endRecording().toImage(width, height);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    expect(png, isNotNull);

    final temporaryDirectory = await getTemporaryDirectory();
    final imageFile = File('${temporaryDirectory.path}/bisho_arabic_ocr_fixture.png');
    await imageFile.writeAsBytes(png!.buffer.asUint8List(), flush: true);
    try {
      print('Starting native Arabic Tesseract OCR smoke test.');
      final recognized = await TesseractOcr.extractText(
        imageFile.path,
        config: OCRConfig(
          language: 'ara',
          engine: OCREngine.tesseract,
          options: const {
            'tessedit_pageseg_mode': '6',
            'preserve_interword_spaces': '1',
          },
        ),
      ).timeout(const Duration(seconds: 90));
      print('Native Arabic Tesseract OCR returned: $recognized');
      expect(recognized.trim(), isNotEmpty);
      expect(recognized, contains(sample));
    } finally {
      await imageFile.delete();
    }
  });
}
