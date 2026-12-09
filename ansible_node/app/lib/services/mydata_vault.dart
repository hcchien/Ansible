// Portions of the document registry and archive design are derived from
// bonds-tw/backupTW-iOS (Apache License 2.0), MyDataDocumentType.swift,
// MyDataVaultArchive.swift, and MyDataScratch.swift, upstream commit
// 413c827487624bcb5b0bdb93b1560910c2713f75. Modified for Dart and Elix.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'backup_policy_service.dart';

class MyDataVaultException implements Exception {
  const MyDataVaultException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => 'MyDataVaultException($code): $message';
}

class MyDataDocumentType {
  const MyDataDocumentType({
    required this.id,
    required this.titleZh,
    required this.titleEn,
    required this.myDataItemPath,
  });

  final String id;
  final String titleZh;
  final String titleEn;
  final String myDataItemPath;
}

abstract final class MyDataDocumentRegistry {
  static const documents = <MyDataDocumentType>[
    MyDataDocumentType(
      id: 'mydata-income',
      titleZh: '個人所得／財力證明',
      titleEn: 'Income / financial proof',
      myDataItemPath: 'personal/detail/API.syWqjr4flJ',
    ),
    MyDataDocumentType(
      id: 'mydata-labor-insurance',
      titleZh: '勞保投保資料',
      titleEn: 'Labor insurance record',
      myDataItemPath: 'personal/detail/API.UZQkKbsOpz',
    ),
    MyDataDocumentType(
      id: 'mydata-health-insurance',
      titleZh: '健保投退保資料',
      titleEn: 'Health insurance record',
      myDataItemPath: 'personal/detail/API.zH584wn59r',
    ),
    MyDataDocumentType(
      id: 'mydata-nhi-premium',
      titleZh: '健保保費繳納紀錄',
      titleEn: 'Health insurance premium payments',
      myDataItemPath: 'personal/detail/API.1qIr0nM0BT',
    ),
    MyDataDocumentType(
      id: 'mydata-tax-cert',
      titleZh: '綜合所得稅納稅證明',
      titleEn: 'Tax payment certificate',
      myDataItemPath: 'personal/detail/API.TeV2Md7SIx',
    ),
    MyDataDocumentType(
      id: 'mydata-labor-pension',
      titleZh: '勞工退休金提繳資料',
      titleEn: 'Labor pension contribution record',
      myDataItemPath: 'personal/detail/API.yqkllwwTYl',
    ),
    MyDataDocumentType(
      id: 'mydata-land',
      titleZh: '地籍及實價資料',
      titleEn: 'Property record',
      myDataItemPath: 'personal/detail/API.KvvyRZSc5K',
    ),
    MyDataDocumentType(
      id: 'mydata-household',
      titleZh: '現戶全戶戶籍資料',
      titleEn: 'Household registration',
      myDataItemPath: 'personal/detail/API.UDauDOLyZg',
    ),
  ];

  static MyDataDocumentType require(String id) => documents.firstWhere(
    (document) => document.id == id,
    orElse: () => throw const MyDataVaultException(
      'unsupported_document',
      'This MyData document type is not supported.',
    ),
  );
}

enum MyDataMediaType { pdf, zip }

enum MyDataSignatureEnvelope {
  notInspected,
  absent,
  malformed,
  presentUnverified,
  verified,
}

enum MyDataIntegrity { verified, mismatch, originalMissing, metadataMissing }

class MyDataArchiveShape {
  const MyDataArchiveShape({
    required this.entryCount,
    required this.totalUncompressedBytes,
    required this.extensions,
  });

  final int entryCount;
  final int totalUncompressedBytes;
  final List<String> extensions;

  Map<String, Object?> toJson() => {
    'entry_count': entryCount,
    'total_uncompressed_bytes': totalUncompressedBytes,
    'extensions': extensions,
  };

  factory MyDataArchiveShape.fromJson(Map<Object?, Object?> json) =>
      MyDataArchiveShape(
        entryCount: json['entry_count'] as int,
        totalUncompressedBytes: json['total_uncompressed_bytes'] as int,
        extensions: (json['extensions'] as List).cast<String>(),
      );
}

class MyDataVaultEntry {
  const MyDataVaultEntry({
    required this.documentId,
    required this.generation,
    required this.sha256Hex,
    required this.byteLength,
    required this.mediaType,
    required this.fileExtension,
    required this.importedAt,
    required this.signatureEnvelope,
    this.archiveShape,
    this.signatureVerifiedAt,
    this.signerCertificateSha256,
  });

