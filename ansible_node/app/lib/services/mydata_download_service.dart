import 'dart:io';

import 'package:flutter/services.dart';

import 'mydata_vault.dart';

class MyDataDownloadException implements Exception {
  const MyDataDownloadException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => 'MyDataDownloadException($code): $message';
}

class MyDataDownloadedFile {
  const MyDataDownloadedFile({
    required this.sessionId,
    required this.documentId,
    required this.filePath,
    required this.sourceOrigin,
  });

  final String sessionId;
  final String documentId;
  final String filePath;
  final String sourceOrigin;
}

abstract interface class MyDataDownloadGateway {
  Future<bool> isAvailable();
  Future<MyDataDownloadedFile?> start(MyDataDocumentType document);
  Future<void> cleanup(String sessionId);
}

class PlatformMyDataDownloadGateway implements MyDataDownloadGateway {
  const PlatformMyDataDownloadGateway({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('elix/mydata_download');

  final MethodChannel _channel;

  @override
  Future<bool> isAvailable() async {
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<MyDataDownloadedFile?> start(MyDataDocumentType document) async {
    final value = await _channel.invokeMapMethod<String, Object?>(
      'startDownload',
      {'document_id': document.id, 'item_path': document.myDataItemPath},
    );
    if (value == null) return null;
    final sessionId = value['session_id'];
    final documentId = value['document_id'];
    final filePath = value['file_path'];
    final sourceOrigin = value['source_origin'];
    if (sessionId is! String ||
        documentId is! String ||
        filePath is! String ||
        sourceOrigin is! String) {
      throw const MyDataDownloadException(
        'malformed_native_result',
        'The MyData download result was malformed.',
      );
    }
    return MyDataDownloadedFile(
      sessionId: sessionId,
      documentId: documentId,
      filePath: filePath,
      sourceOrigin: sourceOrigin,
    );
  }

  @override
  Future<void> cleanup(String sessionId) =>
      _channel.invokeMethod<void>('cleanup', {'session_id': sessionId});
}

class MyDataDownloadService {
  const MyDataDownloadService({
    required MyDataVault vault,
    required MyDataDownloadGateway gateway,
  }) : _vault = vault,
       _gateway = gateway;

  static const trustedOrigin = 'https://mydata.nat.gov.tw';
  final MyDataVault _vault;
  final MyDataDownloadGateway _gateway;

  Future<MyDataVaultEntry?> downloadAndImport(String documentId) async {
    final document = MyDataDocumentRegistry.require(documentId);
    final downloaded = await _gateway.start(document);
    if (downloaded == null) return null;
    try {
      if (downloaded.documentId != document.id ||
          downloaded.sourceOrigin != trustedOrigin ||
          downloaded.sessionId.isEmpty ||
          downloaded.filePath.isEmpty) {
        throw const MyDataDownloadException(
          'untrusted_download',
          'The downloaded file did not come from the authorized MyData origin.',
        );
      }
      final file = File(downloaded.filePath);
      if (!await file.exists()) {
        throw const MyDataDownloadException(
          'download_missing',
          'The completed MyData download is unavailable.',
        );
      }
      return await _vault.importOriginal(documentId: document.id, source: file);
    } finally {
      try {
        await _gateway.cleanup(downloaded.sessionId);
      } on Object {
        // Native scratch cleanup is also performed on controller teardown and
        // at the beginning of the next session. Never replace a successful
        // vault import with a cleanup-channel error.
      }
    }
  }
}
