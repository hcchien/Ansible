import 'package:ansible_store/ansible_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/subpage_l10n.dart';
import '../l10n/app_l10n.dart';
import '../l10n/trust_copy.dart';
import '../services/external_url_launcher.dart';
import '../services/mydata_vault.dart';
import '../services/credential_payload_codec.dart';
import '../services/oid4vp_presentation_service.dart';
import '../services/oid4vci_wallet_client.dart';
import '../services/twdiw_oid4vci_client.dart';
import '../services/twdiw_wallet_client_factory.dart';
import '../services/vc_issuer_client.dart';
import '../services/platform_capabilities.dart';
import '../services/public_profile_credential_preferences.dart';
import '../services/wallet_holder_key_service.dart';
import '../theme/ansible_design.dart';
import '../widgets/ansible_screen_chrome.dart';
import '../widgets/elix_focus_route.dart';
import 'credential_issuance_wizard.dart';
import 'credential_detail_screen.dart';
import 'membership_credential_screen.dart';
import 'mydata_vault_screen.dart';
import 'sync_settings_screen.dart';
import 'twdiw_credential_detail_screen.dart';
import 'twdiw_credential_scanner_screen.dart';
import 'wallet_verifier_scanner_screen.dart';

class WalletScreen extends StatefulWidget {
  const WalletScreen({
    super.key,
    required this.holderDid,
    required this.repository,
    this.vcIssuerClient,
    this.urlLauncher,
    this.oid4vpPresentationService,
    this.oid4vciWalletClient,
    this.twdiwOid4vciClient,
    this.twdiwScannerBuilder,
    this.payloadCodec = const SecureCredentialPayloadCodec(),
    this.twdiwHolderKeyFactory,
    this.verifierScannerBuilder,
    this.pollInterval = const Duration(seconds: 2),
    this.pollTimeout = const Duration(minutes: 2),
    this.platformCapabilities,
    this.db,
    this.profileCredentialPreferences,
  });

  final String holderDid;
  final WalletRepository repository;
  final VcIssuerClient? vcIssuerClient;
  final ExternalUrlLauncher? urlLauncher;
  final Oid4vpPresentationApprover? oid4vpPresentationService;
  final Oid4vciWalletClient? oid4vciWalletClient;
  final TwdiwOid4vciClient? twdiwOid4vciClient;
  final WidgetBuilder? twdiwScannerBuilder;
  final SecureCredentialPayloadCodec payloadCodec;
  final TwdiwHolderKeyFactory? twdiwHolderKeyFactory;
  final WidgetBuilder? verifierScannerBuilder;
  final Duration pollInterval;
  final Duration pollTimeout;
  final PlatformCapabilities? platformCapabilities;
  final AppDatabase? db;
  final PublicProfileCredentialPreferenceStore? profileCredentialPreferences;

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  late Future<List<WalletCredential>> _credentials;
  late final PublicProfileCredentialPreferenceStore _profilePreferences;
  late final TwdiwOid4vciClient? _twdiwClient;
  Set<String> _selectedProfileCredentials = const <String>{};
  var _showWizard = false;

  PlatformCapabilities get _capabilities =>
      widget.platformCapabilities ?? PlatformCapabilities.current;

  @override
  void initState() {
    super.initState();
    _twdiwClient =
        widget.twdiwOid4vciClient ??
        (_capabilities.cameraScanner && _capabilities.hardwareIdentityKey
            ? createProductionTwdiwWalletClient(widget.repository)
            : null);
    _profilePreferences =
        widget.profileCredentialPreferences ??
        const SecurePublicProfileCredentialPreferenceStore();
    _credentials = widget.repository.listCredentials();
    _loadProfilePreferences();
  }

  Future<void> _loadProfilePreferences() async {
    final selected = await _profilePreferences.selectedCredentialIds(
      widget.holderDid,
    );
    if (!mounted) return;
    setState(() => _selectedProfileCredentials = selected);
  }

  Future<void> _reload() async {
    setState(() {
      _credentials = widget.repository.listCredentials();
    });
    await _credentials;
  }

