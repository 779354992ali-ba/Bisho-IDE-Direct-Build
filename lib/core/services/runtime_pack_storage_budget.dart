/// Conservative preflight budget for an optional runtime archive and its extraction.
class RuntimePackStorageBudget {
  RuntimePackStorageBudget._();

  static const int safetyReserveBytes = 256 * 1024 * 1024;
  static const int minimumAvailableInodes = 4096;

  static int requiredBytes({
    required int downloadBytes,
    int? expandedBytes,
  }) {
    if (downloadBytes <= 0 || downloadBytes > 2 * 1024 * 1024 * 1024) {
      throw ArgumentError.value(downloadBytes, 'downloadBytes');
    }
    if (expandedBytes != null &&
        (expandedBytes <= 0 || expandedBytes > 3 * 1024 * 1024 * 1024)) {
      throw ArgumentError.value(expandedBytes, 'expandedBytes');
    }
    final expansion = expandedBytes ??
        (downloadBytes * 3 > downloadBytes + safetyReserveBytes
            ? downloadBytes * 3
            : downloadBytes + safetyReserveBytes);
    return downloadBytes + expansion + safetyReserveBytes;
  }

  static String formatBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
  }
}
