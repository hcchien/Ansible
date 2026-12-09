import 'dart:async';

import 'package:ansible_store/ansible_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../config/app_environment.dart';
import '../l10n/app_l10n.dart';
import '../l10n/user_facing_error.dart';
import '../services/atproto_client.dart';
import '../services/recovery_approval_service.dart';
import '../services/relay_anchor_client.dart';
import '../theme/ansible_design.dart';
import '../widgets/ansible_screen_chrome.dart';

/// NEW-device half of approve-from-other-device recovery (design flow 3a):
/// the user has no backup but still holds an old, enrolled device. This
/// screen resolves their handle, generates a fresh identity + device key,
/// and shows the signed recovery request as a QR for the old device to
/// scan and approve. It then polls until the relay holds the re-anchor in
/// its grace window.
class RecoveryFromDeviceScreen extends StatefulWidget {
  const RecoveryFromDeviceScreen({
    super.key,
    required this.installRecoveredKey,
    this.service,
    this.handleResolver,
  });

  /// Persists the NEW identity private key (hex) into secure storage once
  /// the request is approved (pending) — the key becomes usable when the
  /// grace window promotes the anchor. Same seam the recovery wizard uses.
  final Future<void> Function(String privateKeyHex) installRecoveredKey;

  /// Injectable for tests; defaults to the relay from the build config.
  final RecoveryApprovalService? service;

  /// handle → DID. Defaults to the relay's resolveHandle XRPC.
  final Future<String> Function(String handle)? handleResolver;

  @override
  State<RecoveryFromDeviceScreen> createState() =>
      _RecoveryFromDeviceScreenState();
}

class _RecoveryFromDeviceScreenState extends State<RecoveryFromDeviceScreen> {
  final _handleController = TextEditingController();
  RecoveryApprovalRequest? _request;
  String? _did;
  bool _busy = false;
  bool _approved = false;
  DateTime? _graceUntil;
  String? _error;
  Timer? _poll;
  bool _polling = false;
  bool _checkingStaged = true;
  bool _stagedError = false;

  RecoveryApprovalService get _service =>
      widget.service ??
      RecoveryApprovalService(
        relayClient: RelayAnchorClient(
          baseUrl: AppEnvironment.defaultRelayBaseUrl,
        ),
      );

  @override
  void initState() {
    super.initState();
    unawaited(_restoreStagedRotation());
  }

