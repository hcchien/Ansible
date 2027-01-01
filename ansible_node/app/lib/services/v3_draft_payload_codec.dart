import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

/// Wire-level draft kind (plaintext only when Backend splits post/reply scopes).
enum V3DraftKind {
  post('post'),
  reply('reply');

  const V3DraftKind(this.wire);
  final String wire;

  static V3DraftKind parse(String raw) => switch (raw) {
    'post' => V3DraftKind.post,
    'reply' => V3DraftKind.reply,
    _ => throw ArgumentError.value(raw, 'kind'),
  };
}

enum V3DraftCodecError {
  missingKey,
  keyMismatch,
  unsupportedEnvelope,
  decryptionFailed,
  plaintextTooLarge,
}

class V3DraftCodecException implements Exception {
  const V3DraftCodecException(this.code, [this.detail]);
  final V3DraftCodecError code;
  final String? detail;

  @override
  String toString() =>
      'V3DraftCodecException($code${detail == null ? '' : ': $detail'})';
}

/// Decrypted draft content + routing metadata stored inside the E2EE envelope.
class V3DraftPlaintext {
  const V3DraftPlaintext({
    this.postType,
    this.boardId,
    this.threadId,
    this.parentPostId,
    this.title = '',
    this.body = '',
    this.metadata = const {},
    this.clientUpdatedAt,
    this.deviceId,
  });

  final String? postType;
  final String? boardId;
  final String? threadId;
  final String? parentPostId;
  final String title;
  final String body;

  /// Preserves all unknown keys written by other clients (e.g. Web).
  final Map<String, dynamic> metadata;
  final DateTime? clientUpdatedAt;
  final String? deviceId;

  bool get isPrivate => metadata['visibility'] == 'private';
  bool get hasUserText => title.trim().isNotEmpty || body.trim().isNotEmpty;

  V3DraftPlaintext copyWith({
    String? postType,
    bool clearPostType = false,
    String? boardId,
    bool clearBoardId = false,
    String? threadId,
    bool clearThreadId = false,
    String? parentPostId,
    bool clearParentPostId = false,
    String? title,
    String? body,
    Map<String, dynamic>? metadata,
    DateTime? clientUpdatedAt,
    String? deviceId,
  }) => V3DraftPlaintext(
    postType: clearPostType ? null : (postType ?? this.postType),
    boardId: clearBoardId ? null : (boardId ?? this.boardId),
    threadId: clearThreadId ? null : (threadId ?? this.threadId),
    parentPostId: clearParentPostId
        ? null
        : (parentPostId ?? this.parentPostId),
    title: title ?? this.title,
    body: body ?? this.body,
    metadata: metadata ?? Map<String, dynamic>.from(this.metadata),
    clientUpdatedAt: clientUpdatedAt ?? this.clientUpdatedAt,
    deviceId: deviceId ?? this.deviceId,
  );

  Map<String, dynamic> toJson() => {
    if (postType != null) 'post_type': postType,
    if (boardId != null) 'board_id': boardId,
    if (threadId != null) 'thread_id': threadId,
    if (parentPostId != null) 'parent_post_id': parentPostId,
    'title': title,
    'body': body,
    'metadata': Map<String, dynamic>.from(metadata),
    if (clientUpdatedAt != null)
      'client_updated_at': clientUpdatedAt!.toUtc().toIso8601String(),
    if (deviceId != null) 'device_id': deviceId,
  };

  factory V3DraftPlaintext.fromJson(Map<String, dynamic> json) {
    final rawMeta = json['metadata'];
    return V3DraftPlaintext(
      postType: json['post_type'] as String?,
      boardId: json['board_id'] as String?,
      threadId: json['thread_id'] as String?,
      parentPostId: json['parent_post_id'] as String?,
      title: json['title'] as String? ?? '',
      body: json['body'] as String? ?? '',
      metadata: rawMeta is Map ? Map<String, dynamic>.from(rawMeta) : const {},
      clientUpdatedAt: json['client_updated_at'] is String
          ? DateTime.tryParse(json['client_updated_at'] as String)
          : null,
      deviceId: json['device_id'] as String?,
    );
  }
}

/// Wire envelope matching the private-board AES-256-GCM envelope style (spec v0.3 §2.2).
class V3DraftEnvelope {
  const V3DraftEnvelope({
    this.v = currentVersion,
    this.alg = algorithmA256Gcm,
    required this.keyId,
    required this.nonce,
    required this.ct,
  });

  static const int currentVersion = 1;
  static const String algorithmA256Gcm = 'A256GCM';

  final int v;
  final String alg;
  final String keyId;

  /// Base64url (no padding) 12-byte nonce.
  final String nonce;

