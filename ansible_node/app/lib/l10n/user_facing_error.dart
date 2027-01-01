import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../config/protocol.dart';
import '../services/atproto_client.dart';
import '../services/forum_host_client.dart';
import '../services/messenger_relay_client.dart';
import '../services/posting_gate.dart';
import '../services/relay_anchor_client.dart';
import '../services/relay_identity_client.dart';
import '../services/relay_ops_client.dart';
import 'app_l10n.dart';

import 'trust_copy.dart';

/// Maps low-level exceptions to short, localized copy that is safe to show
/// directly in UI surfaces (snackbars, error panes).
///
/// Falls back to a generic message with a trimmed one-line detail so the user
/// never sees a bare `Exception: ...` stack string.
String userFacingError(BuildContext context, Object error) {
  if (error is StateError && error.message == 'missing_identity_handle') {
    return context.uiCopy(
      zh: '找不到此身分保存的 alias。請先用既有裝置或備份恢復身分，再連線到新的 Relay。',
      en:
          'The saved alias for this identity is unavailable. Restore the '
          'identity from an existing device or backup before connecting to a '
          'new Relay.',
    );
  }
  if (error is StateError && error.message == 'relay_handle_mismatch') {
    return context.uiCopy(
      zh: 'Relay 回傳的 alias 與此裝置保存的身分不一致；已取消同步以保護身分。',
      en:
          'The Relay returned an alias different from this device identity. '
          'Sync was cancelled to protect the identity.',
    );
  }
  if (error is StateError &&
      error.message == 'relay_handle_selection_cancelled') {
    return context.uiCopy(
      zh: '尚未設定此 Relay space 的名稱，同步已取消。',
      en: 'A handle has not been chosen for this Relay space. Sync was cancelled.',
    );
  }
  if (_isUpgradeRequired(error)) {
    return context.uiCopy(
      zh: '請更新 App 以繼續同步。',
      en: 'Update the app to keep syncing.',
    );
  }
  if (_isIdentityKeyUpgradeRequired(error)) {
    return context.uiCopy(
      zh: '這個身分仍使用舊式軟體金鑰。請到「設定 → 身分金鑰保管」升級為裝置硬體金鑰後再同步。',
      en:
          'This identity still uses a legacy software key. Open '
          'Settings → Identity key custody and upgrade to a device hardware '
          'key before syncing.',
    );
  }
  if (error is ForumHostException && error.error == 'rate_limited') {
    return context.uiCopy(
      zh: '操作太頻繁，請稍後再試。',
      en: 'Too many requests; please try again later.',
    );
  }
  if (error is ForumHostException && error.error == 'not_board_creator') {
    return context.uiCopy(
      zh: '只有看板建立者可以編輯這個看板。',
      en: 'Only the board creator can edit this board.',
    );
  }
  if (error is ForumHostException && error.error == 'thread_locked') {
    return context.uiCopy(
      zh: '這個討論串已被板務鎖定，無法新增回覆。',
      en: 'This thread has been locked by the moderators.',
    );
  }
  if (error is RelayAnchorException) {
    final mapped = _anchorErrorCopy(context, error);
    if (mapped != null) return mapped;
  }
  if (error is RelayIdentityException) {
    if (error.statusCode == 503 || error.error == 'verification_unavailable') {
      return context.uiCopy(
        zh: '身分服務暫時無法使用；金鑰尚未變更，請稍後再試。',
        en: 'Identity service is temporarily unavailable. Your key was not changed; try again later.',
      );
    }
    if (error.statusCode == 0 || error.error == 'network_error') {
      return context.uiCopy(
        zh: '無法連線到身分服務；金鑰尚未變更。請檢查網路後再試。',
        en: 'Could not reach the identity service. Your key was not changed; check your connection and try again.',
      );
    }
  }
  if (_isPostingRequiresTier(error)) {
    if (error is ForumHostException) {
      final current = knownTrustTier(
        error.body['current_tier'] ?? error.body['current_trust_tier'],
      );
      final required = knownTrustTier(
        error.body['required_tier'] ?? error.body['required_trust_tier'],
      );
      if (current != null && required != null) {
        final currentLabel = trustCopy(
          context,
          'trust.badge.lv' + current.level.toString(),
        );
        final requiredLabel = trustCopy(
          context,
          'trust.badge.lv' + required.level.toString(),
        );
        return context.uiCopy(
          zh: '你目前是 $currentLabel。這裡需要：$requiredLabel。',
          en: 'You currently have $currentLabel. This board requires: $requiredLabel.',
        );
      }
      if (required != null && required.level > 0) {
        final requiredLabel = trustCopy(
          context,
          'trust.board.lv' + required.level.toString() + '.summary',
        );
        return requiredLabel;
      }
    }
    return context.uiCopy(
      zh: '此看板需要較高的驗證等級才能發文。請到「驗證等級」完成驗證後再試一次。',
      en:
          'This board requires a higher verification level to post. Complete '
          'verification in Verification level, then try again.',
    );
  }
  if (error is SocketException || error is HttpException) {
    return context.uiCopy(
      zh: '無法連線到伺服器，請檢查網路或同步設定後再試一次。',
      en:
          'Could not reach the server. Check your network or sync settings '
          'and try again.',
    );
  }
  if (error is TimeoutException) {
    return context.uiCopy(
      zh: '連線逾時，請稍後再試。',
      en: 'The connection timed out. Please try again later.',
    );
  }
  if (error is FormatException) {
    return context.uiCopy(
      zh: '伺服器回應格式不正確，請稍後再試。',
      en:
          'The server returned an unexpected response. Please try again '
          'later.',
    );
  }
  final detail = _shortDetail(error);
  final generic = context.uiCopy(
    zh: '發生未預期的錯誤，請再試一次。',
    en: 'Something went wrong. Please try again.',
  );
  return detail.isEmpty ? generic : '$generic\n($detail)';
}

