import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/preview_device_catalog.dart';
import 'package:bisho_ide/core/services/preview_session_model.dart';

void main() {
  test('manages valid devices and orientation viewports', () {
    final session = PreviewSession();
    expect(session.addDevice('phone-small'), isTrue);
    expect(session.addDevice('unknown'), isFalse);
    session.setOrientation(PreviewOrientation.landscape);
    final viewport = session.viewports().single;
    expect(viewport.width, 640);
    expect(viewport.height, 360);
    expect(session.validate(), isEmpty);
    expect(session.removeDevice('phone-small'), isTrue);
    expect(session.validate(), isNotEmpty);
  });
}
