import 'dart:convert';
import 'dart:io';

import 'package:ansible_node/services/mydata_download_service.dart';
import 'package:ansible_node/services/mydata_vault.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late MyDataVault vault;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('elix-mydata-download-');
    vault = await MyDataVault.open(directory: Directory('${root.path}/vault'));
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test(
    'imports an exact-origin download and always clears native scratch',
    () async {
      final file = File('${root.path}/download.tmp');
      await file.writeAsBytes(utf8.encode('%PDF-1.7\nfixture'));
      final gateway = _Gateway(
        result: MyDataDownloadedFile(
          sessionId: 'session-1',
          documentId: 'mydata-income',
          filePath: file.path,
          sourceOrigin: MyDataDownloadService.trustedOrigin,
        ),
      );

      final entry = await MyDataDownloadService(
        vault: vault,
        gateway: gateway,
      ).downloadAndImport('mydata-income');

      expect(entry?.mediaType, MyDataMediaType.pdf);
      expect((await vault.inventory()).single.documentId, 'mydata-income');
      expect(gateway.cleaned, ['session-1']);
    },
  );

  test(
    'rejects lookalike origin without changing the vault and cleans scratch',
    () async {
      final file = File('${root.path}/download.tmp');
      await file.writeAsBytes(utf8.encode('%PDF-1.7\nfixture'));
      final gateway = _Gateway(
        result: MyDataDownloadedFile(
          sessionId: 'session-2',
          documentId: 'mydata-income',
          filePath: file.path,
          sourceOrigin: 'https://mydata.nat.gov.tw.evil.example',
        ),
      );

      await expectLater(
        MyDataDownloadService(
          vault: vault,
          gateway: gateway,
        ).downloadAndImport('mydata-income'),
        throwsA(
          isA<MyDataDownloadException>().having(
            (error) => error.code,
            'code',
            'untrusted_download',
          ),
        ),
      );
      expect(await vault.inventory(), isEmpty);
      expect(gateway.cleaned, ['session-2']);
    },
  );
}

class _Gateway implements MyDataDownloadGateway {
  _Gateway({required this.result});
  final MyDataDownloadedFile result;
  final cleaned = <String>[];

  @override
  Future<void> cleanup(String sessionId) async => cleaned.add(sessionId);

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<MyDataDownloadedFile?> start(MyDataDocumentType document) async =>
      result;
}