  final String documentId;
  final String generation;
  final String sha256Hex;
  final int byteLength;
  final MyDataMediaType mediaType;
  final String fileExtension;
  final DateTime importedAt;
  final MyDataSignatureEnvelope signatureEnvelope;
  final MyDataArchiveShape? archiveShape;
  final DateTime? signatureVerifiedAt;
  final String? signerCertificateSha256;

  MyDataVaultEntry withVerifiedSignature({
    required DateTime verifiedAt,
    required String certificateSha256,
  }) => MyDataVaultEntry(
    documentId: documentId,
    generation: generation,
    sha256Hex: sha256Hex,
    byteLength: byteLength,
    mediaType: mediaType,
    fileExtension: fileExtension,
    importedAt: importedAt,
    signatureEnvelope: MyDataSignatureEnvelope.verified,
    archiveShape: archiveShape,
    signatureVerifiedAt: verifiedAt.toUtc(),
    signerCertificateSha256: certificateSha256,
  );

  Map<String, Object?> toJson() => {
    'document_id': documentId,
    'generation': generation,
    'sha256': sha256Hex,
    'byte_length': byteLength,
    'media_type': mediaType.name,
    'file_extension': fileExtension,
    'imported_at': importedAt.toUtc().toIso8601String(),
    'signature_envelope': signatureEnvelope.name,
    'archive_shape': archiveShape?.toJson(),
    'signature_verified_at': signatureVerifiedAt?.toUtc().toIso8601String(),
    'signer_certificate_sha256': signerCertificateSha256,
  };

  factory MyDataVaultEntry.fromJson(Map<Object?, Object?> json) {
    final shape = json['archive_shape'];
    return MyDataVaultEntry(
      documentId: json['document_id'] as String,
      generation: json['generation'] as String,
      sha256Hex: json['sha256'] as String,
      byteLength: json['byte_length'] as int,
      mediaType: MyDataMediaType.values.byName(json['media_type'] as String),
      fileExtension: json['file_extension'] as String,
      importedAt: DateTime.parse(json['imported_at'] as String).toUtc(),
      signatureEnvelope: MyDataSignatureEnvelope.values.byName(
        json['signature_envelope'] as String,
      ),
      archiveShape: shape is Map ? MyDataArchiveShape.fromJson(shape) : null,
      signatureVerifiedAt: json['signature_verified_at'] is String
          ? DateTime.parse(json['signature_verified_at'] as String).toUtc()
          : null,
      signerCertificateSha256: json['signer_certificate_sha256'] as String?,
    );
  }
}

class MyDataVault {
  MyDataVault._(this.directory, {DateTime Function()? now})
    : _now = now ?? (() => DateTime.now().toUtc());

  static const directoryName = 'MyDataVault';
  static const maximumOriginalBytes = 25 * 1024 * 1024;
  static const maximumArchiveEntries = 32;
  static const maximumArchiveExpandedBytes = 100 * 1024 * 1024;
  static const maximumCompressionRatio = 100;

  final Directory directory;
  final DateTime Function() _now;

  static Future<MyDataVault> open({
    Directory? directory,
    BackupPolicyService? backupPolicyService,
    DateTime Function()? now,
  }) async {
    final target =
        directory ??
        await (backupPolicyService ?? BackupPolicyService())
            .prepareProtectedNoBackupDirectory(directoryName);
    await target.create(recursive: true);
    final vault = MyDataVault._(target, now: now);
    await vault._removeInterruptedWrites();
    return vault;
  }

