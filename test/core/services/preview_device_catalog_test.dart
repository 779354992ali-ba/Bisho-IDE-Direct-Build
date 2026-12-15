import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/preview_device_catalog.dart';

void main() {
  test('provides phone and tablet logical viewports', () {
    final phone = PreviewDeviceCatalog.find('phone-large')!;
    final tablet = PreviewDeviceCatalog.find('tablet')!;
    expect(phone.deviceClass, PreviewDeviceClass.phone);
    expect(tablet.deviceClass, PreviewDeviceClass.tablet);
    expect(phone.viewport(PreviewOrientation.portrait).width, 360);
    expect(phone.viewport(PreviewOrientation.portrait).height, 800);
  });

  test('swaps dimensions for landscape without changing the preset', () {
    final preset = PreviewDeviceCatalog.find('phone-small')!;
    final viewport = preset.viewport(PreviewOrientation.landscape);
    expect(viewport.width, 640);
    expect(viewport.height, 360);
    expect(viewport.preset.id, 'phone-small');
    expect(viewport.aspectRatio, closeTo(16 / 9, 0.001));
  });

  test('returns null for unknown preset ids', () {
    expect(PreviewDeviceCatalog.find('watch'), isNull);
  });
}
