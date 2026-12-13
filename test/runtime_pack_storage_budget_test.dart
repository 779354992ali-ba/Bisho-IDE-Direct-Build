import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/runtime_pack_storage_budget.dart';

void main() {
  group('RuntimePackStorageBudget', () {
    test('uses the declared expanded size plus download and reserve', () {
      expect(
        RuntimePackStorageBudget.requiredBytes(
          downloadBytes: 100,
          expandedBytes: 500,
        ),
        100 + 500 + RuntimePackStorageBudget.safetyReserveBytes,
      );
    });

    test('uses a conservative expansion estimate for older manifests', () {
      expect(
        RuntimePackStorageBudget.requiredBytes(downloadBytes: 100),
        200 + 2 * RuntimePackStorageBudget.safetyReserveBytes,
      );
    });

    test('rejects invalid or oversized manifest sizes', () {
      expect(
        () => RuntimePackStorageBudget.requiredBytes(downloadBytes: 0),
        throwsArgumentError,
      );
      expect(
        () => RuntimePackStorageBudget.requiredBytes(
          downloadBytes: 100,
          expandedBytes: -1,
        ),
        throwsArgumentError,
      );
      expect(
        () => RuntimePackStorageBudget.requiredBytes(
          downloadBytes: 100,
          expandedBytes: 4 * 1024 * 1024 * 1024,
        ),
        throwsArgumentError,
      );
    });

    test('formats storage values for progress messages', () {
      expect(RuntimePackStorageBudget.formatBytes(1024 * 1024), '1 MB');
      expect(
        RuntimePackStorageBudget.formatBytes(2 * 1024 * 1024 * 1024),
        '2.0 GB',
      );
    });
  });
}
