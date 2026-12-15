enum PreviewOrientation { portrait, landscape }

enum PreviewDeviceClass { phone, tablet }

class PreviewDevicePreset {
  const PreviewDevicePreset({
    required this.id,
    required this.name,
    required this.deviceClass,
    required this.width,
    required this.height,
    this.devicePixelRatio = 1,
  });

  final String id;
  final String name;
  final PreviewDeviceClass deviceClass;
  final double width;
  final double height;
  final double devicePixelRatio;

  double get logicalWidth => width / devicePixelRatio;
  double get logicalHeight => height / devicePixelRatio;

  PreviewViewport viewport(PreviewOrientation orientation) {
    final landscape = orientation == PreviewOrientation.landscape;
    return PreviewViewport(
      preset: this,
      orientation: orientation,
      width: landscape ? logicalHeight : logicalWidth,
      height: landscape ? logicalWidth : logicalHeight,
    );
  }
}

class PreviewViewport {
  const PreviewViewport({
    required this.preset,
    required this.orientation,
    required this.width,
    required this.height,
  });

  final PreviewDevicePreset preset;
  final PreviewOrientation orientation;
  final double width;
  final double height;

  double get aspectRatio => height == 0 ? 0 : width / height;
}

class PreviewDeviceCatalog {
  const PreviewDeviceCatalog._();

  static const presets = <PreviewDevicePreset>[
    PreviewDevicePreset(
      id: 'phone-small',
      name: 'Phone small',
      deviceClass: PreviewDeviceClass.phone,
      width: 720,
      height: 1280,
      devicePixelRatio: 2,
    ),
    PreviewDevicePreset(
      id: 'phone-large',
      name: 'Phone large',
      deviceClass: PreviewDeviceClass.phone,
      width: 1080,
      height: 2400,
      devicePixelRatio: 3,
    ),
    PreviewDevicePreset(
      id: 'tablet',
      name: 'Tablet',
      deviceClass: PreviewDeviceClass.tablet,
      width: 1600,
      height: 2560,
      devicePixelRatio: 2,
    ),
  ];

  static PreviewDevicePreset? find(String id) {
    for (final preset in presets) {
      if (preset.id == id) return preset;
    }
    return null;
  }
}
