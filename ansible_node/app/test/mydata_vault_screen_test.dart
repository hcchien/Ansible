import 'dart:io';

import 'package:ansible_node/screens/mydata_vault_screen.dart';
import 'package:ansible_node/services/mydata_download_service.dart';
import 'package:ansible_node/services/mydata_derived_credential_request_service.dart';
import 'package:ansible_node/services/mydata_vault.dart';
import 'package:ansible_vc/ansible_vc.dart';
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

  testWidgets('creates exactly one explicitly selected minimal request', (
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
      signatureEnvelope: MyDataSignatureEnvelope.presentUnverified,
    );
    MinimalDerivedClaim? createdClaim;
    await tester.pumpWidget(
      MaterialApp(
        home: MyDataVaultScreen(
          vault: vault,
          holderDid: 'did:plc:holder1234567890',
          downloadGateway: _Gateway(),
          inventoryLoader: () async => [entry],
          derivedRequestRunner: (documentId, claim) async {
            createdClaim = claim;
            final request = DerivedCredentialRequest.create(
              challengeId: 'challenge-1',
              nonce: '0123456789abcdef0123456789abcdef',
              holderDid: 'did:plc:holder1234567890',
              audience: Uri.parse('https://issuer.elix.cool'),
              expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 5)),
              purpose: 'prove_age_over_18',
              consentVersion: 'mydata-derived-v1',
              claim: claim,
              evidenceKind: DerivedEvidenceKind.myDataDocument,
              sourceKind: documentId,
              sourceDigest: entry.sha256Hex,
            );
            return MyDataDerivedCredentialRequestResult(
              request: request,
              sourceGeneration: entry.generation,
              evidenceReceipt: MyDataEvidenceReceipt(
                sessionId: 'challenge-1',
                status: 'verified',
                sourceDigest: entry.sha256Hex,
                verifiedAt: DateTime.utc(2026, 8, 31),
                certificateSha256: 'b' * 64,
                dataFileCount: 1,
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final requestButton = find.byKey(
      const Key('mydata_derived_mydata-household'),
    );
    await tester.scrollUntilVisible(requestButton, 400);
    await tester.drag(find.byType(ListView), const Offset(0, -160));
    await tester.pumpAndSettle();
    await tester.tap(requestButton);
    await tester.pumpAndSettle();

    expect(find.textContaining('先選一項要證明的最小化聲明'), findsOneWidget);
    expect(createdClaim, isNull);
    await tester.tap(find.byKey(const Key('mydata_derived_claim_ageOver18')));
    await tester.pump(const Duration(milliseconds: 300));

    expect(createdClaim, isNull);
    expect(find.text('同意一次性上傳原始資料包？'), findsOneWidget);
    expect(find.textContaining('不保存原檔'), findsOneWidget);
    await tester.tap(find.byKey(const Key('mydata_evidence_upload_confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(createdClaim, MinimalDerivedClaim.ageOver18);
    expect(find.text('最小化請求已建立'), findsOneWidget);
    expect(find.textContaining('一次性驗證 session 已結束'), findsOneWidget);
    await tester.tap(find.byKey(const Key('mydata_derived_done')));
    await tester.pumpAndSettle();
  });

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
    await tester.scrollUntilVisible(requestButton, 400);

    expect(tester.widget<FilledButton>(requestButton).onPressed, isNull);
    expect(find.textContaining('一般「個人下載」沒有可驗證的政府 envelope'), findsOneWidget);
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