  Future<MyDataVaultEntry> importOriginal({
    required String documentId,
    required File source,
  }) async {
    MyDataDocumentRegistry.require(documentId);
    final length = await source.length();
    if (length <= 0 || length > maximumOriginalBytes) {
      throw const MyDataVaultException(
        'invalid_size',
        'MyData original is empty or exceeds the local vault limit.',
      );
    }
    final bytes = await source.readAsBytes();
    if (bytes.length != length) {
      throw const MyDataVaultException(
        'partial_download',
        'MyData download was incomplete.',
      );
    }
    final mediaType = _sniff(bytes);
    final archiveInspection = mediaType == MyDataMediaType.zip
        ? _inspectZip(bytes)
        : null;
    final detectedEnvelope =
        archiveInspection?.signatureEnvelope ?? MyDataSignatureEnvelope.absent;
    final generation = const Uuid().v4();
    final entry = MyDataVaultEntry(
      documentId: documentId,
      generation: generation,
      sha256Hex: sha256.convert(bytes).toString(),
      byteLength: bytes.length,
      mediaType: mediaType,
      fileExtension: mediaType.name,
      importedAt: _now(),
      signatureEnvelope: detectedEnvelope,
      archiveShape: archiveInspection?.shape,
    );

    final stem = _stem(documentId);
    final pendingOriginal = File(
      p.join(directory.path, '.$stem.$generation.original.pending'),
    );
    final pendingMetadata = File(
      p.join(directory.path, '.$stem.$generation.meta.pending'),
    );
    final original = _originalFile(documentId, generation);
    final metadata = _metadataFile(documentId, generation);
    final pointerPending = File(
      p.join(directory.path, '.$stem.$generation.current.pending'),
    );
    final pointer = _pointerFile(documentId);
    try {
      await _writeAndFlush(pendingOriginal, bytes);
      await _writeAndFlush(
        pendingMetadata,
        utf8.encode(jsonEncode(entry.toJson())),
      );
      await pendingOriginal.rename(original.path);
      await pendingMetadata.rename(metadata.path);
      await _writeAndFlush(pointerPending, utf8.encode(generation));
      await pointerPending.rename(pointer.path);
      await _removeOldGenerations(documentId, keeping: generation);
      return entry;
    } on Object {
      for (final file in [pendingOriginal, pendingMetadata, pointerPending]) {
        if (await file.exists()) await file.delete();
      }
      if (await original.exists() && !await pointer.exists()) {
        await original.delete();
      }
      if (await metadata.exists() && !await pointer.exists()) {
        await metadata.delete();
      }
      rethrow;
    }
  }

