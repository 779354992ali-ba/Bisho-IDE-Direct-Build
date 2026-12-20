import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:share_plus/share_plus.dart';

class ProjectArchiveShareService {
  const ProjectArchiveShareService({this.maxBytes = 256 * 1024 * 1024});
  final int maxBytes;

  Future<void> shareZip({
    required Uint8List bytes,
    required String fileName,
    String? projectName,
  }) async {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('ملف ZIP فارغ أو يتجاوز الحد المسموح للمشاركة.');
    }
    final safeName = fileName.trim();
    if (safeName.isEmpty || safeName.contains('/') || safeName.contains(r'\') ||
        !safeName.toLowerCase().endsWith('.zip')) {
      throw const FormatException('اسم ملف ZIP غير صالح للمشاركة.');
    }
    final message = projectName == null || projectName.trim().isEmpty
        ? 'مشروع تم تصديره من Bisho IDE'
        : 'مشروع ' + projectName.trim() + ' تم تصديره من Bisho IDE';
    await Share.shareXFiles(
      [XFile.fromData(bytes, mimeType: 'application/zip', name: safeName)],
      text: message,
    );
  }
}