  Future<void> _deleteCredential(WalletCredential credential) async {
    final text = SubpageL10n.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(text.t('deleteLocalCredentialConfirmTitle')),
        content: Text(
          text.f('deleteLocalCredentialConfirmMessage', {
            'name': _credentialDisplayName(context, credential),
          }),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(text.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: AnsibleDesign.danger,
            ),
            child: Text(text.t('deleteLocalCredentialConfirmAction')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    await _profilePreferences.setSelected(
      holderDid: widget.holderDid,
      credentialId: credential.credentialId,
      selected: false,
    );
    if (_isTwdiwCredential(credential)) {
      try {
        final encoded = await widget.repository.getEncryptedPayload(
          credential.credentialId,
        );
        if (encoded != null) {
          final payload = await widget.payloadCodec.decode(encoded);
          final collectionId = payload['holder_key_collection_id'];
          if (collectionId is String && collectionId.isNotEmpty) {
            final key =
                widget.twdiwHolderKeyFactory?.call(collectionId) ??
                GovernmentCredentialHolderKeyService(
                  collectionId: collectionId,
                );
            await key.delete();
          }
        }
      } on Object {
        // A missing protected payload must not prevent the user from deleting
        // the remaining local Wallet row. A later key-residue sweep can remove
        // an orphan whose random collection id is no longer recoverable.
      }
    }
    await widget.payloadCodec.delete(credentialId: credential.credentialId);
    await widget.repository.deleteCredential(credential.credentialId);
    _selectedProfileCredentials = {..._selectedProfileCredentials}
      ..remove(credential.credentialId);
    await _reload();
  }

  Future<void> _setProfileDisclosure(
    WalletCredential credential,
    bool selected,
  ) async {
    final badge = publicProfileCredentialLabel(
      credential.credentialType,
      zh: context.usesChineseUi,
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          selected
              ? context.uiCopy(zh: '放到個人檔案？', en: 'Show on your profile?')
              : context.uiCopy(zh: '從個人檔案撤下？', en: 'Remove from your profile?'),
        ),
        content: Text(
          selected
              ? context.uiCopy(
                  zh: '公開後會顯示「$badge」。Relay 會驗證這張 VC，但完整憑證、憑證 ID、生日與證件資料不會發布。',
                  en: 'Your profile will show “$badge”. The Relay verifies this VC, but the complete credential, credential ID, birth date, and document data are not published.',
                )
              : context.uiCopy(
                  zh: '「$badge」會在下次簽署同步後從公開個人檔案撤下；這張 VC 仍會保留在本機皮夾。',
                  en: '“$badge” will be removed from your public profile after the next signed sync. The VC remains in your local Wallet.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.uiCopy(zh: '取消', en: 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              selected
                  ? context.uiCopy(zh: '繼續發布', en: 'Continue')
                  : context.uiCopy(zh: '繼續撤下', en: 'Continue'),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    await _profilePreferences.setSelected(
      holderDid: widget.holderDid,
      credentialId: credential.credentialId,
      selected: selected,
    );
    if (!mounted) return;
    setState(() {
      final next = {..._selectedProfileCredentials};
      if (selected) {
        next.add(credential.credentialId);
      } else {
        next.remove(credential.credentialId);
      }
      _selectedProfileCredentials = next;
    });

    final db = widget.db;
    if (db != null) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              SyncSettingsScreen(db: db, localDid: widget.holderDid),
        ),
      );
    }
  }

  Future<void> _copyHolderDid() async {
    await Clipboard.setData(ClipboardData(text: widget.holderDid));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(SubpageL10n.of(context).t('holderDidCopied'))),
    );
  }

  void _openAddCredential() {
    setState(() => _showWizard = true);
  }

  void _openVerifierScanner() {
    Navigator.of(context).push(
      elixFocusPageRoute<void>(
        settings: const RouteSettings(name: '/wallet/verifier-scan'),
        builder:
            widget.verifierScannerBuilder ??
            (_) => WalletVerifierScannerScreen(
              holderDid: widget.holderDid,
              walletRepository: widget.repository,
              presentationService: widget.oid4vpPresentationService,
            ),
      ),
    );
  }

  void _openTwdiwScanner() {
    final client = _twdiwClient;
    if (client == null) return;
    Navigator.of(context).push(
      elixFocusPageRoute<void>(
        settings: const RouteSettings(
          name: '/wallet/government-credential-scan',
        ),
        builder:
            widget.twdiwScannerBuilder ??
            (_) => TwdiwCredentialScannerScreen(
              client: client,
              onCredentialStored: _reload,
            ),
      ),
    );
  }

  Future<void> _openMyDataVault() async {
    try {
      final vault = await MyDataVault.open();
      if (!mounted) return;
      await Navigator.of(context).push(
        elixFocusPageRoute<void>(
          settings: const RouteSettings(name: '/wallet/mydata-vault'),
          builder: (_) => MyDataVaultScreen(
            vault: vault,
            holderDid: widget.holderDid,
            vcIssuerClient: widget.vcIssuerClient,
          ),
        ),
      );
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.uiCopy(
              zh: '無法開啟本機 MyData 資料保險箱。',
              en: 'Could not open the local MyData vault.',
            ),
          ),
        ),
      );
    }
  }

  void _openCredential(WalletCredential credential) {
    Navigator.of(context).push(
      elixFocusPageRoute<void>(
        settings: RouteSettings(
          name: '/wallet/credentials/${credential.credentialId}',
        ),
        builder: (_) => _isTwdiwCredential(credential)
            ? TwdiwCredentialDetailScreen(
                credential: credential,
                repository: widget.repository,
                payloadCodec: widget.payloadCodec,
              )
            : CredentialDetailScreen(
                credential: credential,
                repository: widget.repository,
                payloadCodec: widget.payloadCodec,
              ),
      ),
    );
  }

  Future<void> _handleCredentialStored() async {
    if (!mounted) return;
    setState(() => _showWizard = false);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final text = SubpageL10n.of(context);
    return AnsibleScreenScaffold(
      title: context.uiCopy(zh: '皮夾', en: 'Wallet'),
      eyebrow: 'LOCAL WALLET · SELECTIVE DISCLOSURE',
      leadingLabel: text.t('backSettings'),
      trailing: IconButton(
        onPressed: _reload,
        icon: const Icon(Icons.refresh),
        tooltip: text.t('refresh'),
      ),
      child: FutureBuilder<List<WalletCredential>>(
        future: _credentials,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }

          final credentials = snapshot.data ?? const <WalletCredential>[];
          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
            children: [
              AnsibleSourceLabel(
                text.t('walletLabel'),
                dotColor: AnsibleDesign.accent,
              ),
              const SizedBox(height: 10),
              const SizedBox(height: 18),
              if (_capabilities.cameraScanner) ...[
                _WalletVerifierRequestCard(onScan: _openVerifierScanner),
                const SizedBox(height: 14),
              ],
              _IdentityCard(
                primary: true,
                name: text.t('rootName'),
                en: text.t('rootMeta'),
                type: text.t('rootType'),
                sub: text.t('rootSub'),
                uses: text.t('rootUses'),
                age: text.t('local'),
                keyFragment: _fragment(widget.holderDid),
                onCopyDid: _copyHolderDid,
              ),
              const SizedBox(height: 18),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OutlinedButton.icon(
                    onPressed: _openAddCredential,
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(text.t('addCredential')),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(
                        color: AnsibleDesign.rule,
                        width: 0.5,
                        style: BorderStyle.solid,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                  if (_capabilities.cameraScanner && _twdiwClient != null) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const Key('wallet_twdiw_credential'),
                      onPressed: _openTwdiwScanner,
                      icon: const Icon(
                        Icons.account_balance_outlined,
                        size: 18,
                      ),
                      label: Text(
                        context.uiCopy(
                          zh: '掃描並接收政府數位憑證',
                          en: 'Scan a government credential',
                        ),
                      ),
                    ),
                  ],
                  if (_capabilities.platform == ElixPlatform.ios ||
                      _capabilities.platform == ElixPlatform.android) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const Key('wallet_mydata_vault'),
                      onPressed: _openMyDataVault,
                      icon: const Icon(Icons.inventory_2_outlined, size: 18),
                      label: Text(
                        context.uiCopy(zh: 'MyData 資料保險箱', en: 'MyData vault'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const Key('wallet_membership_credential'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => MembershipCredentialScreen(
                          client:
                              widget.oid4vciWalletClient ??
                              Oid4vciWalletClient(
                                walletRepository: widget.repository,
                              ),
                          onCredentialStored: _reload,
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.badge_outlined, size: 18),
                    label: Text(
                      context.uiCopy(
                        zh: '申請或接收會員憑證',
                        en: 'Apply for a membership credential',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_showWizard) ...[
                _buildCredentialWizard(),
                const SizedBox(height: 16),
              ],
              AnsibleMonoLabel(text.t('credentialsLabel')),
              const SizedBox(height: 8),
              if (credentials.isEmpty)
                _EmptyWalletState(onAddCredential: _openAddCredential)
              else
                for (final credential in credentials) ...[
                  _CredentialTile(
                    credential: credential,
                    selectedForProfile: _selectedProfileCredentials.contains(
                      credential.credentialId,
                    ),
                    onProfileSelectionChanged:
                        isPublicProfileCredentialType(
                              credential.credentialType,
                            ) &&
                            credential.status ==
                                WalletCredentialStatus.active &&
                            credential.validUntil.isAfter(DateTime.now())
                        ? (selected) =>
                              _setProfileDisclosure(credential, selected)
                        : null,
                    onOpen: () => _openCredential(credential),
                    onDelete: () => _deleteCredential(credential),
                  ),
                  const SizedBox(height: 12),
                ],
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AnsibleDesign.paperDeep.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  text.t('walletFooter'),
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.7,
                    color: AnsibleDesign.inkMuted,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCredentialWizard() {
    return CredentialIssuanceWizard(
      holderDid: widget.holderDid,
      vcIssuerClient: widget.vcIssuerClient,
      urlLauncher: widget.urlLauncher,
      walletRepository: widget.repository,
      pollInterval: widget.pollInterval,
      pollTimeout: widget.pollTimeout,
      platformCapabilities: widget.platformCapabilities,
      onCredentialStored: _handleCredentialStored,
    );
  }

  static String _fragment(String value) {
    if (value.length <= 16) return 'pk · $value';
    return 'pk · ${value.substring(0, 6)} ... ${value.substring(value.length - 4)}';
  }
}

class _WalletVerifierRequestCard extends StatelessWidget {
  const _WalletVerifierRequestCard({required this.onScan});

  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final text = SubpageL10n.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const Key('wallet_verifier_scan_entry'),
        onTap: onScan,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AnsibleDesign.paperElev,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AnsibleDesign.ochre, width: 0.5),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: AnsibleDesign.ochre.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AnsibleDesign.ochre.withValues(alpha: 0.36),
                    width: 0.5,
                  ),
                ),
                child: const Icon(
                  Icons.qr_code_scanner,
                  color: AnsibleDesign.ochre,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnsibleMonoLabel(text.t('scanVerifierRequestKicker')),
                    const SizedBox(height: 5),
                    Text(
                      text.t('scanVerifierRequest'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w500,
                        color: AnsibleDesign.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      text.t('scanVerifierRequestSub'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AnsibleDesign.mono,
                        fontSize: 10,
                        letterSpacing: 0.8,
                        color: AnsibleDesign.inkFaint,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              const Icon(
                Icons.chevron_right,
                color: AnsibleDesign.inkFaint,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyWalletState extends StatelessWidget {
  const _EmptyWalletState({required this.onAddCredential});

  final VoidCallback onAddCredential;

  @override
  Widget build(BuildContext context) {
    final text = SubpageL10n.of(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AnsibleDesign.paperElev,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AnsibleDesign.ruleSoft, width: 0.5),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AnsibleDesign.accentSoft,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(
              Icons.verified_user_outlined,
              color: AnsibleDesign.accent,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text.t('noCredentials'),
                  style: const TextStyle(
                    color: AnsibleDesign.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  text.t('noCredentialsSub'),
                  style: const TextStyle(
                    color: AnsibleDesign.inkMuted,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onAddCredential,
            icon: const Icon(Icons.add),
            tooltip: text.t('addCredential'),
          ),
        ],
      ),
    );
  }
}

class _IdentityCard extends StatelessWidget {
  const _IdentityCard({
    required this.name,
    required this.en,
    required this.type,
    required this.sub,
    required this.uses,
    required this.age,
    required this.keyFragment,
    this.onCopyDid,
    this.primary = false,
  });

  final String name;
  final String en;
  final String type;
  final String sub;
  final String uses;
  final String age;
  final String keyFragment;
  final VoidCallback? onCopyDid;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: primary ? AnsibleDesign.paperWhite : Colors.transparent,
        borderRadius: BorderRadius.circular(AnsibleDesign.cardRadius),
        border: Border.all(
          color: primary ? AnsibleDesign.accent : AnsibleDesign.rule,
          width: AnsibleDesign.hairline,
        ),
      ),
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      en,
                      style: const TextStyle(
                        fontFamily: AnsibleDesign.mono,
                        fontSize: 9,
                        letterSpacing: 1.4,
                        color: AnsibleDesign.inkFaint,
                      ),
                    ),
                  ),
                  Text(
                    age,
                    style: const TextStyle(
                      fontFamily: AnsibleDesign.mono,
                      fontSize: 9,
                      letterSpacing: 1,
                      color: AnsibleDesign.inkFaint,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    name,
                    style: TextStyle(
                      fontSize: primary ? 22 : 17,
                      fontWeight: FontWeight.w500,
                      color: AnsibleDesign.ink,
                    ),
                  ),
                  if (primary)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: AnsibleDesign.accent,
                          width: 0.5,
                        ),
                        borderRadius: BorderRadius.circular(2),
                      ),
                      child: Text(
                        SubpageL10n.of(context).t('primary'),
                        style: const TextStyle(
                          fontFamily: AnsibleDesign.mono,
                          fontSize: 8,
                          letterSpacing: 1.4,
                          color: AnsibleDesign.accent,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                sub,
                style: const TextStyle(
                  fontSize: 12.5,
                  height: 1.55,
                  color: AnsibleDesign.inkMuted,
                  fontStyle: FontStyle.italic,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      keyFragment,
                      style: const TextStyle(
                        fontFamily: AnsibleDesign.mono,
                        fontSize: 10,
                        letterSpacing: 0.5,
                        color: AnsibleDesign.inkFaint,
                      ),
                    ),
                  ),
                  if (onCopyDid != null)
                    IconButton(
                      key: const Key('copy_holder_did'),
                      onPressed: onCopyDid,
                      icon: const Icon(Icons.copy_outlined, size: 17),
                      tooltip: SubpageL10n.of(context).t('copyFullDid'),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              const Divider(color: AnsibleDesign.ruleSoft, height: 1),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    type,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AnsibleDesign.inkMuted,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    uses,
                    style: const TextStyle(
                      fontFamily: AnsibleDesign.mono,
                      fontSize: 9,
                      letterSpacing: 1,
                      color: AnsibleDesign.inkFaint,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CredentialTile extends StatelessWidget {
  const _CredentialTile({
    required this.credential,
    required this.onOpen,
    required this.onDelete,
    required this.selectedForProfile,
    required this.onProfileSelectionChanged,
  });

  final WalletCredential credential;
  final VoidCallback onOpen;
  final VoidCallback onDelete;
  final bool selectedForProfile;
  final ValueChanged<bool>? onProfileSelectionChanged;

  @override
  Widget build(BuildContext context) {
    final text = SubpageL10n.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final surface = dark
        ? AnsibleDesign.darkPaperElev
        : AnsibleDesign.paperElev;
    final rule = dark ? AnsibleDesign.darkRuleSoft : AnsibleDesign.ruleSoft;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('credential_${credential.credentialId}'),
        onTap: onOpen,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: surface,
            border: Border.all(color: rule, width: 0.5),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: _statusColor(
                    context,
                    credential.status,
                  ).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.verified_user_outlined,
                  color: _statusColor(context, credential.status),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _credentialDisplayName(context, credential),
                      style: const TextStyle(
                        color: AnsibleDesign.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _StatusChip(status: credential.status),
                        Text(
                          text.f('expires', {
                            'date': _formatDate(credential.validUntil),
                          }),
                          style: const TextStyle(color: AnsibleDesign.inkMuted),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      credential.issuerDid,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AnsibleDesign.inkFaint,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (onProfileSelectionChanged != null || selectedForProfile)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Switch.adaptive(
                      key: ValueKey(
                        'profile_credential_${credential.credentialId}',
                      ),
                      value: selectedForProfile,
                      onChanged: onProfileSelectionChanged,
                    ),
                    Text(
                      selectedForProfile
                          ? context.uiCopy(
                              zh: '已放到個人檔案',
                              en: 'Shown on profile',
                            )
                          : context.uiCopy(zh: '放到個人檔案', en: 'Show on profile'),
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: AnsibleDesign.inkMuted,
                      ),
                    ),
                  ],
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    context.uiCopy(zh: '僅限本機', en: 'Local only'),
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: AnsibleDesign.inkMuted,
                    ),
                  ),
                ),
              PopupMenuButton<String>(
                key: ValueKey('credential_actions_${credential.credentialId}'),
                tooltip: context.uiCopy(zh: '憑證操作', en: 'Credential actions'),
                onSelected: (value) {
                  if (value == 'open') onOpen();
                  if (value == 'delete') onDelete();
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: 'open',
                    child: Text(context.uiCopy(zh: '查看詳情', en: 'Details')),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(text.t('deleteLocalCredential')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final WalletCredentialStatus status;

  @override
  Widget build(BuildContext context) {
    final color = _statusColor(context, status);
    final text = SubpageL10n.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        _statusLabel(status, text),
        style: TextStyle(
          color: color,
          fontWeight: FontWeight.w700,
          fontSize: 12,
        ),
      ),
    );
  }
}

Color _statusColor(BuildContext context, WalletCredentialStatus status) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  switch (status) {
    case WalletCredentialStatus.active:
      return dark ? AnsibleDesign.darkMoss : AnsibleDesign.moss;
    case WalletCredentialStatus.unchecked:
    case WalletCredentialStatus.stale:
    case WalletCredentialStatus.expired:
      return dark ? AnsibleDesign.darkHighlight : AnsibleDesign.lavender;
    case WalletCredentialStatus.revoked:
    case WalletCredentialStatus.suspended:
    case WalletCredentialStatus.deleted:
      return dark ? AnsibleDesign.darkEmber : AnsibleDesign.danger;
  }
}

String _statusLabel(WalletCredentialStatus status, SubpageL10n text) {
  switch (status) {
    case WalletCredentialStatus.active:
      return text.t('statusActive');
    case WalletCredentialStatus.unchecked:
      return text.t('statusUnchecked');
    case WalletCredentialStatus.stale:
      return text.t('statusStale');
    case WalletCredentialStatus.expired:
      return text.t('statusExpired');
    case WalletCredentialStatus.revoked:
      return text.t('statusRevoked');
    case WalletCredentialStatus.suspended:
      return text.t('statusSuspended');
    case WalletCredentialStatus.deleted:
      return text.t('statusDeleted');
  }
}

String _formatDate(DateTime value) {
  final utc = value.toUtc();
  final month = utc.month.toString().padLeft(2, '0');
  final day = utc.day.toString().padLeft(2, '0');
  return '${utc.year}-$month-$day';
}

bool _isTwdiwCredential(WalletCredential credential) =>
    credential.credentialType.startsWith('TWDIWCredential:');

String _credentialDisplayName(
  BuildContext context,
  WalletCredential credential,
) {
  if (credential.credentialType == 'TrisAuraHumanityCredential') {
    final names = trustCopyTable['credential.citizenCard.name']!;
    if (credential.displayName == '自然人憑證隱私真人驗證' ||
        credential.displayName == names.$1 ||
        credential.displayName == names.$2) {
      return trustCopy(context, 'credential.citizenCard.name');
    }
  }
  final canonicalName = switch (credential.credentialType) {
    'NationalityCredential' => 'Verified Nationality',
    'TaiwanCitizenshipCredential' => 'Taiwan Citizenship',
    'AgeOver18Credential' => 'Age 18 or Older',
    'TrisAuraHumanityCredential' => 'Verified Human',
    _ => null,
  };
  if (canonicalName == null ||
      (credential.displayName != canonicalName &&
          credential.displayName != credential.credentialType)) {
    return credential.displayName;
  }
  return switch (credential.credentialType) {
    'NationalityCredential' => context.uiCopy(
      zh: '國籍驗證',
      en: 'Verified Nationality',
    ),
    'TaiwanCitizenshipCredential' => context.uiCopy(
      zh: '台灣國籍',
      en: 'Taiwanese nationality',
    ),
    'AgeOver18Credential' => context.uiCopy(
      zh: '年滿 18 歲',
      en: 'Age 18 or Older',
    ),
    'TrisAuraHumanityCredential' => context.uiCopy(
      zh: 'Lv.2 證件驗證',
      en: 'Lv.2 ID check',
    ),
    _ => credential.displayName,
  };
}