  Future<List<MyDataVaultEntry>> inventory() async {
    final entries = <MyDataVaultEntry>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.current')) continue;
      final encodedId = p.basenameWithoutExtension(entity.path);
      final documentId = _decodeStem(encodedId);
      if (documentId == null) continue;
      final entry = await readEntry(documentId);
      if (entry != null) entries.add(entry);
    }
    entries.sort((left, right) => right.importedAt.compareTo(left.importedAt));
    return entries;
  }

  Future<MyDataVaultEntry?> readEntry(String documentId) async {
    MyDataDocumentRegistry.require(documentId);
    final generation = await _generation(documentId);
    if (generation == null) return null;
    try {
      final value = jsonDecode(
        await _metadataFile(documentId, generation).readAsString(),
      );
      if (value is! Map) return null;
      final entry = MyDataVaultEntry.fromJson(value);
      if (entry.documentId != documentId || entry.generation != generation) {
        return null;
      }
      return entry;
    } on Object {
      return null;
    }
  }

  Future<File?> original(String documentId) async {
    MyDataDocumentRegistry.require(documentId);
    final generation = await _generation(documentId);
    if (generation == null) return null;
    final file = _originalFile(documentId, generation);
    return await file.exists() ? file : null;
  }

  Future<MyDataIntegrity> integrity(String documentId) async {
    final generation = await _generation(documentId);
    if (generation == null) return MyDataIntegrity.metadataMissing;
    final entry = await readEntry(documentId);
    if (entry == null) return MyDataIntegrity.metadataMissing;
    final file = _originalFile(documentId, generation);
    if (!await file.exists()) return MyDataIntegrity.originalMissing;
    final bytes = await file.readAsBytes();
    return bytes.length == entry.byteLength &&
            sha256.convert(bytes).toString() == entry.sha256Hex
        ? MyDataIntegrity.verified
        : MyDataIntegrity.mismatch;
  }

  Future<MyDataVaultEntry> markSignatureVerified({
    required String documentId,
    required String generation,
    required String sourceDigest,
    required DateTime verifiedAt,
    required String certificateSha256,
  }) async {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(certificateSha256)) {
      throw const MyDataVaultException(
        'invalid_verification_receipt',
        'MyData signature verification receipt is invalid.',
      );
    }
    final current = await readEntry(documentId);
    if (current == null ||
        current.generation != generation ||
        current.sha256Hex != sourceDigest ||
        (current.signatureEnvelope !=
                MyDataSignatureEnvelope.presentUnverified &&
            current.signatureEnvelope != MyDataSignatureEnvelope.verified) ||
        await integrity(documentId) != MyDataIntegrity.verified) {
      throw const MyDataVaultException(
        'source_changed',
        'MyData original changed before signature verification was saved.',
      );
    }
    final updated = current.withVerifiedSignature(
      verifiedAt: verifiedAt,
      certificateSha256: certificateSha256,
    );
    final metadata = _metadataFile(documentId, generation);
    final pending = File(
      p.join(
        directory.path,
        '.${_stem(documentId)}.$generation.verify.pending',
      ),
    );
    try {
      await _writeAndFlush(pending, utf8.encode(jsonEncode(updated.toJson())));
      await pending.rename(metadata.path);
      return updated;
    } on Object {
      if (await pending.exists()) await pending.delete();
      rethrow;
    }
  }

  Future<void> delete(String documentId) async {
    MyDataDocumentRegistry.require(documentId);
    final stem = _stem(documentId);
    await for (final entity in directory.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (entity is File &&
          (name == '$stem.current' || name.startsWith('$stem.'))) {
        await entity.delete();
      }
    }
  }

  Future<void> eraseAll() async {
    if (await directory.exists()) await directory.delete(recursive: true);
    await directory.create(recursive: true);
  }

  Future<String?> _generation(String documentId) async {
    final pointer = _pointerFile(documentId);
    if (!await pointer.exists()) return null;
    final value = (await pointer.readAsString()).trim();
    return RegExp(r'^[0-9a-f-]{36}$').hasMatch(value) ? value : null;
  }

  Future<void> _removeOldGenerations(
    String documentId, {
    required String keeping,
  }) async {
    final stem = _stem(documentId);
    await for (final entity in directory.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (entity is File &&
          name.startsWith('$stem.') &&
          name != '$stem.current' &&
          !name.startsWith('$stem.$keeping.')) {
        await entity.delete();
      }
    }
  }

  Future<void> _removeInterruptedWrites() async {
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is File && p.basename(entity.path).endsWith('.pending')) {
        await entity.delete();
      }
    }
  }

  File _pointerFile(String id) =>
      File(p.join(directory.path, '${_stem(id)}.current'));
  File _originalFile(String id, String generation) =>
      File(p.join(directory.path, '${_stem(id)}.$generation.original'));
  File _metadataFile(String id, String generation) =>
      File(p.join(directory.path, '${_stem(id)}.$generation.meta'));

  static String _stem(String id) {
    if (id.isEmpty || id.length > 256) {
      throw const MyDataVaultException(
        'invalid_document_id',
        'MyData document identifier is invalid.',
      );
    }
    return utf8
        .encode(id)
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  static String? _decodeStem(String value) {
    if (value.isEmpty ||
        value.length.isOdd ||
        !RegExp(r'^[0-9a-f]+$').hasMatch(value)) {
      return null;
    }
    try {
      return utf8.decode([
        for (var index = 0; index < value.length; index += 2)
          int.parse(value.substring(index, index + 2), radix: 16),
      ]);
    } on Object {
      return null;
    }
  }

  static Future<void> _writeAndFlush(File file, List<int> bytes) async {
    final handle = await file.open(mode: FileMode.write);
    try {
      await handle.writeFrom(bytes);
      await handle.flush();
    } finally {
      await handle.close();
    }
  }

  static MyDataMediaType _sniff(Uint8List bytes) {
    if (bytes.length >= 5 &&
        bytes[0] == 0x25 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x44 &&
        bytes[3] == 0x46 &&
        bytes[4] == 0x2d) {
      return MyDataMediaType.pdf;
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x50 &&
        bytes[1] == 0x4b &&
        (bytes[2] == 0x03 || bytes[2] == 0x05 || bytes[2] == 0x07) &&
        (bytes[3] == 0x04 || bytes[3] == 0x06 || bytes[3] == 0x08)) {
      return MyDataMediaType.zip;
    }
    throw const MyDataVaultException(
      'unsupported_media',
      'MyData original is not a supported PDF or ZIP file.',
    );
  }

  static _MyDataArchiveInspection _inspectZip(Uint8List bytes) {
    int u16(int offset) => bytes[offset] | (bytes[offset + 1] << 8);
    int u32(int offset) =>
        bytes[offset] |
        (bytes[offset + 1] << 8) |
        (bytes[offset + 2] << 16) |
        (bytes[offset + 3] << 24);
    bool signature(int offset, int value) =>
        offset >= 0 && offset + 4 <= bytes.length && u32(offset) == value;

    var eocd = -1;
    final floor = bytes.length - 22 - 65535 < 0 ? 0 : bytes.length - 22 - 65535;
    for (var offset = bytes.length - 22; offset >= floor; offset--) {
      if (signature(offset, 0x06054b50) &&
          offset + 22 + u16(offset + 20) == bytes.length) {
        eocd = offset;
        break;
      }
    }
    if (eocd < 0 ||
        u16(eocd + 4) != 0 ||
        u16(eocd + 6) != 0 ||
        u16(eocd + 8) != u16(eocd + 10)) {
      throw const MyDataVaultException(
        'unreadable_archive',
        'ZIP directory is missing or unsupported.',
      );
    }
    final entryCount = u16(eocd + 10);
    final directorySize = u32(eocd + 12);
    final directoryOffset = u32(eocd + 16);
    if (entryCount > maximumArchiveEntries ||
        directoryOffset < 0 ||
        directorySize < 0 ||
        directoryOffset + directorySize > eocd) {
      throw const MyDataVaultException(
        'archive_limit',
        'ZIP exceeds the local archive limits.',
      );
    }

    var cursor = directoryOffset;
    var expanded = 0;
    final extensions = <String>{};
    final names = <String>{};
    for (var index = 0; index < entryCount; index++) {
      if (!signature(cursor, 0x02014b50) || cursor + 46 > bytes.length) {
        throw const MyDataVaultException(
          'unreadable_archive',
          'ZIP directory entry is malformed.',
        );
      }
      final flags = u16(cursor + 8);
      final compressed = u32(cursor + 20);
      final uncompressed = u32(cursor + 24);
      final nameLength = u16(cursor + 28);
      final extraLength = u16(cursor + 30);
      final commentLength = u16(cursor + 32);
      final next = cursor + 46 + nameLength + extraLength + commentLength;
      if (flags & 0x1 != 0 ||
          nameLength == 0 ||
          nameLength > 512 ||
          next > bytes.length) {
        throw const MyDataVaultException(
          'unsafe_archive',
          'ZIP contains an encrypted or malformed entry.',
        );
      }
      final nameBytes = bytes.sublist(cursor + 46, cursor + 46 + nameLength);
      final name = _zipName(nameBytes, utf8Flag: flags & 0x800 != 0);
      if (!_safeArchiveName(name)) {
        throw const MyDataVaultException(
          'unsafe_archive_path',
          'ZIP contains an unsafe entry path.',
        );
      }
      if (!names.add(name)) {
        throw const MyDataVaultException(
          'unsafe_archive',
          'ZIP contains duplicate entry names.',
        );
      }
      if (!name.endsWith('/')) {
        expanded += uncompressed;
        if (expanded > maximumArchiveExpandedBytes ||
            (uncompressed > 1024 * 1024 &&
                (compressed == 0 ||
                    uncompressed > compressed * maximumCompressionRatio))) {
          throw const MyDataVaultException(
            'archive_limit',
            'ZIP expansion exceeds the local archive limits.',
          );
        }
        final extension = p.extension(name).replaceFirst('.', '').toLowerCase();
        extensions.add(extension.isEmpty ? '(none)' : extension);
      }
      cursor = next;
    }
    if (cursor != directoryOffset + directorySize) {
      throw const MyDataVaultException(
        'unreadable_archive',
        'ZIP directory length is inconsistent.',
      );
    }
    const requiredEnvelopeEntries = {
      'META-INFO/manifest.xml',
      'META-INFO/manifest.sha256withrsa',
      'META-INFO/certificate.cer',
    };
    final envelopeCount = requiredEnvelopeEntries.intersection(names).length;
    return _MyDataArchiveInspection(
      shape: MyDataArchiveShape(
        entryCount: entryCount,
        totalUncompressedBytes: expanded,
        extensions: extensions.toList()..sort(),
      ),
      signatureEnvelope: envelopeCount == requiredEnvelopeEntries.length
          ? MyDataSignatureEnvelope.presentUnverified
          : envelopeCount == 0
          ? MyDataSignatureEnvelope.absent
          : MyDataSignatureEnvelope.malformed,
    );
  }

  static String _zipName(List<int> bytes, {required bool utf8Flag}) {
    if (bytes.contains(0)) return '';
    try {
      return utf8Flag ? utf8.decode(bytes) : latin1.decode(bytes);
    } on Object {
      return '';
    }
  }

  static bool _safeArchiveName(String name) {
    if (name.isEmpty ||
        name.startsWith('/') ||
        name.startsWith(r'\') ||
        name.contains(':')) {
      return false;
    }
    final parts = name.replaceAll(r'\', '/').split('/');
    return parts.every((part) => part != '..' && part != '.');
  }
}

class _MyDataArchiveInspection {
  const _MyDataArchiveInspection({
    required this.shape,
    required this.signatureEnvelope,
  });

  final MyDataArchiveShape shape;
  final MyDataSignatureEnvelope signatureEnvelope;
}