  /// Base64url (no padding) ciphertext || 16-byte GCM tag.
  final String ct;

  Map<String, dynamic> toJson() => {
    'v': v,
    'alg': alg,
    'key_id': keyId,
    'nonce': nonce,
    'ct': ct,
  };

  factory V3DraftEnvelope.fromJson(Map<String, dynamic> json) {
    final v = (json['v'] as num?)?.toInt();
    final alg = json['alg'] as String?;
    final keyId = json['key_id'] as String?;
    final nonce = json['nonce'] as String?;
    final ct = json['ct'] as String?;
    if (v == null ||
        alg == null ||
        keyId == null ||
        nonce == null ||
        ct == null) {
      throw const V3DraftCodecException(
        V3DraftCodecError.unsupportedEnvelope,
        'missing_envelope_fields',
      );
    }
    return V3DraftEnvelope(v: v, alg: alg, keyId: keyId, nonce: nonce, ct: ct);
  }
}

/// Pluggable codec between [V3DraftSyncController] and [V3DraftsClient].
abstract class DraftPayloadCodec {
  Future<bool> hasKey(String accountDid, {String? keyId});

  Future<String?> activeKeyId(String accountDid);

  Future<V3DraftEnvelope> encode({
    required String accountDid,
    required String draftId,
    required V3DraftKind kind,
    required V3DraftPlaintext plaintext,
  });

  Future<V3DraftPlaintext> decode({
    required String accountDid,
    required String draftId,
    required V3DraftKind kind,
    required V3DraftEnvelope envelope,
  });
}

class V3DraftKeyMaterial {
  const V3DraftKeyMaterial({
    required this.keyId,
    required this.generation,
    required this.keyBytes,
  });

  final String keyId;
  final int generation;
  final Uint8List keyBytes;

  Map<String, dynamic> toJson() => {
    'key_id': keyId,
    'generation': generation,
    'key_b64': base64Url.encode(keyBytes),
  };

  factory V3DraftKeyMaterial.fromJson(Map<String, dynamic> json) =>
      V3DraftKeyMaterial(
        keyId: json['key_id'] as String,
        generation: (json['generation'] as num?)?.toInt() ?? 1,
        keyBytes: Uint8List.fromList(
          base64Url.decode(json['key_b64'] as String),
        ),
      );
}

/// Per-account Draft Key (DK) storage in Keychain (ThisDeviceOnly) / Keystore.
class V3DraftKeyStore {
  V3DraftKeyStore({FlutterSecureStorage? storage, Random? random, Uuid? uuid})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
          ),
      _random = random ?? Random.secure(),
      _uuid = uuid ?? const Uuid();

  static final shared = V3DraftKeyStore();

  final FlutterSecureStorage _storage;
  final Random _random;
  final Uuid _uuid;

  static String _storageKey(String accountDid) =>
      'elix.v3.draft_dk.v1.${base64Url.encode(utf8.encode(accountDid))}';

  Future<String?> _readRaw(String key) => _storage.read(key: key);
  Future<void> _writeRaw(String key, String value) =>
      _storage.write(key: key, value: value);
  Future<void> _deleteRaw(String key) => _storage.delete(key: key);

  Future<V3DraftKeyMaterial?> load(String accountDid) async {
    final raw = await _readRaw(_storageKey(accountDid));
    if (raw == null || raw.isEmpty) return null;
    final map = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    final mat = V3DraftKeyMaterial.fromJson(map);
    if (mat.keyBytes.length != 32) return null;
    return mat;
  }

  Future<void> save(String accountDid, V3DraftKeyMaterial key) async {
    if (key.keyBytes.length != 32) {
      throw ArgumentError('Draft key must be 256-bit (32 bytes)');
    }
    await _writeRaw(_storageKey(accountDid), jsonEncode(key.toJson()));
  }

  final Map<String, Future<V3DraftKeyMaterial>> _ensuring = {};

  /// Loads the account DK, generating and storing one only when absent.
  /// Concurrent composers share the same operation.
  Future<V3DraftKeyMaterial> ensure(String accountDid) {
    final pending = _ensuring[accountDid];
    if (pending != null) return pending;
    final future = () async {
      final existing = await load(accountDid);
      if (existing != null) return existing;
      return generateAndSave(accountDid, generation: 1);
    }();
    _ensuring[accountDid] = future;
    return future.whenComplete(() {
      if (identical(_ensuring[accountDid], future)) {
        _ensuring.remove(accountDid);
      }
    });
  }

  Future<Map<String, dynamic>?> readSyncMetadata(String accountDid) async {
    final raw = await _readRaw('${_storageKey(accountDid)}.sync');
    if (raw == null || raw.isEmpty) return null;
    return Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  Future<void> writeSyncMetadata(
    String accountDid,
    Map<String, dynamic> value,
  ) => _writeRaw('${_storageKey(accountDid)}.sync', jsonEncode(value));

  Future<V3DraftKeyMaterial> generateAndSave(
    String accountDid, {
    int generation = 1,
  }) async {
    final mat = generate(generation: generation);
    await save(accountDid, mat);
    return mat;
  }

  V3DraftKeyMaterial generate({required int generation}) {
    final bytes = Uint8List.fromList(
      List<int>.generate(32, (_) => _random.nextInt(256)),
    );
    return V3DraftKeyMaterial(
      keyId: 'dk_${_uuid.v4().toLowerCase()}',
      generation: generation,
      keyBytes: bytes,
    );
  }

  Future<void> delete(String accountDid) => _deleteRaw(_storageKey(accountDid));

  /// Generates a >=128-bit high-entropy Crockford Base32 recovery code
  /// formatted in 5-char groups (26 chars = 130 bits of entropy).
  String generateRecoveryCode() {
    const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
    final chars = List<String>.generate(
      26,
      (_) => alphabet[_random.nextInt(alphabet.length)],
    );
    final buf = StringBuffer();
    for (var i = 0; i < chars.length; i++) {
      if (i > 0 && i % 5 == 0) buf.write('-');
      buf.write(chars[i]);
    }
    return buf.toString();
  }

  /// Normalizes a Crockford Base32 recovery code per spec v0.3 §3.3:
  /// uppercase, strip whitespace/hyphens, map I/L -> 1 and O -> 0.
  static String normalizeRecoveryCode(String raw) {
    return raw
        .toUpperCase()
        .replaceAll(RegExp(r'[\s-]+'), '')
        .replaceAll('I', '1')
        .replaceAll('L', '1')
        .replaceAll('O', '0');
  }
}

