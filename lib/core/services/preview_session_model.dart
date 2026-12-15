import 'preview_device_catalog.dart';

class PreviewSession {
  PreviewSession({Iterable<String>? deviceIds})
      : _deviceIds = {...?deviceIds};

  final Set<String> _deviceIds;
  PreviewOrientation orientation = PreviewOrientation.portrait;

  List<PreviewDevicePreset> get devices => List.unmodifiable(_deviceIds
      .map(PreviewDeviceCatalog.find)
      .whereType<PreviewDevicePreset>());

  bool addDevice(String id) {
    if (PreviewDeviceCatalog.find(id) == null) return false;
    return _deviceIds.add(id);
  }

  bool removeDevice(String id) => _deviceIds.remove(id);

  void setOrientation(PreviewOrientation value) => orientation = value;

  List<PreviewViewport> viewports() =>
      devices.map((device) => device.viewport(orientation)).toList(growable: false);

  List<String> validate() {
    final errors = <String>[];
    if (_deviceIds.isEmpty) errors.add('at least one device is required');
    for (final device in devices) {
      if (device.logicalWidth <= 0 || device.logicalHeight <= 0) {
        errors.add('${device.id}: invalid viewport');
      }
    }
    return List.unmodifiable(errors);
  }
}
