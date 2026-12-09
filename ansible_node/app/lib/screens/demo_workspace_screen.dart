import 'dart:convert';

import 'package:ansible_store/ansible_store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/demo_issuer_client.dart';
import '../services/demo_relay_session.dart';
import '../services/atproto_client.dart';
import 'credential_detail_screen.dart';
import 'thread_composer_screen.dart';

/// Constitution Review: the workspace lives only in this route. Sample claims
/// carry no user assurance. The online sample has its own development issuer. The real composer and credential detail UI
/// receive only fixtures. The optional network action uses a separate sample
/// key and a fixed staging Relay. It has no access to the user's account.
class DemoWorkspaceScreen extends StatefulWidget {
  const DemoWorkspaceScreen({super.key});

  @override
  State<DemoWorkspaceScreen> createState() => _DemoWorkspaceScreenState();
}

class _DemoWorkspaceScreenState extends State<DemoWorkspaceScreen> {
  final _now = DateTime.now().toUtc();
  final _wallet = InMemoryWalletRepository();
  final _discussions = <({String title, String body, bool signed})>[];
  bool _following = false;
  DemoRelaySession? _session;
  AnchoredDid? _identity;
  bool _connecting = false;
  bool _connectionFailed = false;
  DemoIssuerClient? _issuerClient;
  bool _fetchingCard = false;

