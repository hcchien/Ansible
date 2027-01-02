import 'dart:io';

import 'package:ansible_node/screens/mydata_vault_screen.dart';
import 'package:ansible_node/services/mydata_download_service.dart';
import 'package:ansible_node/services/mydata_vault.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late MyDataVault vault;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('elix-mydata-ui-');
    vault = await MyDataVault.open(directory: Directory('${root.path}/vault'));
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  testWidgets(
    'shows eight document types and imports only after confirmation',
    (tester) async {
      final gateway = _Gateway();
      final inventory = <MyDataVaultEntry>[];
      await tester.pumpWidget(
        MaterialApp(
          home: MyDataVaultScreen(
            vault: vault,
            holderDid: 'did:plc:holder1234567890',
            downloadGateway: gateway,
            inventoryLoader: () async => List.of(inventory),
            downloadRunner: (documentId) async {
              gateway.started.add(documentId);
              final entry = MyDataVaultEntry(
                documentId: documentId,
                generation: 'generation',
                sha256Hex: 'hash',
                byteLength: 1024,
                mediaType: MyDataMediaType.pdf,
                fileExtension: 'pdf',
                importedAt: DateTime.utc(2026, 8, 31),
                signatureEnvelope: MyDataSignatureEnvelope.notInspected,
              );
              inventory.add(entry);
              return entry;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('個人所得／財力證明'), findsOneWidget);
      expect(find.text('尚未下載'), findsWidgets);

      await tester.tap(find.byKey(const Key('mydata_download_mydata-income')));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('從 MyData 下載？'), findsOneWidget);
      expect(gateway.started, isEmpty);

      await tester.tap(find.byKey(const Key('mydata_download_confirm')));
      await tester.pumpAndSettle();

      expect(gateway.started, ['mydata-income']);
      expect(find.textContaining('已存於本機'), findsOneWidget);
    },
  );

  testWidgets('keeps request unavailable when signature is unverified', (
    tester,
  ) async {
    final entry = MyDataVaultEntry(
      documentId: 'mydata-household',
      generation: 'generation',
      sha256Hex: 'a' * 64,
      byteLength: 2048,
      mediaType: MyDataMediaType.pdf,
      fileExtension: 'pdf',
      importedAt: DateTime.utc(2026, 8, 31),
      signatureEnvelope: MyDataSignatureEnvelope.absent,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MyDataVaultScreen(
          vault: vault,
          holderDid: 'did:plc:holder1234567890',
          downloadGateway: _Gateway(),
          inventoryLoader: () async => [entry],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final requestButton = find.byKey(
      const Key('mydata_derived_mydata-household'),
    );
    expect(requestButton, findsNothing);
  });
}

class _Gateway implements MyDataDownloadGateway {
  final started = <String>[];

  @override
  Future<void> cleanup(String sessionId) async {}

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<MyDataDownloadedFile?> start(MyDataDocumentType document) async =>
      null;
}
