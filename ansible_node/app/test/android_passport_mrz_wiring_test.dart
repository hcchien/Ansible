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
    final android = File('$kotlinDir/AndroidPassportMrzScanner.kt')
        .readAsStringSync();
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

  test('MRZ capture stays in memory and uses bundled on-device OCR', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final scanner = File('$kotlinDir/AndroidPassportMrzScanner.kt')
        .readAsStringSync();
    expect(gradle, contains('com.google.mlkit:text-recognition:'));
    expect(manifest, contains('android.permission.CAMERA'));
    expect(manifest, isNot(contains('mrz_fileprovider')));
    expect(manifest, isNot(contains('IMAGE_CAPTURE')));
    expect(
      File('android/app/src/main/res/xml/mrz_file_paths.xml').existsSync(),
      isFalse,
    );
    expect(scanner, contains('view.bitmap'));
    expect(scanner, contains('InputImage.fromBitmap(frame, 0)'));
    expect(scanner, contains('FLAG_SECURE'));
    for (final api in [
      'java.io.',
      'java.nio.file',
      'FileProvider',
      'cacheDir',
      'MediaStore',
      'TakePicture',
      'ImageCapture',
      'fromFilePath',
      'OutputStream',
      'contentResolver',
      '.compress(',
      'Log.',
      'println(',
    ]) {
      expect(scanner, isNot(contains(api)), reason: api);
    }
  });

  test('MRZ releases the preview and frame and ignores stale callbacks', () {
    final scanner = File('$kotlinDir/AndroidPassportMrzScanner.kt')
        .readAsStringSync();
    expect(scanner, contains('override fun onPause'));
    expect(scanner, contains('provider.unbind(preview)'));
    expect(scanner, contains('frame.recycle()'));
    expect(scanner, contains('recognizer.close()'));
    expect(
      scanner,
      contains('if (active !== this) return@addOnCompleteListener'),
    );
    expect(scanner, contains('camera_permission_denied'));
  });
}
