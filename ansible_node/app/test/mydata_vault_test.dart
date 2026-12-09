import 'dart:convert';
import 'dart:io';

import 'package:ansible_node/services/mydata_vault.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('elix-mydata-vault-test-');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('registry exposes the eight initial MyData document kinds', () {
    expect(MyDataDocumentRegistry.documents, hasLength(8));
    expect(
      MyDataDocumentRegistry.documents.map((item) => item.id).toSet(),
      containsAll({
        'mydata-income',
        'mydata-labor-insurance',
        'mydata-health-insurance',
        'mydata-nhi-premium',
        'mydata-tax-cert',
        'mydata-labor-pension',
        'mydata-land',
        'mydata-household',
      }),
    );
  });

  test(
    'imports PDF under generated names and restores inventory after restart',
    () async {
      final source = File('${root.path}/陳小姐所得資料.pdf');
      await source.writeAsBytes(utf8.encode('%PDF-1.7\nfixture'));
      final vaultDirectory = Directory('${root.path}/vault');
      final vault = await MyDataVault.open(
        directory: vaultDirectory,
        now: () => DateTime.utc(2026, 8, 31),
      );

      final entry = await vault.importOriginal(
        documentId: 'mydata-income',
        source: source,
      );

      expect(entry.mediaType, MyDataMediaType.pdf);
      expect(entry.fileExtension, 'pdf');
      expect(await vault.integrity('mydata-income'), MyDataIntegrity.verified);
      final names = await vaultDirectory
          .list()
          .map((entity) => entity.uri.pathSegments.last)
          .toList();
      expect(names.join(' '), isNot(contains('陳小姐')));
      expect(names.join(' '), isNot(contains(source.uri.pathSegments.last)));

      final restarted = await MyDataVault.open(directory: vaultDirectory);
      final inventory = await restarted.inventory();
      expect(inventory, hasLength(1));
      expect(inventory.single.documentId, 'mydata-income');
      expect(inventory.single.sha256Hex, entry.sha256Hex);
    },
  );

  test(
    'invalid replacement leaves the last complete generation available',
    () async {
      final first = File('${root.path}/first.bin')
        ..writeAsBytesSync(utf8.encode('%PDF-1.7\nfirst'));
      final invalid = File('${root.path}/second.bin')
        ..writeAsBytesSync(utf8.encode('<html>not a document</html>'));
      final vault = await MyDataVault.open(
        directory: Directory('${root.path}/vault'),
      );
      final original = await vault.importOriginal(
        documentId: 'mydata-tax-cert',
        source: first,
      );

      await expectLater(
        vault.importOriginal(documentId: 'mydata-tax-cert', source: invalid),
        throwsA(
          isA<MyDataVaultException>().having(
            (error) => error.code,
            'code',
            'unsupported_media',
          ),
        ),
      );

      expect(
        (await vault.readEntry('mydata-tax-cert'))?.generation,
        original.generation,
      );
      expect(
        await vault.integrity('mydata-tax-cert'),
        MyDataIntegrity.verified,
      );
    },
  );

  test(
    'detects tampering and supports idempotent one-item and erase-all deletion',
    () async {
      final source = File('${root.path}/source.pdf')
        ..writeAsBytesSync(utf8.encode('%PDF-1.4\nsource'));
      final vault = await MyDataVault.open(
        directory: Directory('${root.path}/vault'),
      );
      await vault.importOriginal(documentId: 'mydata-land', source: source);
      final original = await vault.original('mydata-land');
      await original!.writeAsBytes(utf8.encode('%PDF-1.4\ntampered'));

      expect(await vault.integrity('mydata-land'), MyDataIntegrity.mismatch);
      await vault.delete('mydata-land');
      await vault.delete('mydata-land');
      expect(await vault.inventory(), isEmpty);

      await vault.importOriginal(documentId: 'mydata-land', source: source);
      await vault.eraseAll();
      await vault.eraseAll();
      expect(await vault.inventory(), isEmpty);
    },
  );

  test('inspects ZIP shape without extracting filenames or contents', () async {
    final source = File('${root.path}/source.zip')
      ..writeAsBytesSync(_zip({'record.pdf': utf8.encode('%PDF-1.7\nrecord')}));
    final vault = await MyDataVault.open(
      directory: Directory('${root.path}/vault'),
    );

    final entry = await vault.importOriginal(
      documentId: 'mydata-household',
      source: source,
    );

    expect(entry.mediaType, MyDataMediaType.zip);
    expect(entry.archiveShape?.entryCount, 1);
    expect(entry.archiveShape?.extensions, ['pdf']);
    expect(entry.signatureEnvelope, MyDataSignatureEnvelope.absent);
    expect(await vault.integrity('mydata-household'), MyDataIntegrity.verified);
  });

  test('detects complete and partial government envelope structure', () async {
    final vault = await MyDataVault.open(
      directory: Directory('${root.path}/vault'),
    );
    final complete = File('${root.path}/complete.zip')
      ..writeAsBytesSync(
        _zip({
          'META-INFO/manifest.xml': utf8.encode('<manifest/>'),
          'META-INFO/manifest.sha256withrsa': [1, 2, 3],
          'META-INFO/certificate.cer': utf8.encode('certificate'),
          'record.json': utf8.encode('{}'),
        }),
      );
    final entry = await vault.importOriginal(
      documentId: 'mydata-household',
      source: complete,
    );
    expect(entry.signatureEnvelope, MyDataSignatureEnvelope.presentUnverified);

    final partial = File('${root.path}/partial.zip')
      ..writeAsBytesSync(
        _zip({
          'META-INFO/manifest.xml': utf8.encode('<manifest/>'),
          'record.json': utf8.encode('{}'),
        }),
      );
    final partialEntry = await vault.importOriginal(
      documentId: 'mydata-household',
      source: partial,
    );
    expect(partialEntry.signatureEnvelope, MyDataSignatureEnvelope.malformed);
  });

  test(
    'persists an Issuer verification receipt only for current bytes',
    () async {
      final directory = Directory('${root.path}/vault');
      final source = File('${root.path}/complete.zip')
        ..writeAsBytesSync(
          _zip({
            'META-INFO/manifest.xml': utf8.encode('<manifest/>'),
            'META-INFO/manifest.sha256withrsa': [1, 2, 3],
            'META-INFO/certificate.cer': utf8.encode('certificate'),
            'record.json': utf8.encode('{}'),
          }),
        );
      final vault = await MyDataVault.open(directory: directory);
      final entry = await vault.importOriginal(
        documentId: 'mydata-household',
        source: source,
      );
      final verifiedAt = DateTime.utc(2026, 8, 31, 12);
      await vault.markSignatureVerified(
        documentId: entry.documentId,
        generation: entry.generation,
        sourceDigest: entry.sha256Hex,
        verifiedAt: verifiedAt,
        certificateSha256: 'b' * 64,
      );
      final restored = await MyDataVault.open(directory: directory);
      final verified = await restored.readEntry('mydata-household');
      expect(verified?.signatureEnvelope, MyDataSignatureEnvelope.verified);
      expect(verified?.signatureVerifiedAt, verifiedAt);
      expect(verified?.signerCertificateSha256, 'b' * 64);

      await expectLater(
        restored.markSignatureVerified(
          documentId: entry.documentId,
          generation: entry.generation,
          sourceDigest: 'a' * 64,
          verifiedAt: verifiedAt,
          certificateSha256: 'b' * 64,
        ),
        throwsA(
          isA<MyDataVaultException>().having(
            (error) => error.code,
            'code',
            'source_changed',
          ),
        ),
      );
    },
  );

  test(
    'refuses ZIP traversal, too many entries, and compression bombs',
    () async {
      final vault = await MyDataVault.open(
        directory: Directory('${root.path}/vault'),
      );
      final traversal = File('${root.path}/traversal.zip')
        ..writeAsBytesSync(
          _zip({
            '../outside.pdf': [1],
          }),
        );
      await expectLater(
        vault.importOriginal(documentId: 'mydata-income', source: traversal),
        throwsA(
          isA<MyDataVaultException>().having(
            (error) => error.code,
            'code',
            'unsafe_archive_path',
          ),
        ),
      );

      final many = File('${root.path}/many.zip')
        ..writeAsBytesSync(
          _zip({
            for (var index = 0; index < 33; index++) '$index.pdf': [index],
          }),
        );
      await expectLater(
        vault.importOriginal(documentId: 'mydata-income', source: many),
        throwsA(isA<MyDataVaultException>()),
      );

      final bomb = File('${root.path}/bomb.zip')
        ..writeAsBytesSync(
          _zip({
            'bomb.pdf': [1],
          }, declaredUncompressedSize: 2 * 1024 * 1024),
        );
      await expectLater(
        vault.importOriginal(documentId: 'mydata-income', source: bomb),
        throwsA(
          isA<MyDataVaultException>().having(
            (error) => error.code,
            'code',
            'archive_limit',
          ),
        ),
      );
    },
  );

  test('removes interrupted pending writes when opening the vault', () async {
    final directory = Directory('${root.path}/vault')..createSync();
    final pending = File('${directory.path}/.secret.pending')
      ..writeAsStringSync('partial personal data');

    await MyDataVault.open(directory: directory);

    expect(await pending.exists(), isFalse);
  });
}