  Future<void> _restoreStagedRotation() async {
    try {
      final request = await _service.loadStagedRotation();
      if (!mounted) return;
      setState(() {
        _checkingStaged = false;
        if (request != null) {
          _did = request.anchor.did;
          _request = request;
        }
      });
      if (request != null) _startPolling();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _checkingStaged = false;
        _stagedError = true;
        _error = context.uiCopy(
          zh: '無法讀取先前的輪替請求或裝置金鑰；請保留 App 資料並檢查身分狀態。',
          en: 'Could not read the previous rotation request or device key. Preserve the app data and check identity status.',
        );
      });
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _handleController.dispose();
    super.dispose();
  }

  Future<void> _build({bool immediate = false}) async {
    final handle = _handleController.text.trim();
    if (handle.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final resolve =
          widget.handleResolver ??
          (h) =>
              AtProtoClient(baseUrl: AppEnvironment.defaultRelayBaseUrl)
                  .resolveHandle(h);
      final did = await resolve(handle);
      final request = await _service.buildRequest(
        did: did,
        handle: handle,
        reason: immediate ? AnchorReason.rotation : AnchorReason.recovery,
      );
      if (!mounted) return;
      if (request == null) {
        // Handle resolved, but the relay has no active anchor for this DID —
        // typically a legacy (pre-did:elix) account that never joined the
        // anchor chain. There is nothing to chain a recovery onto, so this
        // flow can't help; say so instead of blaming the handle.
        setState(() {
          _busy = false;
          _error = _noAnchorMessage();
        });
        return;
      }
      if (immediate) await _service.stageRotation(request);
      if (!mounted) return;
      setState(() {
        _did = did;
        _request = request;
        _busy = false;
      });
      _startPolling();
    } on RecoveryApprovalException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.reason == 'relay_rotation_not_supported'
            ? context.uiCopy(
                zh: 'Relay 尚未支援安全的立即輪替，請等待伺服器更新。',
                en: 'Relay does not yet support safe immediate rotation. Wait for the server update.',
              )
            : context.uiCopy(
                zh: '無法準備身分輪替請求。',
                en: 'Could not prepare the identity rotation.',
              );
      });
    } on AtProtoException catch (error) {
      if (!mounted) return;
      // A 404 handle_not_found is a genuine "no such handle"; any other status
      // is the relay reachable but unhappy — surface that distinctly.
      final handleNotFound =
          error.statusCode == 404 && error.error == 'handle_not_found';
      setState(() {
        _busy = false;
        _error = handleNotFound
            ? _handleNotFoundMessage()
            : _relayErrorMessage();
      });
    } catch (_) {
      // SocketException / TimeoutException / http ClientException: the relay
      // could not be reached at all. This is the case that previously
      // masqueraded as "handle not found".
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _relayErrorMessage();
      });
    }
  }

  String _handleNotFoundMessage() => context.uiCopy(
    zh: '找不到這個 handle。請確認拼字，或這個帳號是否在這個 relay 上。',
    en:
        'No such handle. Check the spelling, or whether this account lives '
        'on this relay.',
  );

  String _relayErrorMessage() => context.uiCopy(
    zh: '連不到伺服器。請確認網路，以及 app 指向的 relay 設定是否正確。',
    en:
        'Could not reach the server. Check your connection and which relay '
        'this app is pointed at.',
  );

  String _noAnchorMessage() => context.uiCopy(
    zh:
        '這個帳號在此 relay 上還沒有身分 anchor（可能是舊版帳號），'
        '無法用「另一台裝置核可」的方式登入。',
    en:
        'This account has no identity anchor on this relay (it may be a '
        'legacy account), so it cannot be added via device approval.',
  );

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (_polling) return;
      final did = _did;
      final request = _request;
      if (did == null || request == null || _approved) return;
      _polling = true;
      try {
        if (request.anchor.reason == AnchorReason.rotation) {
          try {
            if (!await _service.isRotationActive(request) || !mounted) return;
            await _service.installApprovedRequest(request);
            if (!mounted) return;
            _poll?.cancel();
            setState(() => _approved = true);
          } catch (_) {
            // The active anchor or observer may not yet be available; retry.
          }
          return;
        }
        final pending = await _service.pendingFor(did);
        if (!mounted || pending == null) return;
        if (pending.anchorCid == request.anchor.computeCid()) {
          await _service.installApprovedRequest(request);
          if (!mounted) return;
          _poll?.cancel();
          setState(() {
            _approved = true;
            _graceUntil = pending.graceUntil;
          });
        }
      } finally {
        _polling = false;
      }
    });
  }

  Future<void> _useRecoveryCode() async {
    final request = _request;
    if (request == null) return;
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.uiCopy(zh: '使用一次性恢復碼', en: 'Use recovery code')),
        content: TextField(
          key: const Key('lost_device_recovery_code'),
          controller: controller,
          autocorrect: false,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(
            hintText: 'XXXXX-XXXXX-XXXXX-XXXXX',
            helperText: context.uiCopy(
              zh: '恢復仍會等待 72 小時，其他裝置可以否決。',
              en: 'Recovery still waits 72 hours and can be vetoed.',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(context.uiCopy(zh: '取消', en: 'Cancel')),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: Text(context.uiCopy(zh: '開始復原', en: 'Start recovery')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (code == null || code.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await _service.approveWithRecoveryCode(
        request: request,
        recoveryCode: code,
      );
      if (!result.isPending) throw StateError('Recovery was not held pending.');
      await _service.installApprovedRequest(request);
      if (!mounted) return;
      _poll?.cancel();
      setState(() {
        _busy = false;
        _approved = true;
        _graceUntil = result.graceUntil;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = userFacingError(context, error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnsibleScreenScaffold(
      title: context.uiCopy(zh: '用另一台裝置核可', en: 'APPROVE FROM DEVICE'),
      leadingLabel: context.uiCopy(zh: '← 返回', en: '← Back'),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 32),
        children: [
          if (_request == null) ..._buildInputStep() else ..._buildQrStep(),
        ],
      ),
    );
  }

  List<Widget> _buildInputStep() {
    return [
      Text(
        context.uiCopy(
          zh:
              '沒有備份也沒關係 — 只要你的舊裝置還在。輸入你的 handle，'
              '用舊裝置掃描下一步出現的 QR 即可核可這台新裝置。',
          en:
              'No backup needed — as long as your old device survives. Enter '
              'your handle, then scan the QR on the next step with the old '
              'device to approve this one.',
        ),
        style: const TextStyle(
          fontFamily: AnsibleDesign.serif,
          fontSize: 14.5,
          height: 1.7,
          color: AnsibleDesign.inkMuted,
        ),
      ),
      const SizedBox(height: 18),
      TextField(
        key: const Key('recovery_from_device_handle'),
        controller: _handleController,
        autofocus: true,
        decoration: InputDecoration(
          labelText: context.uiCopy(zh: '你的 handle', en: 'Your handle'),
          hintText: 'tris.elix.cool',
        ),
      ),
      const SizedBox(height: 16),
      FilledButton(
        key: const Key('recovery_from_device_build'),
        onPressed: _busy || _checkingStaged || _stagedError
            ? null
            : () => _build(),
        child: Text(
          _busy
              ? context.uiCopy(zh: '準備中…', en: 'Preparing…')
              : context.uiCopy(zh: '產生核可 QR', en: 'Generate approval QR'),
        ),
      ),
      const SizedBox(height: 8),
      OutlinedButton(
        key: const Key('rotation_from_device_build'),
        onPressed: _busy || _checkingStaged || _stagedError
            ? null
            : () => _build(immediate: true),
        child: Text(
          context.uiCopy(
            zh: '舊手機可用？產生立即輪替請求',
            en: 'Old phone available? Request immediate rotation',
          ),
        ),
      ),
      if (_error != null) ...[
        const SizedBox(height: 12),
        Text(
          _error!,
          key: const Key('recovery_from_device_error'),
          style: const TextStyle(fontSize: 13, color: AnsibleDesign.ember),
        ),
      ],
    ];
  }

  List<Widget> _buildQrStep() {
    final request = _request!;
    final immediate = request.anchor.reason == AnchorReason.rotation;
    if (_approved) {
      return [
        const Icon(
          Icons.verified_outlined,
          size: 44,
          color: AnsibleDesign.spore,
        ),
        const SizedBox(height: 14),
        Text(
          context.uiCopy(zh: '已核可', en: 'Approved'),
          key: const Key('recovery_from_device_approved'),
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontFamily: AnsibleDesign.serif,
            fontSize: 21,
            fontWeight: FontWeight.w700,
            color: AnsibleDesign.ink,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          context.uiCopy(
            zh: immediate
                ? '新身分金鑰已獲核准。這台裝置現在可以使用新金鑰。'
                : '為了防止劫持，復原會有 72 小時的寬限期 — 期間你其他的裝置都'
                      '可以否決。寬限期過後，這台裝置就能用你的身分發文。',
            en: immediate
                ? 'The new identity key is active on this device.'
                : 'To resist hijacking, recovery waits out a 72-hour grace '
                      'window during which your other devices can veto. After '
                      'that, this device posts as you.',
          ),
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontFamily: AnsibleDesign.serif,
            fontSize: 14,
            height: 1.7,
            color: AnsibleDesign.inkMuted,
          ),
        ),
        if (_graceUntil != null) ...[
          const SizedBox(height: 10),
          Text(
            context.uiCopy(
              zh: '預計生效：${_graceUntil!.toLocal()}',
              en: 'Expected activation: ${_graceUntil!.toLocal()}',
            ),
            key: const Key('recovery_grace_deadline'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: AnsibleDesign.mono,
              fontSize: 12,
              color: AnsibleDesign.inkMuted,
            ),
          ),
        ],
      ];
    }
    return [
      Center(
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AnsibleDesign.rule, width: 0.5),
          ),
          child: QrImageView(
            data: request.toQrPayload(),
            version: QrVersions.auto,
            size: 260,
          ),
        ),
      ),
      const SizedBox(height: 16),
      Text(
        context.uiCopy(
          zh: '用舊裝置開啟 設定 → 核可另一台裝置的復原，掃描這個 QR。',
          en:
              'On the old device open Settings → Approve a device recovery '
              'and scan this QR.',
        ),
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontFamily: AnsibleDesign.serif,
          fontSize: 14,
          height: 1.65,
          color: AnsibleDesign.inkMuted,
        ),
      ),
      const SizedBox(height: 8),
      // No-camera fallback: the approving device can paste this instead of
      // scanning (its scanner screen has a matching "paste" entry).
      Center(
        child: TextButton.icon(
          key: const Key('recovery_from_device_copy_button'),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: request.toQrPayload()));
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(
                content: Text(
                  context.uiCopy(
                    zh: '已複製，把內容傳到舊裝置後貼上核可',
                    en: 'Copied — transfer it to the old device and paste to approve',
                  ),
                ),
              ),
            );
          },
          icon: const Icon(Icons.copy, size: 15),
          label: Text(
            context.uiCopy(
              zh: '舊裝置沒有相機？複製請求內容',
              en: 'No camera on the old device? Copy request',
            ),
            style: const TextStyle(fontSize: 13),
          ),
        ),
      ),
      const SizedBox(height: 4),
      if (!immediate)
        Center(
          child: TextButton.icon(
            key: const Key('use_recovery_code_button'),
            onPressed: _busy ? null : _useRecoveryCode,
            icon: const Icon(Icons.password_outlined, size: 16),
            label: Text(
              context.uiCopy(
                zh: '舊裝置遺失？使用一次性恢復碼',
                en: 'Old device lost? Use a recovery code',
              ),
            ),
          ),
        ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            _error!,
            style: const TextStyle(color: AnsibleDesign.ember),
          ),
        ),
      const SizedBox(height: 8),
      Text(
        context.uiCopy(
          zh: '金鑰指紋（兩台裝置應一致）\n${request.newKeyFingerprint}',
          en:
              'Key fingerprint (must match on both devices)\n'
              '${request.newKeyFingerprint}',
        ),
        key: const Key('recovery_from_device_fingerprint'),
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontFamily: AnsibleDesign.mono,
          fontSize: 11,
          height: 1.8,
          color: AnsibleDesign.inkFaint,
        ),
      ),
      const SizedBox(height: 12),
      const Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
    ];
  }
}