/// Real AES-256-GCM E2EE codec with fixed bucket padding and structured AAD.
class E2eDraftPayloadCodec implements DraftPayloadCodec {
  E2eDraftPayloadCodec({
    V3DraftKeyStore? keyStore,
    Uint8List Function()? nonceGenerator,
  }) : _keyStore = keyStore ?? V3DraftKeyStore.shared,
       _nonceGenerator = nonceGenerator ?? _randomNonce;

  /// Fixed padding buckets in bytes (spec v0.3 §2.3).
  static const List<int> paddingBuckets = [1024, 4096, 16384, 65536, 188416];

  /// 184 KiB bucket minus 4-byte uint32 BE length prefix = 188,412 bytes.
  static const int maxPlaintextBytes = 188416 - 4;

  static final AesGcm _aesGcm = AesGcm.with256bits();
  static final Random _secureRandom = Random.secure();

  final V3DraftKeyStore _keyStore;
  final Uint8List Function() _nonceGenerator;

  static Uint8List _randomNonce() => Uint8List.fromList(
    List<int>.generate(12, (_) => _secureRandom.nextInt(256)),
  );

  /// Builds AAD = UTF-8("elix:composer-draft:v1") || 0x00 || account_did || 0x00
  /// || draft_id (lowercase) || 0x00 || key_id || 0x00 || kind.
  static Uint8List buildAad({
    required String accountDid,
    required String draftId,
    required String keyId,
    required V3DraftKind kind,
  }) {
    final builder = BytesBuilder(copy: false);
    void addPart(String s, {bool sep = true}) {
      builder.add(utf8.encode(s));
      if (sep) builder.addByte(0x00);
    }

    addPart('elix:composer-draft:v1');
    addPart(accountDid);
    addPart(draftId.toLowerCase());
    addPart(keyId);
    addPart(kind.wire, sep: false);
    return builder.takeBytes();
  }

  static Uint8List padPlaintext(Uint8List raw) {
    if (raw.length > maxPlaintextBytes) {
      throw V3DraftCodecException(
        V3DraftCodecError.plaintextTooLarge,
        '${raw.length} > $maxPlaintextBytes',
      );
    }
    final needed = raw.length + 4;
    final bucket = paddingBuckets.firstWhere((b) => b >= needed);
    final out = Uint8List(bucket);
    final header = ByteData.sublistView(out, 0, 4);
    header.setUint32(0, raw.length, Endian.big);
    out.setRange(4, 4 + raw.length, raw);
    return out;
  }

  static Uint8List unpadPlaintext(Uint8List padded) {
    if (padded.length < 4) {
      throw const V3DraftCodecException(
        V3DraftCodecError.decryptionFailed,
        'truncated_padding_header',
      );
    }
    final length = ByteData.sublistView(padded, 0, 4).getUint32(0, Endian.big);
    if (length > padded.length - 4) {
      throw const V3DraftCodecException(
        V3DraftCodecError.decryptionFailed,
        'invalid_padding_length',
      );
    }
    return Uint8List.sublistView(padded, 4, 4 + length);
  }