  Future<void> _fetchSignedCard() async {
    if (_fetchingCard) return;
    setState(() => _fetchingCard = true);
    try {
      final credential = await (_issuerClient ??= DemoIssuerClient())
          .fetchMembership();
      if (!mounted) return;
      final card = WalletCredential(
        credentialId: credential.id,
        holderDid: credential.holderDid,
        issuerDid: credential.issuerDid,
        credentialType: 'DemoMembership',
        displayName: 'Community garden · signed sample',
        status: WalletCredentialStatus.active,
        validFrom: credential.validFrom,
        validUntil: credential.validUntil,
        createdAt: _now,
        updatedAt: DateTime.now().toUtc(),
      );
      await _wallet.saveCredential(
        metadata: card,
        encryptionVersion: 'demo-memory',
        encryptedPayload: jsonEncode(credential.json),
      );
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              CredentialDetailScreen(credential: card, repository: _wallet),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.uiCopy(
                zh: '目前無法從測試 Issuer 取得有效的示範憑證。',
                en: 'A valid sample credential could not be retrieved from the test issuer.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _fetchingCard = false);
    }
  }

  Future<void> _connect() async {
    if (_connecting) return;
    setState(() {
      _connecting = true;
      _connectionFailed = false;
    });
    try {
      final account = await (_session ??= DemoRelaySession()).connect();
      if (mounted) setState(() => _identity = account);
    } catch (_) {
      if (mounted) setState(() => _connectionFailed = true);
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  @override
  void dispose() {
    _issuerClient?.close();
    _session?.dispose();
    super.dispose();
  }

  late final _board = Board(
    id: 'demo-forum',
    slug: 'community-garden',
    title: 'Community garden',
    createdAt: _now,
    updatedAt: _now,
  );

  late final _membership = WalletCredential(
    credentialId: 'urn:example:garden-membership',
    holderDid: 'did:example:demo-reader',
    issuerDid: 'did:example:demo-garden',
    credentialType: 'DemoMembership',
    displayName: 'Sample garden membership',
    status: WalletCredentialStatus.unchecked,
    validFrom: _now,
    validUntil: _now.add(const Duration(days: 365)),
    createdAt: _now,
    updatedAt: _now,
  );

  Future<void> _openWallet() async {
    final card = _membership;
    await _wallet.saveCredential(
      metadata: card,
      encryptionVersion: 'demo-memory',
      encryptedPayload: jsonEncode({
        'type': ['VerifiableCredential', card.credentialType],
        'id': card.credentialId,
        'issuer': card.issuerDid,
        'credentialSubject': {
          'id': card.holderDid,
          'membership': 'Sample member',
        },
        'validFrom': card.validFrom.toIso8601String(),
        'validUntil': card.validUntil.toIso8601String(),
      }),
    );
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            CredentialDetailScreen(credential: card, repository: _wallet),
      ),
    );
  }

  Future<void> _compose() async {
    final result = await Navigator.of(context).push<Map<String, Object?>>(
      MaterialPageRoute(builder: (_) => ThreadComposerScreen(boards: [_board])),
    );
    if (!mounted || result == null) return;
    final title = result['title'] as String;
    final body = result['content'] as String;
    final signed = _identity != null;
    if (signed) {
      try {
        await _session!.verifyPost(title, body);
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                context.uiCopy(
                  zh: '貼文簽章驗證失敗。',
                  en: 'The post signature could not be verified.',
                ),
              ),
            ),
          );
        }
        return;
      }
      if (!mounted) return;
    }
    setState(
      () => _discussions.insert(0, (title: title, body: body, signed: signed)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.uiCopy(zh: '示範空間', en: 'Demo workspace')),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            context.uiCopy(
              zh: '這是測試用的社群。這裡的貼文、追蹤與錢包操作會在離開後重設。',
              en: 'This is a sample community. Posts, follows and wallet changes here reset when you leave.',
            ),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.account_balance_wallet_outlined),
            title: Text(context.uiCopy(zh: '示範錢包', en: 'Sample wallet')),
            subtitle: Text(_membership.displayName),
            trailing: const Icon(Icons.chevron_right),
            onTap: _openWallet,
          ),
          const Divider(),
          ListTile(
            title: Text(_board.title),
            subtitle: Text(
              context.uiCopy(zh: '示範作者 Robin', en: 'Robin · sample author'),
            ),
            trailing: OutlinedButton(
              onPressed: () => setState(() => _following = !_following),
              child: Text(
                _following
                    ? context.uiCopy(zh: '取消追蹤', en: 'Unfollow')
                    : context.uiCopy(zh: '追蹤', en: 'Follow'),
              ),
            ),
          ),
          FilledButton.icon(
            onPressed: _compose,
            icon: const Icon(Icons.edit_outlined),
            label: Text(context.uiCopy(zh: '新增貼文', en: 'New post')),
          ),
          for (final discussion in _discussions)
            ListTile(
              title: Text(discussion.title),
              subtitle: Text(discussion.body),
              trailing: discussion.signed
                  ? Tooltip(
                      message: context.uiCopy(
                        zh: '已用測試身分驗證簽章',
                        en: 'Verified sample signature',
                      ),
                      child: const Icon(Icons.verified_outlined),
                    )
                  : null,
            ),
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ...[
            const Divider(),
            ListTile(
              title: Text(
                context.uiCopy(
                  zh: '驗證測試 Issuer 的範例憑證',
                  en: 'Verify a test issuer credential',
                ),
              ),
              subtitle: Text(
                context.uiCopy(
                  zh: '從 issuer-dev.elix.cool 取得虛構成員的憑證，檢查簽章、效期及撤銷狀態。',
                  en: 'Fetch a fictional member’s credential from issuer-dev.elix.cool and check its proof, expiry and revocation status.',
                ),
              ),
              onTap: _fetchingCard ? null : _fetchSignedCard,
            ),
            const Divider(),
            Text(
              context.uiCopy(zh: '用測試身分簽章', en: 'Sign with a sample identity'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              context.uiCopy(
                zh: '將隨機產生的示範身分、公鑰和簽章送到 relay-dev.elix.cool。示範金鑰使用軟體產生，離開即清除。公開的測試登錄會留在測試 Relay。',
                en: 'Send a random sample identity, public key and signature to relay-dev.elix.cool. The software key is discarded when you leave. The public test registration stays on the test Relay.',
              ),
            ),
            if (_identity case final identity?) ...[
              SelectableText('${identity.handle}\n${identity.did}'),
              Text(
                context.uiCopy(
                  zh: '點「新增貼文」即可在本機簽署測試貼文並驗證簽章。貼文內容留在這部裝置。',
                  en: 'Tap New post to sign a sample post and verify its signature. The post stays on this device.',
                ),
              ),
            ] else
              OutlinedButton(
                onPressed: _connecting ? null : _connect,
                child: Text(
                  _connecting
                      ? context.uiCopy(zh: '正在驗證…', en: 'Verifying…')
                      : context.uiCopy(
                          zh: '簽署並向測試 Relay 驗證',
                          en: 'Sign and verify with the test Relay',
                        ),
                ),
              ),
            if (_connectionFailed)
              Text(
                context.uiCopy(
                  zh: '尚未確認測試身分。請確認連線後再試一次。',
                  en: 'The sample identity could not be verified. Check your connection and try again.',
                ),
              ),
          ],
          ListTile(
            title: Text(
              context.uiCopy(zh: '週六的種植活動', en: 'Saturday planting session'),
            ),
            subtitle: Text(
              context.uiCopy(
                zh: 'Robin：這週末你想種什麼？歡迎發一篇貼文分享。',
                en: 'Robin: What would you like to plant this weekend? Start a post to share your ideas.',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
