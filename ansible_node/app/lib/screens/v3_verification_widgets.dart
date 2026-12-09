import 'dart:convert';

import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/v3_relay_client.dart';
import '../services/v3_session_store.dart';
import '../services/v3_thin_client_service.dart';
import '../services/zkpassport_srs_service.dart';
import '../theme/ansible_design.dart';

/// Distinct Lv.1 / Lv.2 anonymous human badge shown alongside posts & replies.
class V3HumanBadge extends StatelessWidget {
  const V3HumanBadge({super.key, required this.tier});

  final V3TrustTier tier;

  @override
  Widget build(BuildContext context) {
    if (tier == V3TrustTier.lv2StrongHuman) {
      return Container(
        key: const Key('v3_badge_lv2'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: AnsibleDesign.lavender.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          context.uiCopy(zh: 'Lv.2 強驗證真人', en: 'Lv.2 Verified'),
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: AnsibleDesign.lavender,
          ),
        ),
      );
    }

    if (tier == V3TrustTier.lv1SmsHuman) {
      return Container(
        key: const Key('v3_badge_lv1'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.teal.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          context.uiCopy(zh: 'Lv.1 已驗證帳號', en: 'Lv.1 Verified'),
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: Colors.teal,
          ),
        ),
      );
    }

    return Text(
      context.uiCopy(zh: 'Lv.0 訪客', en: 'Lv.0'),
      key: const Key('v3_badge_lv0'),
      style: const TextStyle(fontSize: 11, color: AnsibleDesign.inkMuted),
    );
  }
}

