import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../l10n/v3_report_copy.dart';
import '../services/v3_report_categories.dart';
import '../services/forum_host_client.dart';
import '../services/safety_actions.dart';

/// The reporter's chosen reason (+ optional note, required for `other`).
class ReportDraft {
  final String reasonCode;
  final String? note;
  final String? sourceUrl;
  final List<String>? signals;

  const ReportDraft({
    required this.reasonCode,
    this.note,
    this.sourceUrl,
    this.signals,
  });
}

/// Reason picker for reporting a post or thread to its Forum Host.
/// Returns null when cancelled.
Future<ReportDraft?> showReportDialog(
  BuildContext context, {
  bool blockUser = false,
  bool hostedAccount = false,
  bool profile = false,
  ReportDraft? initial,
  String? serverError,
}) {
  return showDialog<ReportDraft>(
    context: context,
    builder: (context) => _ReportDialog(
      blockUser: blockUser,
      hostedAccount: hostedAccount,
      profile: profile,
      initial: initial,
      serverError: serverError,
    ),
  );
}

/// Sends a signed legacy report. Rejected details reopen the dialog with the
/// previous input and an inline error, so the user can correct and retry.
Future<T> sendLegacyReport<T>(
  BuildContext context,
  ReportDraft initial,
  Future<T> Function(ReportDraft draft) send, {
  bool blockUser = false,
  bool profile = false,
}) async {
  var draft = initial;
  while (true) {
    try {
      return await send(draft);
    } catch (error) {
      String? code;
      if (error is SafetyReportException) {
        code = error.detailsError;
      } else if (error is ForumHostException && error.statusCode == 422) {
        if (error.error == 'invalid_source_url' ||
            error.error == 'invalid_signals') {
          code = error.error;
        }
      }
      if (code == null || !context.mounted) rethrow;
      final retry = await showReportDialog(
        context,
        blockUser: blockUser,
        profile: profile,
        initial: draft,
        serverError: code,
      );
      if (retry == null || !context.mounted) rethrow;
      draft = retry;
    }
  }
}

class _ReportDialog extends StatefulWidget {
  const _ReportDialog({
    required this.blockUser,
    required this.hostedAccount,
    required this.profile,
    this.initial,
    this.serverError,
  });

  final bool blockUser;
  final bool hostedAccount;
  final bool profile;
  final ReportDraft? initial;
  final String? serverError;

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  late String _reasonCode =
      widget.initial?.reasonCode ?? V3ReportCategories.spam;
  late final _noteController = TextEditingController(
    text: widget.initial?.note ?? '',
  );
  late final _sourceController = TextEditingController(
    text: widget.initial?.sourceUrl ?? '',
  );
  late final Map<String, Set<String>> _signals = {
    if (widget.initial != null)
      widget.initial!.reasonCode: {...?widget.initial!.signals},
  };
  bool _noteMissing = false;
  String? _sourceError;
  String? _signalsError;

