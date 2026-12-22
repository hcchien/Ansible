import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:flutter/material.dart';

import 'consensus_screen.dart';
import 'taste_screen.dart';
import 'companions_screen.dart';

import '../config/app_environment.dart';
import '../l10n/app_l10n.dart';
import '../services/v3_relay_client.dart';
import '../services/v3_session_store.dart';
import '../services/v3_thin_client_service.dart';
import '../theme/ansible_design.dart';
import 'v3_editorial_widgets.dart';
import 'v3_reply_composer.dart';
import 'v3_terms_gate.dart';

/// Compatibility name; presentation uses verification rather than person labels.
class V3HumanBadge extends StatelessWidget {
  const V3HumanBadge({super.key, required this.tier});
  final V3TrustTier tier;

  @override
  Widget build(BuildContext context) => V3VerificationBadge(tier: tier);
}

/// Phase 2 intuitive 3-tier board creation dialog:
/// Lv.0 完全開放 / Lv.1 帳號驗證（預設） / Lv.2 進階驗證專區.
Future<bool?> showV3CreateBoardDialog({
  required BuildContext context,
  required V3ThinClientService service,
}) async {
  if (!await ensureV3Terms(context) || !context.mounted) return false;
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
                              zh: '進階驗證專區（Lv.2）',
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
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontSize: 12,
                      ),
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
                          if (!context.mounted) return;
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