/// Whether [error] is a relay/appview protocol-version rejection (HTTP 426
/// `{"error": "upgrade_required"}`): this build is older than the server's
/// minimum supported protocol version and must be updated (Phase 0 — API
/// versioning).
bool _isUpgradeRequired(Object error) {
  const code = AnsibleProtocol.upgradeRequiredCode;
  return switch (error) {
    ForumHostException(:final statusCode, :final error) =>
      statusCode == 426 || error == code,
    AtProtoException(:final statusCode, :final error) =>
      statusCode == 426 || error == code,
    RelayOpsException(:final statusCode, :final error) =>
      statusCode == 426 || error == code,
    MessengerRelayException(:final statusCode, :final error) =>
      statusCode == 426 || error == code,
    RelayIdentityException(:final statusCode, :final error) =>
      statusCode == 426 || error == code,
    RelayAnchorException(:final statusCode, :final error) =>
      statusCode == 426 || error == code,
    _ => false,
  };
}

bool _isIdentityKeyUpgradeRequired(Object error) {
  const codes = {
    'identity_key_upgrade_required',
    'unsupported_signing_algorithm',
  };
  return switch (error) {
    ForumHostException(:final error) => codes.contains(error),
    AtProtoException(:final error) => codes.contains(error),
    RelayOpsException(:final error) => codes.contains(error),
    RelayIdentityException(:final error) => codes.contains(error),
    RelayAnchorException(:final error) => codes.contains(error),
    _ => false,
  };
}

/// Friendly bilingual copy for relay identity-anchor failures (recovery design
/// Task 4 endpoints). Returns null for codes that should fall through to the
/// generic mapping. 426 upgrade-required is handled earlier.
String? _anchorErrorCopy(BuildContext context, RelayAnchorException error) {
  if (error.statusCode == 426 ||
      error.error == AnsibleProtocol.upgradeRequiredCode) {
    return null; // handled by _isUpgradeRequired
  }
  // 423 account_frozen — a veto froze the account; manual resolution needed.
  if (error.statusCode == 423 || error.error == 'account_frozen') {
    return context.uiCopy(
      zh: '帳號已凍結，需人工協助才能繼續復原。',
      en: 'This account is frozen and needs manual help to recover.',
    );
  }
  switch (error.error) {
    case 'invalid_signature':
    case 'invalid_attestation':
    case 'invalid_recovery_proof':
      return context.uiCopy(
        zh: '簽章驗證失敗，無法完成這次身分重新錨定。',
        en:
            'Signature verification failed; the re-anchor could not be '
            'completed.',
      );
    case 'conflict':
      return context.uiCopy(
        zh: '與目前的身分錨定狀態衝突，請重新整理後再試一次。',
        en:
            'This conflicts with the current anchor state. Refresh and try '
            'again.',
      );
    case 'chain_mismatch':
      return context.uiCopy(
        zh: '身分錨定鏈對不上，請重新整理後再試一次。',
        en: 'The anchor chain does not line up. Refresh and try again.',
      );
    case 'malformed_anchor':
    case 'malformed_veto':
    case 'unknown_reason':
      return context.uiCopy(
        zh: '送出的身分錨定資料格式不正確。',
        en: 'The submitted anchor data was not valid.',
      );
  }
  // 409 without a recognised code still reads as a conflict.
  if (error.statusCode == 409) {
    return context.uiCopy(
      zh: '與目前的身分錨定狀態衝突，請重新整理後再試一次。',
      en:
          'This conflicts with the current anchor state. Refresh and try '
          'again.',
    );
  }
  return null;
}

/// Whether [error] is the relay's reason-coded posting-gate rejection
/// (HTTP 403 with `{"error": "posting_requires_tier", ...}`), regardless of
/// which client surfaced it.
bool _isPostingRequiresTier(Object error) {
  if (error is ForumHostException) {
    return error.error == PostingGate.requiresTierErrorCode ||
        error.body['error'] == PostingGate.requiresTierErrorCode;
  }
  if (error is AtProtoException) {
    return error.error == PostingGate.requiresTierErrorCode;
  }
  return false;
}

String _shortDetail(Object error) {
  var text = error.toString().trim();
  const prefixes = ['Exception: ', 'Bad state: ', 'Invalid argument(s): '];
  for (final prefix in prefixes) {
    if (text.startsWith(prefix)) {
      text = text.substring(prefix.length).trim();
      break;
    }
  }
  final newline = text.indexOf('\n');
  if (newline != -1) text = text.substring(0, newline).trim();
  if (text.length > 120) text = '${text.substring(0, 117)}...';
  return text;
}