  @override
  void dispose() {
    _noteController.dispose();
    _sourceController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.serverError == 'invalid_source_url') _sourceError = 'server';
    if (widget.serverError == 'invalid_signals') _signalsError = 'server';
  }

  String _reasonLabel(BuildContext context, String code) {
    return switch (code) {
      'spam' => context.uiCopy(zh: '垃圾訊息', en: 'Spam'),
      'harassment' => context.uiCopy(zh: '騷擾或攻擊', en: 'Harassment'),
      'illegal_content' => context.uiCopy(zh: '不法內容', en: 'Illegal content'),
      'off_topic' => context.uiCopy(zh: '離題', en: 'Off topic'),
      'impersonation' => context.uiCopy(zh: '冒充他人', en: 'Impersonation'),
      V3ReportCategories.suspectedMisinformation ||
      V3ReportCategories.suspectedAutomatedAccount =>
        v3ReportReasonLabel(context.l10n, code),
      _ => context.uiCopy(zh: '其他（請說明）', en: 'Other (explain)'),
    };
  }

  void _submit() {
    final note = _noteController.text.trim();
    final missing = _reasonCode == 'other' && note.isEmpty;
    final source = _reasonCode == V3ReportCategories.suspectedMisinformation
        ? _sourceController.text.trim()
        : '';
    final badSource = !V3ReportCategories.validSource(source);
    final signals = (_signals[_reasonCode] ?? <String>{}).toList();
    final badSignals = signals.any(
      (signal) => !V3ReportCategories.signalsFor(_reasonCode).contains(signal),
    );
    if (missing || badSource || badSignals) {
      setState(() {
        _noteMissing = missing;
        _sourceError = badSource ? 'client' : null;
        _signalsError = badSignals ? 'client' : null;
      });
      return;
    }
    final fields = V3ReportCategories.detailFields(
      _reasonCode,
      sourceUrl: source,
      signals: signals,
    );
    Navigator.pop(
      context,
      ReportDraft(
        reasonCode: _reasonCode,
        note: note.isEmpty ? null : note,
        sourceUrl: fields['source_url'] as String?,
        signals: fields['signals'] as List<String>?,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.blockUser
            ? context.uiCopy(zh: '封鎖並檢舉使用者', en: 'Block and report user')
            : context.uiCopy(zh: '檢舉內容', en: 'Report content'),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.hostedAccount
                  ? context.uiCopy(
                      zh: widget.blockUser
                          ? '封鎖後，對方內容會立即從這台裝置的動態與討論中隱藏。你的帳號、內容參照、理由與說明會傳送給管理者；離線時保留待送，連線後重試。可在「安全與封鎖」解除封鎖。'
                          : '你的帳號、內容參照、理由與說明會傳送給管理者審查。離線時保留待送，連線後重試。',
                      en: widget.blockUser
                          ? 'Blocking immediately hides this author from feeds and conversations on this device. Your account, content reference, reason and note are sent to the operator. Offline reports are queued for retry. Unblock in Safety and blocked users.'
                          : 'Your account, content reference, reason and note are sent to the operator for review. Offline reports are queued for retry.',
                    )
                  : widget.blockUser
                  ? context.uiCopy(
                      zh: '封鎖後，這位使用者的內容會立即從你的畫面移除；事件與理由會以你的身分簽章通知管理者。',
                      en: 'The user’s content will disappear immediately. The event and reason are signed with your identity and sent to the operator.',
                    )
                  : context.uiCopy(
                      zh: '檢舉會以你的身分簽章送交管理者處理。',
                      en: 'The report is signed with your identity and sent to the operator for review.',
                    ),
              style: const TextStyle(fontSize: 12.5, height: 1.5),
            ),
            const SizedBox(height: 8),
            RadioGroup<String>(
              groupValue: _reasonCode,
              onChanged: (value) {
                if (value != null) {
                  setState(() {
                    _reasonCode = value;
                    _noteMissing = false;
                    _sourceError = null;
                    _signalsError = null;
                  });
                }
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final code in ReportContentIntent.reasonCodes)
                    if (!widget.profile ||
                        V3ReportCategories.accountOrdered.contains(code))
                    RadioListTile<String>(
                      key: Key('report_reason_$code'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(_reasonLabel(context, code)),
                      subtitle: V3ReportCategories.isNew(code)
                          ? Text(
                              code == V3ReportCategories.suspectedMisinformation
                                  ? context.l10n.v3rCatMisinfoDesc
                                  : widget.profile
                                  ? context.l10n.v3rAiProfile
                                  : context.l10n.v3rCatAiDesc,
                            )
                          : null,
                      value: code,
                    ),
                ],
              ),
            ),
            if (V3ReportCategories.isNew(_reasonCode)) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final signal in V3ReportCategories.signalsFor(
                    _reasonCode,
                  ))
                    FilterChip(
                      key: Key('v3_report_signal_$signal'),
                      label: Text(v3ReportSignalLabel(context.l10n, signal)),
                      selected: (_signals[_reasonCode] ?? <String>{}).contains(
                        signal,
                      ),
                      onSelected: (selected) {
                        setState(() {
                          _signalsError = null;
                          final set = _signals.putIfAbsent(
                            _reasonCode,
                            () => <String>{},
                          );
                          if (selected) {
                            set.add(signal);
                          } else {
                            set.remove(signal);
                          }
                        });
                      },
                    ),
                ],
              ),
              if (_signalsError != null)
                Padding(
                  key: const Key('v3_report_signals_error'),
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    v3ReportSignalsError(context.l10n),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 12),
            ],
            if (_reasonCode == V3ReportCategories.suspectedMisinformation) ...[
              TextField(
                key: const Key('v3_report_source'),
                controller: _sourceController,
                keyboardType: TextInputType.url,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: context.l10n.v3rMisinfoUrl,
                  hintText: 'https://',
                  errorMaxLines: 4,
                  errorText: _sourceError == null
                      ? null
                      : v3ReportSourceError(
                          context.l10n,
                          server: _sourceError == 'server',
                        ),
                ),
                onChanged: (_) {
                  if (_sourceError != null) setState(() => _sourceError = null);
                },
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              key: const Key('report_note_field'),
              controller: _noteController,
              maxLines: 2,
              maxLength: 2000,
              decoration: InputDecoration(
                labelText: context.uiCopy(zh: '補充說明', en: 'Note'),
                errorText: _noteMissing
                    ? context.uiCopy(
                        zh: '選擇「其他」時請填寫說明',
                        en: 'A note is required for "Other"',
                      )
                    : null,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.uiCopy(zh: '取消', en: 'Cancel')),
        ),
        FilledButton(
          key: Key(
            widget.blockUser
                ? 'block_and_report_submit_button'
                : 'report_submit_button',
          ),
          onPressed: _submit,
          child: Text(
            widget.blockUser
                ? context.uiCopy(zh: '封鎖並送出', en: 'Block and submit')
                : context.uiCopy(zh: '送出檢舉', en: 'Submit report'),
          ),
        ),
      ],
    );
  }
}
