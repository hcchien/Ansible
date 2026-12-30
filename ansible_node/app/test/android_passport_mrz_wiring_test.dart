import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const kotlinDir = 'android/app/src/main/kotlin/io/trisaura/ansible_node';

  test('Android registers the elix/passport_mrz channel used by Dart', () {
    final dart = File('../../ansible_core/vc/lib/src/nfc_passport_reader.dart')
        .readAsStringSync();
    final main = File('$kotlinDir/MainActivity.kt').readAsStringSync();
    expect(dart, contains("MethodChannel('elix/passport_mrz')"));
    expect(main, contains('"elix/passport_mrz"'));
    expect(main, contains('"scan" -> passportMrzScanner.scan(result)'));
  });

  test('Android MRZ scanner reports the same error codes as iOS', () {
    final ios = File('ios/Runner/PassportMRZScanner.swift').readAsStringSync();
    final android =
        File('$kotlinDir/AndroidPassportMrzScanner.kt').readAsStringSync();
    for (final code in [
      'mrz_scan_busy',
      'camera_unavailable',
      'mrz_scan_cancelled',
      'mrz_image_invalid',
      'mrz_ocr_failed',
    ]) {
      expect(ios, contains(code), reason: 'iOS $code');
      expect(android, contains(code), reason: 'Android $code');
    }
  });

  test('MRZ capture uses bundled on-device OCR and a non-exported FileProvider', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(gradle, contains('com.google.mlkit:text-recognition:'));
    expect(manifest, contains('androidx.core.content.FileProvider'));
    expect(
      manifest,
      contains(r'android:authorities="${applicationId}.mrz_fileprovider"'),
    );
    expect(
      File('android/app/src/main/res/xml/mrz_file_paths.xml').existsSync(),
      isTrue,
    );
  });
}
