import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/language_runtime_catalog.dart';
import 'package:bisho_ide/core/services/language_runtime_pack_service.dart';
void main() {
  group('LanguageRuntimeCatalog', () {
    test('lists ARM64 engines and enables only packaged runtimes', () {
      expect(LanguageRuntimeCatalog.runtimes.map((item)=>item.id),containsAll([
        'python','node','java','php','ruby','go','rust','clang','dotnet','lua','perl','bash',
        'dart','kotlin','swift','powershell','typescript','sql','r','elixir','haskell','julia'
      ]));
      expect(LanguageRuntimeCatalog.downloadable.map((item)=>item.id),containsAll([
        'python','dart','node','java','php','ruby','go','rust','clang','dotnet','lua','perl','bash','kotlin','sql','powershell','r','typescript','elixir'
      ]));
      expect(LanguageRuntimeCatalog.byId('python')!.canDownload,isTrue);
      expect(LanguageRuntimeCatalog.byId('dart')!.canDownload,isTrue);
      expect(LanguageRuntimePackService.supportedRuntimeIds,contains('dart'));
      expect(LanguageRuntimePackService.supportedRuntimeIds,contains('python'));
      expect(LanguageRuntimePackService.supportedRuntimeIds,contains('sql'));
      expect(LanguageRuntimePackService.supportedRuntimeIds,contains('r'));
      expect(LanguageRuntimePackService.supportedRuntimeIds,contains('typescript'));
      expect(LanguageRuntimePackService.supportedRuntimeIds,contains('powershell'));
      expect(LanguageRuntimePackService.supportedRuntimeIds,contains('elixir'));
      expect(LanguageRuntimePackService.supportedRuntimeIds,contains('haskell'));
      for(final id in ['swift','haskell','julia']) {
        expect(LanguageRuntimeCatalog.byId(id)!.canDownload,isFalse);
      }
    });
    test('keeps preparing runtimes disabled', () {
      for(final runtime in LanguageRuntimeCatalog.runtimes.where((item)=>item.state==RuntimeReleaseState.preparing)) {
        expect(runtime.canDownload,isFalse,reason:runtime.id);
      }
    });
    test('looks up runtimes by stable id', () {
      expect(LanguageRuntimeCatalog.byId('python')?.name,'Python');
      expect(LanguageRuntimeCatalog.byId('missing'),isNull);
    });
  });
}