List<int> _zip(
  Map<String, List<int>> entries, {
  int? declaredUncompressedSize,
}) {
  final local = <int>[];
  final central = <int>[];
  var offset = 0;
  for (final item in entries.entries) {
    final name = utf8.encode(item.key);
    final data = item.value;
    final size = declaredUncompressedSize ?? data.length;
    final localHeader = <int>[
      ..._u32(0x04034b50),
      ..._u16(20),
      ..._u16(0x800),
      ..._u16(0),
      ..._u16(0),
      ..._u16(0),
      ..._u32(0),
      ..._u32(data.length),
      ..._u32(size),
      ..._u16(name.length),
      ..._u16(0),
      ...name,
      ...data,
    ];
    central.addAll([
      ..._u32(0x02014b50),
      ..._u16(20),
      ..._u16(20),
      ..._u16(0x800),
      ..._u16(0),
      ..._u16(0),
      ..._u16(0),
      ..._u32(0),
      ..._u32(data.length),
      ..._u32(size),
      ..._u16(name.length),
      ..._u16(0),
      ..._u16(0),
      ..._u16(0),
      ..._u16(0),
      ..._u32(0),
      ..._u32(offset),
      ...name,
    ]);
    local.addAll(localHeader);
    offset += localHeader.length;
  }
  final eocd = [
    ..._u32(0x06054b50),
    ..._u16(0),
    ..._u16(0),
    ..._u16(entries.length),
    ..._u16(entries.length),
    ..._u32(central.length),
    ..._u32(local.length),
    ..._u16(0),
  ];
  return [...local, ...central, ...eocd];
}

List<int> _u16(int value) => [value & 0xff, value >> 8 & 0xff];
List<int> _u32(int value) => [
  value & 0xff,
  value >> 8 & 0xff,
  value >> 16 & 0xff,
  value >> 24 & 0xff,
];