/// On-demand account verification or third-level passport human verification.
Future<bool?> showV3HumanVerificationWizard({
  required BuildContext context,
  required V3ThinClientService service,
  int initialTier = 1,
  bool enableSms = false,
  bool fixedTier = false,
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
      return _VerificationControllerScope(
        controllers: [
          phoneController,
          codeController,
          docNumberController,
          dobController,
          expiryController,
        ],
        child: ListenableBuilder(
          listenable: service,
          builder: (context, _) => StatefulBuilder(
            builder: (context, setState) {
              return SingleChildScrollView(
                child: Padding(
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
                        context.uiCopy(zh: '驗證帳號', en: 'Account verification'),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        context.uiCopy(
                          zh: 'Lv.1 完成防濫用帳號驗證，不保證一人一號；Lv.2 透過證件完成進階驗證與重複帳號檢查。原始個資不會儲存，僅在隔離驗證服務保存帶有密鑰的去重指紋。',
                          en: 'Lv.1 provides anti-abuse account verification, not a guarantee of one account per person; Lv.2 adds document verification and duplicate-account checks. Only keyed deduplication fingerprints are retained in the isolated verifier.',
                        ),
                        style: const TextStyle(
                          fontSize: 12,
                          color: AnsibleDesign.inkMuted,
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (!fixedTier)
                        SegmentedButton<int>(
                          segments: [
                            ButtonSegment(
                              value: 1,
                              label: Text(
                                context.uiCopy(
                                  zh: 'Lv.1 帳號去重',
                                  en: 'Lv.1 OAuth',
                                ),
                              ),
                            ),
                            ButtonSegment(
                              value: 2,
                              label: Text(
                                context.uiCopy(
                                  zh: 'Lv.2 護照 NFC',
                                  en: 'Lv.2 Passport',
                                ),
                              ),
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
                      if (targetTier == 1 && service.trustTier.level >= 1)
                        Text(
                          context.uiCopy(
                            zh: '已完成帳號驗證，無須再次驗證 Lv.1 資格。',
                            en: 'Account verified. No further verification is needed for Lv.1.',
                          ),
                          key: const Key('v3_oauth_verified'),
                        ),
                      if (targetTier == 1 && service.trustTier.level >= targetTier)
                        TextButton(
                          key: const Key('v3_verify_return'),
                          onPressed: () => Navigator.of(sheetContext).pop(true),
                          child: Text(
                            context.uiCopy(zh: '完成，返回原畫面', en: 'Done, return'),
                          ),
                        ),
                      if (targetTier == 1 && service.trustTier.level < 1) ...[
                        Text(
                          context.uiCopy(
                            zh: '前往 Google 或 GitHub 授權確認帳號。已驗證電子郵件會用於跨平台去重（包含 Gmail 別名）；僅保留帶有密鑰的指紋，不保存原始 email 或個人檔案。這不會新增登入方式。',
                            en: 'Continue to Google or GitHub to verify your account. Verified emails are checked across providers, including Gmail aliases. Only keyed fingerprints are retained, not raw emails or profiles. This does not add a sign-in method.',
                          ),
                        ),
                        const SizedBox(height: 12),
                        Column(
                          children: [
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                key: const Key('v3_verify_oauth_google_button'),
                                icon: Image.asset(
                                  'assets/oauth/google.png',
                                  width: 20,
                                  height: 20,
                                  excludeFromSemantics: true,
                                ),
                                style: _oauthButtonStyle,
                                onPressed: busy
                                    ? null
                                    : () async {
                                        setState(() {
                                          busy = true;
                                          errorMessage = null;
                                        });
                                        try {
                                          await service.launchOAuthVerification(
                                            provider: 'google',
                                          );
                                          if (!context.mounted) return;
                                          setState(() {
                                            statusMessage = context.uiCopy(
                                              zh: '請在瀏覽器完成 Google 驗證後返回 App。',
                                              en: 'Complete Google verification in the browser and return to the app.',
                                            );
                                            busy = false;
                                          });
                                        } catch (error) {
                                          if (!context.mounted) return;
                                          setState(() {
                                            errorMessage =
                                                v3VerificationErrorMessage(
                                                  context,
                                                  error,
                                                );
                                            busy = false;
                                          });
                                        }
                                      },
                                label: Text(
                                  context.uiCopy(
                                    zh: '使用 Google 繼續',
                                    en: 'Continue with Google',
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                key: const Key('v3_verify_oauth_github_button'),
                                icon: Image.asset(
                                  'assets/oauth/github.png',
                                  width: 20,
                                  height: 20,
                                  excludeFromSemantics: true,
                                ),
                                style: _oauthButtonStyle,
                                onPressed: busy
                                    ? null
                                    : () async {
                                        setState(() {
                                          busy = true;
                                          errorMessage = null;
                                        });
                                        try {
                                          await service.launchOAuthVerification(
                                            provider: 'github',
                                          );
                                          if (!context.mounted) return;
                                          setState(() {
                                            statusMessage = context.uiCopy(
                                              zh: '請在瀏覽器完成 GitHub 驗證後返回 App。',
                                              en: 'Complete GitHub verification in the browser and return to the app.',
                                            );
                                            busy = false;
                                          });
                                        } catch (error) {
                                          if (!context.mounted) return;
                                          setState(() {
                                            errorMessage =
                                                v3VerificationErrorMessage(
                                                  context,
                                                  error,
                                                );
                                            busy = false;
                                          });
                                        }
                                      },
                                label: Text(
                                  context.uiCopy(
                                    zh: '使用 GitHub 繼續',
                                    en: 'Continue with GitHub',
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (enableSms)
                          TextField(
                            key: const Key('v3_verify_phone_input'),
                            controller: phoneController,
                            keyboardType: TextInputType.phone,
                            decoration: InputDecoration(
                              labelText: context.uiCopy(
                                zh: '或改用台灣手機門號（選配）',
                                en: 'Or mobile number (optional)',
                              ),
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
                              labelText: context.uiCopy(
                                zh: '6 位數簡訊驗證碼',
                                en: '6-digit SMS code',
                              ),
                            ),
                          ),
                        ],
                      ] else if (targetTier == 2) ...[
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
                          icon: const Icon(
                            Icons.document_scanner_outlined,
                            size: 18,
                          ),
                          onPressed: busy
                              ? null
                              : () async {
                                  setState(() {
                                    busy = true;
                                    errorMessage = null;
                                  });
                                  try {
                                    final access = await mrzScanner.scan();
                                    docNumberController.text =
                                        access.documentNumber;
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
                            context.uiCopy(
                              zh: '相機掃描護照資料頁 (MRZ)',
                              en: 'Scan Passport MRZ',
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          key: const Key('v3_passport_doc_number_input'),
                          controller: docNumberController,
                          textCapitalization: TextCapitalization.characters,
                          decoration: InputDecoration(
                            labelText: context.uiCopy(
                              zh: '護照號碼',
                              en: 'Passport number',
                            ),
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
                                  labelText: context.uiCopy(
                                    zh: '出生日期 (YYMMDD)',
                                    en: 'DOB (YYMMDD)',
                                  ),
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
                                  labelText: context.uiCopy(
                                    zh: '有效期限 (YYMMDD)',
                                    en: 'Expiry (YYMMDD)',
                                  ),
                                  hintText: '320101',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (statusMessage != null &&
                          (targetTier == 2 || service.trustTier.level < targetTier)) ...[
                        const SizedBox(height: 8),
                        Text(
                          statusMessage!,
                          style: const TextStyle(
                            color: Colors.teal,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                      if (errorMessage != null &&
                          (targetTier == 2 || service.trustTier.level < targetTier)) ...[
                        const SizedBox(height: 8),
                        Text(
                          errorMessage!,
                          key: const Key('v3_verify_error'),
                          style: const TextStyle(
                            color: Colors.redAccent,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      if (targetTier == 1 &&
                          service.trustTier.level < 1 &&
                          enableSms &&
                          challengeId == null)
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
                                    final res = await service
                                        .startSmsVerification(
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
                                      errorMessage =
                                          error.error == 'voip_carrier_blocked'
                                          ? context.uiCopy(
                                              zh: '不支援虛擬門號／VoIP，請使用實體電信門號。',
                                              en: 'VoIP/virtual numbers are blocked. Use a physical carrier SIM.',
                                            )
                                          : error.toString();
                                      busy = false;
                                    });
                                  } catch (error) {
                                    if (!context.mounted) return;
                                    setState(() {
                                      errorMessage = v3VerificationErrorMessage(
                                        context,
                                        error,
                                      );
                                      busy = false;
                                    });
                                  }
                                },
                          child: Text(
                            context.uiCopy(zh: '發送簡訊驗證碼', en: 'Send SMS Code'),
                          ),
                        )
                      else if (targetTier == 1 &&
                          service.trustTier.level < 1 &&
                          enableSms)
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
                                    );
                                    if (sheetContext.mounted) {
                                      Navigator.of(sheetContext).pop(true);
                                    }
                                  } catch (error) {
                                    if (!context.mounted) return;
                                    setState(() {
                                      errorMessage = v3VerificationErrorMessage(
                                        context,
                                        error,
                                      );
                                      busy = false;
                                    });
                                  }
                                },
                          child: Text(
                            context.uiCopy(
                              zh: '完成 Lv.1 帳號驗證',
                              en: 'Complete Lv.1',
                            ),
                          ),
                        )
                      else if (targetTier == 2)
                        FilledButton(
                          key: const Key('v3_verify_passport_button'),
                          onPressed: busy
                              ? null
                              : () async {
                                  final accountDid = service.account?.did;
                                  if (accountDid == null ||
                                      accountDid.isEmpty) {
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
                                    await service.verifyPassport(
                                      accessData: accessData,
                                      reader: reader,
                                      prover: passportZkpProver,
                                      srsProvider: passportSrsProvider,
                                      isCancelled: () => !context.mounted,
                                      onStage: (stage) {
                                        if (!context.mounted) return;
                                        setState(() {
                                          statusMessage = switch (stage) {
                                            V3PassportStage.scanning =>
                                              context.uiCopy(
                                                zh: '正在感應護照 NFC 晶片…',
                                                en: 'Scanning ePassport NFC chip…',
                                              ),
                                            V3PassportStage.preparing =>
                                              context.uiCopy(
                                                zh: '正在準備本地零知識證明參數…',
                                                en: 'Preparing local ZK parameters…',
                                              ),
                                            V3PassportStage.proving =>
                                              context.uiCopy(
                                                zh: '正在於本機產生零知識證明…',
                                                en: 'Generating local ZK proof…',
                                              ),
                                            V3PassportStage.submitting =>
                                              context.uiCopy(
                                                zh: '正在提交匿名證明至隔離驗證服務…',
                                                en: 'Submitting anonymous proof…',
                                              ),
                                          };
                                        });
                                      },
                                    );
                                    if (sheetContext.mounted) {
                                      Navigator.of(sheetContext).pop(true);
                                    }
                                  } catch (error) {
                                    if (!context.mounted) return;
                                    setState(() {
                                      errorMessage = v3VerificationErrorMessage(
                                        context,
                                        error,
                                      );
                                      statusMessage = null;
                                      busy = false;
                                    });
                                  }
                                },
                          child: Text(
                            context.uiCopy(
                              zh: '開始 NFC 護照感應認證',
                              en: 'Scan ePassport NFC',
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );
    },
  );
}

/// Thread detail with an advanced-verification filter and tier badges.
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
  final _replyFocus = FocusNode();
  bool get _canReply =>
      widget.service.isAuthenticated &&
      !widget.service.isAuthorBlocked(widget.thread.authorDid) &&
      widget.thread.payload['locked'] != true;

  void _focusReply() => _replyFocus.requestFocus();

  bool _verifiedHumansOnly = false;
  bool _loading = true;
  int _loadSequence = 0;
  bool _loadFailed = false;
  int? _nextCursor;
  bool _hasMore = false;
  bool _loadingMore = false;
  Map<String, dynamic>? _pilot;
  AppViewTimelineItem? _root;
  List<AppViewTimelineItem> _replies = const [];

  @override
  void initState() {
    super.initState();
    _root = widget.thread;
    if (AppEnvironment.showDiscussionPilots) {
      final key =
          (widget.thread.boardId ??
                  widget.thread.payload['boardId'] ??
                  widget.thread.payload['board_id'])
              ?.toString();
      widget.service.relayClient.discussionPilots().then((boards) {
        if (!mounted || key == null) return;
        for (final board in boards) {
          if (key == board['id'] || key == board['board_id']) {
            setState(() => _pilot = board);
            break;
          }
        }
      });
    }
    widget.service.addListener(_safetyChanged);
    _loadReplies();
  }

  void _safetyChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.service.removeListener(_safetyChanged);
    _replyFocus.dispose();
    _loadSequence++;
    super.dispose();
  }

  Future<void> _loadReplies() async {
    final sequence = ++_loadSequence;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _loadFailed = false;
    });
    try {
      final page = await widget.service.fetchThread(
        widget.thread.entityId,
        minTrustTier: _verifiedHumansOnly ? 2 : 0,
        limit: 50,
      );
      if (!mounted || sequence != _loadSequence) return;
      setState(() {
        _replies = page.items;
        _nextCursor = page.nextCursor;
        _hasMore = page.hasMore && page.nextCursor != null;
        _loading = false;
      });
      _hydrate([_root!, ...page.items], sequence);
    } catch (_) {
      if (mounted && sequence == _loadSequence) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
      }
    }
  }

  Future<void> _hydrate(List<AppViewTimelineItem> items, int sequence) async {
    try {
      final result = await widget.service.fetchEngagement(items);
      if (!mounted || sequence != _loadSequence) return;
      final byId = {for (final i in result) '${i.entityType}:${i.entityId}': i};
      setState(() {
        _root =
            byId['${widget.thread.entityType}:${widget.thread.entityId}'] ??
            _root;
        _replies = _replies
            .map((i) => byId['${i.entityType}:${i.entityId}'] ?? i)
            .toList();
      });
    } catch (_) {
      /* Counts can be retried without losing replies. */
    }
  }

  Future<void> _loadMoreReplies() async {
    if (_loadingMore || !_hasMore || _loading) return;
    final sequence = _loadSequence;
    final cursor = _nextCursor;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.service.fetchThread(
        widget.thread.entityId,
        cursor: cursor,
        limit: 50,
        minTrustTier: _verifiedHumansOnly ? 2 : 0,
      );
      if (!mounted || sequence != _loadSequence) return;
      setState(() {
        final seen = _replies
            .map((i) => '${i.entityType}:${i.entityId}')
            .toSet();
        _replies = [
          ..._replies,
          ...page.items.where((i) => seen.add('${i.entityType}:${i.entityId}')),
        ];
        _nextCursor = page.nextCursor;
        _hasMore =
            page.hasMore &&
            page.nextCursor != null &&
            page.nextCursor != cursor;
      });
      _hydrate(page.items, sequence);
    } catch (_) {
      if (mounted && sequence == _loadSequence) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.uiCopy(
                zh: '無法載入更多回覆，請重試。',
                en: 'Could not load more replies. Please retry.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted && sequence == _loadSequence) {
        setState(() => _loadingMore = false);
      }
    }
  }

  Future<void> _replyTo(AppViewTimelineItem target) async {
    final published = await showDialog<bool>(
      context: context,
      builder: (_) => V3ReplyComposer(service: widget.service, target: target),
    );
    if (published == true && mounted) await _loadReplies();
  }

  List<AppViewTimelineItem> get _visibleReplies {
    final visible = _replies.where(
      (r) => !widget.service.isAuthorBlocked(r.authorDid),
    );
    if (!_verifiedHumansOnly) return visible.toList();
    return visible
        .where(
          (r) =>
              V3TrustTier.fromReputationTier(r.authorReputationTier).level >= 2,
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final replies = _visibleReplies
        .where(
          (r) =>
              r.entityId != widget.thread.entityId &&
              const ['post', 'comment'].contains(r.entityType),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(v3ContentLabel(context, widget.thread.entityType)),
      ),
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: RefreshIndicator(
            onRefresh: _loadReplies,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: [
                V3PostCard(
                  item: _root ?? widget.thread,
                  service: widget.service,
                  onReply: _canReply ? _focusReply : null,
                  expanded: true,
                ),
                if (_pilot != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        if (_pilot?['companions'] == true &&
                            widget.thread.entityType == 'thread')
                          TextButton.icon(
                            icon: const Icon(Icons.group_outlined),
                            label: const Text('公開找伴'),
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => CompanionsScreen(
                                  service: widget.service,
                                  board: _pilot!['id'] as String,
                                  post: widget.thread.entityId,
                                ),
                              ),
                            ),
                          ),
                        if (_pilot?['taste'] == true &&
                            widget.thread.entityType == 'thread')
                          TextButton.icon(
                            label: const Text('找口味相近的人'),
                            icon: const Icon(Icons.interests_outlined),
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => TasteScreen(
                                  domains:
                                      (_pilot!['taste_domains'] as List?)
                                          ?.cast<String>() ??
                                      const ['food', 'film'],
                                  service: widget.service,
                                  board: _pilot!['id'] as String,
                                  post: widget.thread.entityId,
                                ),
                              ),
                            ),
                          ),
                        if (_pilot?['consensus'] == true)
                          ConsensusEntry(
                            showLabel: true,
                            service: widget.service,
                            board: _pilot!['id'] as String,
                            source: widget.thread.entityId,
                          ),
                      ],
                    ),
                  ),
                if (_canReply)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 16, 22, 8),
                    child: V3ReplyComposer(
                      key: ValueKey(
                        'reply:${widget.thread.entityId}:${widget.service.account?.did}',
                      ),
                      service: widget.service,
                      target: widget.thread,
                      inline: true,
                      focusNode: _replyFocus,
                      onPublished: _loadReplies,
                    ),
                  ),
                const Divider(indent: 22, endIndent: 22),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 12,
                  ),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 16,
                    runSpacing: 8,
                    children: [
                      Text(
                        context.uiCopy(zh: '討論', en: 'Conversation'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      V3VerifiedFilter(
                        key: const Key('v3_thread_verified_humans_only'),
                        selected: _verifiedHumansOnly,
                        onSelected: (value) {
                          setState(() => _verifiedHumansOnly = value);
                          _loadReplies();
                        },
                      ),
                    ],
                  ),
                ),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_loadFailed)
                  V3EmptyState(
                    title: context.uiCopy(
                      zh: '無法載入回覆',
                      en: 'Could not load replies',
                    ),
                    message: context.uiCopy(
                      zh: '請檢查連線後重試。',
                      en: 'Check your connection and retry.',
                    ),
                    action: TextButton(
                      onPressed: _loadReplies,
                      child: Text(context.uiCopy(zh: '重試', en: 'Retry')),
                    ),
                  )
                else if (replies.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      context.uiCopy(
                        zh: '還沒有符合條件的回覆。',
                        en: 'No replies match this view yet.',
                      ),
                    ),
                  )
                else
                  for (final reply in replies) ...[
                    V3PostCard(
                      item: reply,
                      onReply: () => _replyTo(reply),
                      service: widget.service,
                      expanded: true,
                    ),
                    const Divider(indent: 22, endIndent: 22),
                  ],
                if (_hasMore)
                  TextButton(
                    onPressed: _loadingMore ? null : _loadMoreReplies,
                    child: Text(
                      context.uiCopy(zh: '載入更多回覆', en: 'Load more replies'),
                    ),
                  ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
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
                      tooltip: context.uiCopy(
                        zh: '關閉治理日誌',
                        en: 'Close audit log',
                      ),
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
                      return Center(
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            context.uiCopy(
                              zh: '暫時無法載入治理日誌，請檢查連線後重新開啟。',
                              en: 'Couldn’t load the audit log. Check your connection and reopen it.',
                            ),
                          ),
                        ),
                      );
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

final _oauthButtonStyle = OutlinedButton.styleFrom(
  backgroundColor: Colors.white,
  foregroundColor: const Color(0xff1f1f1f),
  side: const BorderSide(color: Color(0xff747775)),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
  minimumSize: const Size(0, 40),
  padding: const EdgeInsets.symmetric(horizontal: 12),
  textStyle: const TextStyle(
    fontFamily: 'Google Sans',
    fontWeight: FontWeight.w500,
    fontSize: 14,
  ),
);

String v3VerificationErrorMessage(BuildContext context, Object error) {
  final code = error is V3RelayException ? error.error : '';
  return switch (code) {
    'nullifier_already_bound' => context.uiCopy(
      zh: '此服務商帳號或已驗證 email 已綁定另一個 Elix 帳號，請使用原帳號。',
      en: 'This provider account or verified email is already bound to another Elix account. Use that account.',
    ),
    'oauth_email_not_verified' => context.uiCopy(
      zh: '請先在服務商驗證電子郵件，再重新嘗試。',
      en: 'Verify your email with the provider, then try again.',
    ),
    'oauth_authorization_cancelled' => context.uiCopy(
      zh: '已取消授權，可重新開始驗證。',
      en: 'Authorization cancelled. You can try again.',
    ),
    'oauth_state_mismatch' ||
    'oauth_state_invalid' ||
    'oauth_state_expired' => context.uiCopy(
      zh: '驗證已失效，請在目前帳號重新開始。',
      en: 'Verification expired. Start again from your current account.',
    ),
    'oauth_account_too_new' => context.uiCopy(
      zh: '此服務商帳號尚未符合帳號年齡要求。',
      en: 'This provider account does not yet meet the required account age.',
    ),
    _ => context.uiCopy(
      zh: '無法完成驗證，請稍後重新嘗試。',
      en: 'Verification could not complete. Please try again.',
    ),
  };
}

class _VerificationControllerScope extends StatefulWidget {
  const _VerificationControllerScope({
    required this.controllers,
    required this.child,
  });
  final List<TextEditingController> controllers;
  final Widget child;
  @override
  State<_VerificationControllerScope> createState() =>
      _VerificationControllerScopeState();
}

class _VerificationControllerScopeState
    extends State<_VerificationControllerScope> {
  @override
  void dispose() {
    for (final controller in widget.controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
