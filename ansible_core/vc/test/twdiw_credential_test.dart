import 'dart:convert';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

void main() {
  const now = '2026-08-31T00:00:00Z';

  test(
    'reads TWDIW SD-JWT after issuer and holder-binding verification',
    () async {
      final verifier = _FakeVerifier(valid: true);
      final fixture = _Fixture();
      final credential = await TwdiwCredentialReader(
        verifier: verifier,
      ).read(fixture.serialized, now: DateTime.parse(now));

      expect(credential.issuerDid, fixture.issuerDid);
      expect(credential.subjectDid, fixture.holderDid);
      expect(credential.credentialType, _Fixture.credentialType);
      expect(credential.disclosures.map((item) => item.name), [
        'name',
        'id_number',
      ]);
      expect(credential.status?.index, 35);
      expect(verifier.messages, hasLength(1));
      expect(verifier.derSignatures.single.first, 0x30);
    },
  );

  test('matches production selective-disclosure digest vectors', () {
    const disclosures = [
      'WyJhOFNHY1VKY2RYTW1aM2VTVVM2eERRIiwibmFtZSIsIumZs-etseeOsiJd',
      'WyJwbHowWFN6LW9CSEUwZTUzTFVBeWNBIiwiaWRfbnVtYmVyIiwiQTIzNDU2Nzg5MCJd',
      'WyJOdGVYcHFIQWNWZ2p2dXpKQUxJQVpBIiwicm9jX2JpcnRoZGF5IiwiMDU3MDYwNSJd',
    ];

    expect(
      _digest(disclosures[1]),
      'ApkeYAR85EzxAHS1ojnNHhG7wnCDyTt4_iCIX2VKxaw',
    );
    expect(
      _digest(disclosures[2]),
      'PDVMnTCDSl0gJrzo9xUwoAhI8YkTZP1BfPiPrCO8tho',
    );
  });

  test('rejects a disclosure not committed by the issuer', () async {
    final fixture = _Fixture();
    final forged = _encodeJson(['salt', 'role', 'administrator']);

    await expectLater(
      TwdiwCredentialReader(
        verifier: _FakeVerifier(valid: true),
      ).read('${fixture.serialized}$forged~', now: DateTime.parse(now)),
      throwsA(
        isA<TwdiwCredentialException>().having(
          (error) => error.code,
          'code',
          'uncommitted_disclosure',
        ),
      ),
    );
  });

  test('rejects a subject DID that does not name the cnf key', () async {
    final fixture = _Fixture(holderMismatch: true);

    await expectLater(
      TwdiwCredentialReader(
        verifier: _FakeVerifier(valid: true),
      ).read(fixture.serialized, now: DateTime.parse(now)),
      throwsA(
        isA<TwdiwCredentialException>().having(
          (error) => error.code,
          'code',
          'holder_binding_mismatch',
        ),
      ),
    );
  });

  test(
    'checks signature before reading attacker-controlled VC claims',
    () async {
      final fixture = _Fixture(omitVc: true);

      await expectLater(
        TwdiwCredentialReader(
          verifier: _FakeVerifier(valid: false),
        ).read(fixture.serialized, now: DateTime.parse(now)),
        throwsA(
          isA<TwdiwCredentialException>().having(
            (error) => error.code,
            'code',
            'invalid_signature',
          ),
        ),
      );
    },
  );

  test('rejects expired credentials at receipt', () async {
    final fixture = _Fixture(expired: true);

    await expectLater(
      TwdiwCredentialReader(verifier: _FakeVerifier(valid: true)).read(
        fixture.serialized,
        now: DateTime.parse(now),
        clockTolerance: Duration.zero,
      ),
      throwsA(
        isA<TwdiwCredentialException>().having(
          (error) => error.code,
          'code',
          'expired',
        ),
      ),
    );
  });
}

class _FakeVerifier implements P256CredentialSignatureVerifier {
  _FakeVerifier({required this.valid});

  final bool valid;
  final messages = <List<int>>[];
  final derSignatures = <List<int>>[];

  @override
  Future<bool> verify({
    required List<int> publicKeyX963,
    required List<int> message,
    required List<int> derSignature,
  }) async {
    messages.add(message);
    derSignatures.add(derSignature);
    return valid;
  }
}

class _Fixture {
  _Fixture({
    this.holderMismatch = false,
    this.expired = false,
    this.omitVc = false,
  });

  static const credentialType = '00000000_demo_drivinglicense_202504251418';
  final bool holderMismatch;
  final bool expired;
  final bool omitVc;
  final issuerX = List<int>.generate(32, (index) => index + 1);
  final issuerY = List<int>.generate(32, (index) => 255 - index);
  final holderX = List<int>.generate(32, (index) => index + 33);
  final holderY = List<int>.generate(32, (index) => 160 - index);

  String get issuerDid => JwkJcsDid.encodeCoordinates(x: issuerX, y: issuerY);
  String get holderDid => JwkJcsDid.encodeCoordinates(
    x: holderMismatch ? issuerX : holderX,
    y: holderMismatch ? issuerY : holderY,
  );

  String get serialized {
    final disclosures = [
      _encodeJson(['salt-1', 'name', '陳筱玲']),
      _encodeJson(['salt-2', 'id_number', 'A234567890']),
    ];
    final subject = {
      '_sd_alg': 'sha-256',
      '_sd': disclosures.map(_digest).toList()..sort(),
    };
    final payload = <String, Object?>{
      'iss': issuerDid,
      'sub': holderDid,
      'nbf':
          DateTime.parse('2026-01-01T00:00:00Z').millisecondsSinceEpoch ~/ 1000,
      'exp':
          DateTime.parse(
            expired ? '2026-01-02T00:00:00Z' : '2027-01-01T00:00:00Z',
          ).millisecondsSinceEpoch ~/
          1000,
      'cnf': {
        'jwk': {
          'crv': 'P-256',
          'kty': 'EC',
          'x': _base64(holderX),
          'y': _base64(holderY),
        },
      },
      if (!omitVc)
        'vc': {
          'type': ['VerifiableCredential', credentialType],
          'credentialSubject': subject,
          'credentialStatus': {
            'statusListCredential': 'https://issuer-vc.wallet.gov.tw/status/r0',
            'statusListIndex': '35',
            'statusPurpose': 'revocation',
          },
        },
    };
    final header = _encodeJson({
      'alg': 'ES256',
      'typ': 'vc+sd-jwt',
      'jku': 'https://issuer-vc.wallet.gov.tw/api/keys',
      'kid': 'key-1',
    });
    final jwt =
        '$header.${_encodeJson(payload)}.${_base64(List<int>.filled(64, 1))}';
    return '$jwt~${disclosures.join('~')}~';
  }
}

String _encodeJson(Object? value) => _base64(utf8.encode(jsonEncode(value)));

String _digest(String encoded) =>
    _base64(sha256.convert(utf8.encode(encoded)).bytes);

String _base64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