/// Phase 2 intuitive 3-tier board creation dialog:
/// Lv.0 完全開放 / Lv.1 一般真人版（預設） / Lv.2 強驗證專區.
Future<bool?> showV3CreateBoardDialog({
  required BuildContext context,
  required V3ThinClientService service,
}) {
  final titleController = TextEditingController();
  final descController = TextEditingController();
  var selectedTier = 1; // Lv.1 default per ARCHITECTURE_AND_ROADMAP_V3 Phase 2
  String? errorText;
  var submitting = false;

  return showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            title: Text(context.uiCopy(zh: '建立新看板', en: 'Create Board')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const Key('v3_board_title_input'),
                    controller: titleController,
                    decoration: InputDecoration(
                      labelText: context.uiCopy(zh: '看板名稱', en: 'Board title'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('v3_board_desc_input'),
                    controller: descController,
                    decoration: InputDecoration(
                      labelText: context.uiCopy(zh: '看板簡介', en: 'Description'),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    context.uiCopy(zh: '發言防禦等級', en: 'Posting defense tier'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  RadioGroup<int>(
                    groupValue: selectedTier,
                    onChanged: (v) {
                      if (v != null) setState(() => selectedTier = v);
                    },
                    child: Column(
                      children: [
                        RadioListTile<int>(
                          key: const Key('v3_board_tier_0'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: 0,
                          title: Text(
                            context.uiCopy(zh: '完全開放（Lv.0）', en: 'Open (Lv.0)'),
                          ),
                          subtitle: Text(
                            context.uiCopy(
                              zh: '一般訪客與所有帳號皆可留言',
                              en: 'Guests and all signed-in users',
                            ),
                          ),
                        ),
                        RadioListTile<int>(
                          key: const Key('v3_board_tier_1'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: 1,
                          title: Text(
                            context.uiCopy(
                              zh: '一般討論版（Lv.1 預設・防刷）',
                              en: 'Verified Accounts (Lv.1 Default)',
                            ),
                          ),
                          subtitle: Text(
                            context.uiCopy(
                              zh: 'Google / GitHub 匿名去重（\$0、10 秒，亦支援門號）',
                              en: 'Google / GitHub OAuth deduplication (\$0, 10s)',
                            ),
                          ),
                        ),
                        RadioListTile<int>(
                          key: const Key('v3_board_tier_2'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: 2,
                          title: Text(
                            context.uiCopy(
                              zh: '強驗證專區（Lv.2）',
                              en: 'High-Assurance (Lv.2)',
                            ),
                          ),
                          subtitle: Text(
                            context.uiCopy(
                              zh: '晶片護照 NFC 一證一號，適用敏感議題',
                              en: 'Passport NFC 1-doc-1-account for sensitive topics',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      errorText!,
                      style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: submitting
                    ? null
                    : () => Navigator.of(dialogContext).pop(false),
                child: Text(context.uiCopy(zh: '取消', en: 'Cancel')),
              ),
              FilledButton(
                key: const Key('v3_board_submit_button'),
                onPressed: submitting
                    ? null
                    : () async {
                        setState(() {
                          submitting = true;
                          errorText = null;
                        });
                        try {
                          await service.createBoard(
                            title: titleController.text.trim(),
                            description: descController.text.trim(),
                            minPostTier: selectedTier,
                          );
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        } catch (error) {
                          setState(() {
                            errorText = error.toString();
                            submitting = false;
                          });
                        }
                      },
                child: Text(context.uiCopy(zh: '建立看板', en: 'Create')),
              ),
            ],
          );
        },
      );
    },
  );
}

/// De-walletized on-demand "匿名真人認證" wizard (Lv.1 OAuth/SMS & real Lv.2 Passport NFC + ZKPassport).
Future<bool?> showV3HumanVerificationWizard({
  required BuildContext context,
  required V3ThinClientService service,
  int initialTier = 1,
  String? handoffId,
  NfcPassportReader? passportReader,
  PassportMrzScanner? passportMrzScanner,
  ZkpProver? passportZkpProver,
  ZkpSrsProvider? passportSrsProvider,
}) {
  final phoneController = TextEditingController();
  final codeController = TextEditingController();
  final docNumberController = TextEditingController();
  final dobController = TextEditingController();
  final expiryController = TextEditingController();
  final reader = passportReader ?? const PlatformNfcPassportReader();
  final mrzScanner = passportMrzScanner ?? const PlatformPassportMrzScanner();
  var targetTier = initialTier;
  String? challengeId;
  String? statusMessage;
  String? errorMessage;
  var busy = false;

  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) {
      return StatefulBuilder(
        builder: (context, setState) {
          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              20,
              20,
              MediaQuery.of(context).viewInsets.bottom + 24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  context.uiCopy(zh: '匿名真人認證', en: 'Anonymous Human Verification'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  context.uiCopy(
                    zh: '不儲存任何姓名、手機或護照號碼明文，僅在隔離驗證服務中計算單向去重雜湊。',
                    en: 'Zero raw phone or passport fields are stored — only irreversible deduplication hashes.',
                  ),
                  style: const TextStyle(fontSize: 12, color: AnsibleDesign.inkMuted),
                ),
                const SizedBox(height: 12),
                SegmentedButton<int>(
                  segments: [
                    ButtonSegment(
                      value: 1,
                      label: Text(context.uiCopy(zh: 'Lv.1 帳號去重', en: 'Lv.1 OAuth')),
                    ),
                    ButtonSegment(
                      value: 2,
                      label: Text(context.uiCopy(zh: 'Lv.2 護照 NFC', en: 'Lv.2 Passport')),
                    ),
                  ],
                  selected: {targetTier},
                  onSelectionChanged: (set) => setState(() {
                    targetTier = set.first;
                    errorMessage = null;
                    statusMessage = null;
                  }),
                ),
                const SizedBox(height: 14),
                if (targetTier == 1) ...[
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          key: const Key('v3_verify_oauth_google_button'),
                          onPressed: busy
                              ? null
                              : () async {
                                  setState(() {
                                    busy = true;
                                    errorMessage = null;
                                  });
                                  try {
                                    final started = await service.startOAuthVerification(
                                      provider: 'google',
                                      redirectUri: 'elix://oauth/callback',
                                    );
                                    setState(() {
                                      statusMessage = context.uiCopy(
                                        zh: '已建立 Google 匿名驗證連結（${started.state.substring(0, started.state.length > 8 ? 8 : started.state.length)}…）。不儲存 Email 明文。',
                                        en: 'Google OAuth anti-bot verification started (no raw email stored).',
                                      );
                                      busy = false;
                                    });
                                  } catch (error) {
                                    setState(() {
                                      errorMessage = error.toString();
                                      busy = false;
                                    });
                                  }
                                },
                          child: Text(context.uiCopy(zh: 'Google 驗證 (\$0)', en: 'Google (\$0)')),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          key: const Key('v3_verify_oauth_github_button'),
                          onPressed: busy
                              ? null
                              : () async {
                                  setState(() {
                                    busy = true;
                                    errorMessage = null;
                                  });
                                  try {
                                    final started = await service.startOAuthVerification(
                                      provider: 'github',
                                      redirectUri: 'elix://oauth/callback',
                                    );
                                    setState(() {
                                      statusMessage = context.uiCopy(
                                        zh: '已建立 GitHub 匿名驗證連結（${started.state.substring(0, started.state.length > 8 ? 8 : started.state.length)}…）。',
                                        en: 'GitHub OAuth anti-bot verification started.',
                                      );
                                      busy = false;
                                    });
                                  } catch (error) {
                                    setState(() {
                                      errorMessage = error.toString();
                                      busy = false;
                                    });
                                  }
                                },
                          child: Text(context.uiCopy(zh: 'GitHub 驗證 (\$0)', en: 'GitHub (\$0)')),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('v3_verify_phone_input'),
                    controller: phoneController,
                    keyboardType: TextInputType.phone,
                    decoration: InputDecoration(
                      labelText: context.uiCopy(zh: '或改用台灣手機門號（選配）', en: 'Or mobile number (optional)'),
                      hintText: '0912345678',
                    ),
                  ),
                  if (challengeId != null) ...[
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('v3_verify_otp_input'),
                      controller: codeController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: context.uiCopy(zh: '6 位數簡訊驗證碼', en: '6-digit SMS code'),
                      ),
                    ),
                  ],
                ] else ...[
                  Text(
                    context.uiCopy(
                      zh: '掃描或輸入護照資料頁資訊後，將手機背面靠近晶片護照完成本地零知識驗證，原始護照資料絕不離機（60 秒完成，支援 90 天冷卻轉移）。',
                      en: 'Scan or enter your passport MRZ, then hold your phone against the ePassport for local ZK verification (raw chip data never leaves device).',
                    ),
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    key: const Key('v3_passport_scan_mrz_button'),
                    icon: const Icon(Icons.document_scanner_outlined, size: 18),
                    onPressed: busy
                        ? null
                        : () async {
                            setState(() {
                              busy = true;
                              errorMessage = null;
                            });
                            try {
                              final access = await mrzScanner.scan();
                              docNumberController.text = access.documentNumber;
                              dobController.text = access.dateOfBirth;
                              expiryController.text = access.dateOfExpiry;
                              setState(() {
                                statusMessage = context.uiCopy(
                                  zh: '已辨識護照 MRZ，請點擊下方按鈕感應晶片。',
                                  en: 'Passport MRZ recognized. Tap below to scan NFC chip.',
                                );
                                busy = false;
                              });
                            } on Object {
                              setState(() {
                                errorMessage = context.uiCopy(
                                  zh: '無法辨識護照資料頁，請手動輸入或重試掃描。',
                                  en: 'Could not recognize MRZ. Enter fields manually or retry.',
                                );
                                busy = false;
                              });
                            }
                          },
                    label: Text(
                      context.uiCopy(zh: '相機掃描護照資料頁 (MRZ)', en: 'Scan Passport MRZ'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('v3_passport_doc_number_input'),
                    controller: docNumberController,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: context.uiCopy(zh: '護照號碼', en: 'Passport number'),
                      hintText: '300000000',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('v3_passport_dob_input'),
                          controller: dobController,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: context.uiCopy(zh: '出生日期 (YYMMDD)', en: 'DOB (YYMMDD)'),
                            hintText: '900101',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          key: const Key('v3_passport_expiry_input'),
                          controller: expiryController,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: context.uiCopy(zh: '有效期限 (YYMMDD)', en: 'Expiry (YYMMDD)'),
                            hintText: '320101',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (statusMessage != null) ...[
                  const SizedBox(height: 8),
                  Text(statusMessage!, style: const TextStyle(color: Colors.teal, fontSize: 12.5)),
                ],
                if (errorMessage != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    errorMessage!,
                    key: const Key('v3_verify_error'),
                    style: const TextStyle(color: Colors.redAccent, fontSize: 12.5),
                  ),
                ],
                const SizedBox(height: 14),
                if (targetTier == 1 && challengeId == null)
                  FilledButton(
                    key: const Key('v3_verify_sms_send_button'),
                    onPressed: busy
                        ? null
                        : () async {
                            setState(() {
                              busy = true;
                              errorMessage = null;
                            });
                            try {
                              final res = await service.startSmsVerification(
                                phone: phoneController.text.trim(),
                              );
                              setState(() {
                                challengeId = res.challengeId;
                                statusMessage = context.uiCopy(
                                  zh: '驗證碼已寄出，請在 5 分鐘內輸入。',
                                  en: 'OTP sent. Enter it within 5 minutes.',
                                );
                                busy = false;
                              });
                            } on V3RelayException catch (error) {
                              setState(() {
                                errorMessage = error.error == 'voip_carrier_blocked'
                                    ? context.uiCopy(
                                        zh: '不支援虛擬門號／VoIP，請使用實體電信門號。',
                                        en: 'VoIP/virtual numbers are blocked. Use a physical carrier SIM.',
                                      )
                                    : error.toString();
                                busy = false;
                              });
                            } catch (error) {
                              setState(() {
                                errorMessage = error.toString();
                                busy = false;
                              });
                            }
                          },
                    child: Text(context.uiCopy(zh: '發送簡訊驗證碼', en: 'Send SMS Code')),
                  )
                else if (targetTier == 1)
                  FilledButton(
                    key: const Key('v3_verify_sms_confirm_button'),
                    onPressed: busy
                        ? null
                        : () async {
                            setState(() {
                              busy = true;
                              errorMessage = null;
                            });
                            try {
                              await service.completeSmsVerification(
                                challengeId: challengeId!,
                                code: codeController.text.trim(),
                                handoffId: handoffId,
                              );
                              if (sheetContext.mounted) {
                                Navigator.of(sheetContext).pop(true);
                              }
                            } catch (error) {
                              setState(() {
                                errorMessage = error.toString();
                                busy = false;
                              });
                            }
                          },
                    child: Text(context.uiCopy(zh: '完成 Lv.1 真人認證', en: 'Complete Lv.1')),
                  )
                else
                  FilledButton(
                    key: const Key('v3_verify_passport_button'),
                    onPressed: busy
                        ? null
                        : () async {
                            final accountDid = service.account?.did;
                            if (accountDid == null || accountDid.isEmpty) {
                              setState(() {
                                errorMessage = context.uiCopy(
                                  zh: '請先登入帳號再進行護照認證。',
                                  en: 'Sign in before verifying your passport.',
                                );
                              });
                              return;
                            }
                            final accessData = PassportAccessData(
                              documentNumber: docNumberController.text,
                              dateOfBirth: dobController.text,
                              dateOfExpiry: expiryController.text,
                            );
                            try {
                              accessData.validate();
                            } on FormatException {
                              setState(() {
                                errorMessage = context.uiCopy(
                                  zh: '請輸入護照號碼，以及 YYMMDD 格式的出生日期與有效期限。',
                                  en: 'Enter passport number, DOB, and expiry in YYMMDD format.',
                                );
                              });
                              return;
                            }
                            setState(() {
                              busy = true;
                              errorMessage = null;
                              statusMessage = context.uiCopy(
                                zh: '正在感應護照 NFC 晶片…',
                                en: 'Scanning ePassport NFC chip…',
                              );
                            });
                            try {
                              if (!await reader.isAvailable()) {
                                throw StateError(
                                  context.uiCopy(
                                    zh: '這台裝置不支援護照 NFC，或 NFC 目前無法使用。',
                                    en: 'Passport NFC is unavailable on this device.',
                                  ),
                                );
                              }
                              PassportData? scanned;
                              String? scanError;
                              await reader.scan(
                                accessData: accessData,
                                onPassportRead: (d) => scanned = d,
                                onError: (msg) => scanError = msg,
                              );
                              if (scanError != null) {
                                throw StateError(scanError!);
                              }
                              final passportData = scanned;
                              if (passportData == null) {
                                throw StateError(
                                  context.uiCopy(
                                    zh: '護照 NFC 讀取失敗，請重試。',
                                    en: 'Passport NFC read failed. Please retry.',
                                  ),
                                );
                              }
                              if (!passportData.sodSignatureVerified ||
                                  !passportData.dataGroupHashesVerified) {
                                throw StateError(
                                  context.uiCopy(
                                    zh: '晶片資料未通過 SOD 簽章與完整性驗證。',
                                    en: 'Chip failed SOD signature or integrity verification.',
                                  ),
                                );
                              }
                              if (!passportData.countrySigningCertificateVerified) {
                                throw StateError(
                                  context.uiCopy(
                                    zh: '護照簽發國憑證不在受信任清單中。',
                                    en: 'Passport CSCA certificate is not in the trust list.',
                                  ),
                                );
                              }

                              final srs = passportSrsProvider ?? ZkPassportSrsService();
                              final prover = passportZkpProver ??
                                  ZkpProverImpl(srsProvider: srs);
                              if (passportZkpProver == null) {
                                setState(() {
                                  statusMessage = context.uiCopy(
                                    zh: '正在準備本地零知識證明參數…',
                                    en: 'Preparing local ZK parameters…',
                                  );
                                });
                                await srs.acquire();
                              }

                              setState(() {
                                statusMessage = context.uiCopy(
                                  zh: '正在取得單次挑戰並於本機產生零知識證明…',
                                  en: 'Requesting challenge & generating local ZK proof…',
                                );
                              });
                              final challenge =
                                  await service.requestPassportChallenge();
                              final zkpProof = await prover.prove(
                                passport: passportData,
                                challenge: ZkpChallengeBinding(
                                  challengeId: challenge.challengeId,
                                  nonce: challenge.nonce,
                                  did: accountDid,
                                  issuer: challenge.issuer,
                                  scope: challenge.scope,
                                ),
                              );

                              final decodedProof = jsonDecode(zkpProof.proofHex);
                              setState(() {
                                statusMessage = context.uiCopy(
                                  zh: '正在提交匿名證明至隔離驗證服務…',
                                  en: 'Submitting anonymous proof for verification…',
                                );
                              });
                              await service.completePassportVerification(
                                proofEnvelope: {
                                  'proof_envelope': decodedProof,
                                  'challenge_id': challenge.challengeId,
                                  'challenge_nonce': challenge.nonce,
                                  'challenge_issuer': challenge.issuer,
                                  'challenge_scope': challenge.scope,
                                  'nationality': passportData.nationality,
                                  'circuit_version': ZkpProof.kCircuitVersion,
                                  'verification_key_hash': 'sha256:${zkpProof.vkHash}',
                                },
                                handoffId: handoffId,
                              );
                              if (sheetContext.mounted) {
                                Navigator.of(sheetContext).pop(true);
                              }
                            } catch (error) {
                              setState(() {
                                errorMessage = error.toString();
                                statusMessage = null;
                                busy = false;
                              });
                            }
                          },
                    child: Text(
                      context.uiCopy(zh: '開始 NFC 護照感應認證', en: 'Scan ePassport NFC'),
                    ),
                  ),
              ],
            ),
          );
        },
      );
    },
  );
}

/// Thread detail view with top "一鍵只看已驗證真人留言" toggle & Lv.1/Lv.2 badges.
class V3ThreadDetailScreen extends StatefulWidget {
  const V3ThreadDetailScreen({
    super.key,
    required this.service,
    required this.thread,
  });

  final V3ThinClientService service;
  final AppViewTimelineItem thread;

  @override
  State<V3ThreadDetailScreen> createState() => _V3ThreadDetailScreenState();
}

class _V3ThreadDetailScreenState extends State<V3ThreadDetailScreen> {
  bool _verifiedHumansOnly = false;
  bool _loading = true;
  List<AppViewTimelineItem> _replies = const [];

  @override
  void initState() {
    super.initState();
    _loadReplies();
  }

  Future<void> _loadReplies() async {
    setState(() => _loading = true);
    try {
      final page = await widget.service.fetchThread(widget.thread.entityId);
      if (!mounted) return;
      setState(() {
        _replies = page.items;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<AppViewTimelineItem> get _visibleReplies {
    if (!_verifiedHumansOnly) return _replies;
    return _replies
        .where(
          (r) =>
              V3TrustTier.fromReputationTier(r.authorReputationTier).level >= 1,
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final title = (widget.thread.payload['title'] as String?) ?? '討論串';
    final content = (widget.thread.payload['content'] as String?) ?? '';
    final replies = _visibleReplies;

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      widget.thread.authorHandle ?? widget.thread.authorDid,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(width: 8),
                    V3HumanBadge(
                      tier: V3TrustTier.fromReputationTier(
                        widget.thread.authorReputationTier,
                      ),
                    ),
                  ],
                ),
                if (content.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(content),
                ],
                const SizedBox(height: 12),
                FilterChip(
                  key: const Key('v3_thread_verified_humans_only'),
                  label: Text(
                    context.uiCopy(
                      zh: '一鍵只看已驗證真人留言',
                      en: 'Verified human replies only',
                    ),
                  ),
                  selected: _verifiedHumansOnly,
                  onSelected: (v) => setState(() => _verifiedHumansOnly = v),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView.separated(
                    itemCount: replies.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final reply = replies[index];
                      final tier = V3TrustTier.fromReputationTier(
                        reply.authorReputationTier,
                      );
                      return ListTile(
                        title: Text((reply.payload['content'] as String?) ?? ''),
                        subtitle: Text(reply.authorHandle ?? reply.authorDid),
                        trailing: V3HumanBadge(tier: tier),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Public board moderator Audit Log sheet (Constitution V2.0 Base Rule 6 / Phase 3).
Future<void> showV3BoardAuditLogSheet({
  required BuildContext context,
  required V3ThinClientService service,
  required String boardId,
  required String boardTitle,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (context) {
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        builder: (context, controller) {
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${context.uiCopy(zh: '公開版主治理日誌', en: 'Public Audit Log')} · $boardTitle',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: FutureBuilder<List<Map<String, dynamic>>>(
                  future: service.fetchBoardAuditLog(boardId),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError) {
                      return Center(child: Text('${snapshot.error}'));
                    }
                    final actions = snapshot.data ?? const [];
                    if (actions.isEmpty) {
                      return Center(
                        child: Text(
                          context.uiCopy(
                            zh: '此看板目前無刪文或鎖文處置紀錄。',
                            en: 'No moderation actions recorded on this board.',
                          ),
                        ),
                      );
                    }
                    return ListView.separated(
                      controller: controller,
                      itemCount: actions.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final entry = actions[index];
                        final action = entry['action'] as String? ?? '';
                        final reason = entry['reason_code'] as String? ?? '';
                        final target = entry['target_ref'] as String? ?? '';
                        final ts = entry['inserted_at'] as String? ?? '';
                        return ListTile(
                          key: Key('v3_audit_action_$index'),
                          title: Text('$action · $reason'),
                          subtitle: Text('$target\n$ts'),
                          isThreeLine: true,
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          );
        },
      );
    },
  );
}