  static String _b64UrlNoPad(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static Uint8List _decodeB64Url(String input) {
    final normalized = base64Url.normalize(input);
    return Uint8List.fromList(base64Url.decode(normalized));
  }

  @override
  Future<bool> hasKey(String accountDid, {String? keyId}) async {
    final key = await _keyStore.load(accountDid);
    if (key == null) return false;
    if (keyId != null && key.keyId != keyId) return false;
    return true;
  }

  @override
  Future<String?> activeKeyId(String accountDid) async {
    return (await _keyStore.load(accountDid))?.keyId;
  }

  @override
  Future<V3DraftEnvelope> encode({
    required String accountDid,
    required String draftId,
    required V3DraftKind kind,
    required V3DraftPlaintext plaintext,
  }) async {
    final key = await _keyStore.load(accountDid);
    if (key == null) {
      throw const V3DraftCodecException(V3DraftCodecError.missingKey);
    }
    final jsonBytes = Uint8List.fromList(
      utf8.encode(jsonEncode(plaintext.toJson())),
    );
    final padded = padPlaintext(jsonBytes);
    final nonce = _nonceGenerator();
    if (nonce.length != 12) {
      throw StateError('AES-256-GCM nonce must be 12 bytes');
    }
    final aad = buildAad(
      accountDid: accountDid,
      draftId: draftId,
      keyId: key.keyId,
      kind: kind,
    );
    final secretBox = await _aesGcm.encrypt(
      padded,
      secretKey: SecretKey(key.keyBytes),
      nonce: nonce,
      aad: aad,
    );
    final combined = Uint8List(
      secretBox.cipherText.length + secretBox.mac.bytes.length,
    );
    combined.setRange(0, secretBox.cipherText.length, secretBox.cipherText);
    combined.setRange(
      secretBox.cipherText.length,
      combined.length,
      secretBox.mac.bytes,
    );
    return V3DraftEnvelope(
      v: V3DraftEnvelope.currentVersion,
      alg: V3DraftEnvelope.algorithmA256Gcm,
      keyId: key.keyId,
      nonce: _b64UrlNoPad(nonce),
      ct: _b64UrlNoPad(combined),
    );
  }

  @override
  Future<V3DraftPlaintext> decode({
    required String accountDid,
    required String draftId,
    required V3DraftKind kind,
    required V3DraftEnvelope envelope,
  }) async {
    if (envelope.v != V3DraftEnvelope.currentVersion ||
        envelope.alg != V3DraftEnvelope.algorithmA256Gcm) {
      throw V3DraftCodecException(
        V3DraftCodecError.unsupportedEnvelope,
        'v=${envelope.v},alg=${envelope.alg}',
      );
    }
    final key = await _keyStore.load(accountDid);
    if (key == null) {
      throw const V3DraftCodecException(V3DraftCodecError.missingKey);
    }
    if (key.keyId != envelope.keyId) {
      throw V3DraftCodecException(
        V3DraftCodecError.keyMismatch,
        'expected=${key.keyId},got=${envelope.keyId}',
      );
    }
    try {
      final nonce = _decodeB64Url(envelope.nonce);
      final combined = _decodeB64Url(envelope.ct);
      if (nonce.length != 12 || combined.length < 16) {
        throw const V3DraftCodecException(
          V3DraftCodecError.decryptionFailed,
          'invalid_ciphertext_length',
        );
      }
      final cipherBytes = combined.sublist(0, combined.length - 16);
      final macBytes = combined.sublist(combined.length - 16);
      final aad = buildAad(
        accountDid: accountDid,
        draftId: draftId,
        keyId: envelope.keyId,
        kind: kind,
      );
      final padded = await _aesGcm.decrypt(
        SecretBox(cipherBytes, nonce: nonce, mac: Mac(macBytes)),
        secretKey: SecretKey(key.keyBytes),
        aad: aad,
      );
      final raw = unpadPlaintext(Uint8List.fromList(padded));
      final map = Map<String, dynamic>.from(
        jsonDecode(utf8.decode(raw)) as Map,
      );
      return V3DraftPlaintext.fromJson(map);
    } on V3DraftCodecException {
      rethrow;
    } on SecretBoxAuthenticationError {
      throw const V3DraftCodecException(
        V3DraftCodecError.decryptionFailed,
        'aead_auth_failed',
      );
    } catch (e) {
      throw V3DraftCodecException(
        V3DraftCodecError.decryptionFailed,
        e.toString(),
      );
    }
  }
}
