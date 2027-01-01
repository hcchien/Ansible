import 'dart:async';

import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MaxLengthEnforcement;

import '../config/app_environment.dart';
import '../l10n/app_l10n.dart';
import '../l10n/v3_report_copy.dart';
import '../services/external_url_launcher.dart';
import '../services/v3_report_categories.dart';
import '../services/v3_safety_state.dart';
import '../services/v3_thin_client_service.dart';
import '../theme/ansible_design.dart';
import '../theme/elix_screen_style.dart';

enum V3ReportResult { done, viewPending }

Future<V3ReportResult?> showV3ReportSheet(
  BuildContext context, {
  required V3ThinClientService service,
  required AppViewTimelineItem item,
  required bool blockUser,
  bool accountReport = false,
  V3PendingReport? restored,
}) {
  final style = ElixScreenStyleData.of(context);
  return showModalBottomSheet<V3ReportResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false,
    constraints: const BoxConstraints(maxWidth: 640),
    backgroundColor: style.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AnsibleDesign.cardRadius),
      ),
    ),
    clipBehavior: Clip.antiAlias,
    builder: (_) => V3ReportSheet(
      service: service,
      item: item,
      blockUser: blockUser,
      accountReport: accountReport || item.entityType == 'profile',
      restored: restored,
    ),
  );
}

class V3ReportSheet extends StatefulWidget {
  const V3ReportSheet({
    super.key,
    required this.service,
    required this.item,
    required this.blockUser,
    this.accountReport = false,
    this.restored,
  });

  final V3ThinClientService service;
  final AppViewTimelineItem item;
  final bool blockUser;
  final bool accountReport;
  final V3PendingReport? restored;

  @override
  State<V3ReportSheet> createState() => _V3ReportSheetState();
}

enum _Step { picker, details, result }

class _V3ReportSheetState extends State<V3ReportSheet> {
  _Step _step = _Step.picker;
  String? _reason;
  final Map<String, TextEditingController> _notes = {};
  final _scroll = ScrollController();
  late final String? _did;
  late final int _generation;
  String get _id =>
      _activeId ??
      V3SafetyState.reportId(
        widget.item.entityType,
        widget.item.entityId,
        widget.blockUser,
        _reason ?? '',
      );
  String? _activeId;
  final Map<String, TextEditingController> _sources = {};
  final Map<String, Set<String>> _signals = {};
  String? _sourceError;
  String? _signalsError;
  final Set<String> _dismissedServerErrors = {};

  V3ReportFailure? get _detailsFailure {
    if (!_saved) return null;
    final failure = _safety.pendingReport(_id)?.failure;
    return failure == V3ReportFailure.invalidSourceUrl ||
            failure == V3ReportFailure.invalidSignals
        ? failure
        : null;
  }

  static V3ReportDetails _restore(V3PendingReport report) {
    if (report.details != null) {
      return V3ReportDetails.restore(
        report.details,
        report.reasonCode,
        report.note,
      );
    }
    return V3ReportDetails(
      text: report.note ?? '',
      source: report.sourceUrl ?? '',
      signals: report.signals
          .where(V3ReportCategories.signalsFor(report.reasonCode).contains)
          .toList(),
    );
  }

  TextEditingController _source(String reason) =>
      _sources.putIfAbsent(reason, TextEditingController.new);
  ScaffoldMessengerState? _messenger;
  bool _busy = false;
  bool _saved = false;
  bool _closing = false;
  bool _accountChanged = false;
  bool _confirming = false;
  String? _validation;
  String? _error;
  V3ReportReceipt? _receipt;
  bool _completed = false;
  Timer? _countdown;

  V3SafetyState get _safety => widget.service.safety;
  bool get _sameAccount =>
      !_accountChanged &&
      _did != null &&
      widget.service.account?.did == _did &&
      _safety.owner == _did &&
      _safety.generation == _generation;

  TextEditingController _controller(String reason) =>
      _notes.putIfAbsent(reason, TextEditingController.new);

  @override
  void initState() {
    super.initState();
    _did = widget.service.account?.did;
    _generation = _safety.generation;
    final restored = widget.restored;
    if (restored != null) {
      _reason = restored.reasonCode;
      _activeId = restored.id;
      final details = _restore(restored);
      _controller(restored.reasonCode).text = details.text;
      _source(restored.reasonCode).text = details.source;
      _signals[restored.reasonCode] = {...details.signals};
      _saved = true;
      _step = _Step.details;
    }
    widget.service.addListener(_serviceChanged);
    _countdown = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _closing || !_sameAccount) return;
      final p = _saved ? _safety.pendingReport(_id) : null;
      if (p?.failure == V3ReportFailure.rateLimited && p?.retryAt != null) {
        setState(() {});
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  void _serviceChanged() {
    if (!mounted) return;
    if (!_sameAccount) {
      _accountChanged = true;
      for (final c in [..._notes.values, ..._sources.values]) {
        c.clear();
      }
      _signals.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) => _finish());
      setState(() {});
      return;
    }
    if (!_closing && _saved && !_completed && !_busy) {
      final receipt = _safety.receipt(_id);
      if (_safety.pendingReport(_id) == null && receipt != null) {
        _receipt = receipt;
        _completed = true;
        _step = _Step.result;
      }
    }
    if (!_closing) setState(() {});
  }

  @override
  void dispose() {
    _countdown?.cancel();
    widget.service.removeListener(_serviceChanged);
    for (final c in [..._notes.values, ..._sources.values]) {
      c.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  void _finish([V3ReportResult? result]) {
    if (!mounted || _closing) return;
    _closing = true;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    if (_confirming) {
      navigator.pop(false);
      _confirming = false;
    }
    if (route == null || route.isCurrent) {
      navigator.pop(result);
    } else if (route.isActive) {
      navigator.removeRoute(route);
    }
  }

  void _select(String code) {
    if (_busy || _saved) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _reason = code;
      _sourceError = null;
      _signalsError = null;
      _step = _Step.details;
      _validation = null;
      _error = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _back() {
    if (_busy || _saved) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _step = _Step.picker;
      _validation = null;
      _error = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _notifyDetached(String text) {
    if (!_sameAccount) return;
    final messenger = _messenger;
    if (messenger != null && messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _submit() async {
    if (_busy || _closing || !_sameAccount || _completed) return;
    final reason = _reason;
    if (reason == null) return;
    final l = context.l10n;
    final note = _controller(reason).text.trim();
    final details = V3ReportDetails(
      text: note,
      signals: (_signals[reason] ?? <String>{}).toList(),
      source: _source(reason).text.trim(),
    );
    final correcting = _detailsFailure != null;
    if (!_saved || correcting) {
      final invalid = V3ReportCategories.validate(
        reason,
        note,
        entityType: widget.item.entityType,
        accountReport: widget.accountReport,
      );
      final signals = details.signals;
      final badSignals = signals.any(
        (signal) => !V3ReportCategories.signalsFor(reason).contains(signal),
      );
      final badSource =
          reason == V3ReportCategories.suspectedMisinformation &&
          !V3ReportCategories.validSource(details.source);
      final limit = V3ReportCategories.isNew(reason)
          ? V3ReportCategories.newCategoryNoteLength
          : V3ReportCategories.maxNoteLength;
      final noteError =
          invalid ?? (note.characters.length > limit ? 'note_too_long' : null);
      if (badSource || badSignals || noteError != null) {
        setState(() {
          _sourceError = badSource ? 'source' : null;
          _signalsError = badSignals ? 'signals' : null;
          _validation = noteError;
        });
        return;
      }
    }
    if (_saved) {
      final p = _safety.pendingReport(_id);
      if (p != null && !p.canRetry(_safety.now)) return;
    }
    // Set synchronously so repeated taps cannot create another submission.
    setState(() {
      _busy = true;
      _error = null;
      _validation = null;
      _sourceError = null;
      _signalsError = null;
      _dismissedServerErrors.clear();
    });
    FocusScope.of(context).unfocus();
    try {
      final bool sent;
      if (_saved && correcting) {
        sent = await _safety.correctRejectedReport(
          _id,
          expectedGeneration: _generation,
          details: details,
        );
      } else if (_saved) {
        sent = await _safety.retryReport(_id, expectedGeneration: _generation);
      } else {
        final fields = details.fields(reason);
        sent = await _safety.report(
          authorDid: widget.item.authorDid,
          entityType: widget.item.entityType,
          entityId: widget.item.entityId,
          reasonCode: reason,
          note: note.isEmpty ? null : note,
          sourceUrl: fields['source_url'] as String?,
          signals: fields['signals'] as List<String>?,
          block: widget.blockUser,
          accountReport: widget.accountReport,
          details: V3ReportCategories.isNew(reason)
              ? V3ReportDetails(
                  text: note,
                  signals: List<String>.from(
                    fields['signals'] as List? ?? const <String>[],
                  ),
                  source: fields['source_url'] as String? ?? '',
                ).toJson()
              : null,
          preserveExisting: true,
          onSaved: () {
            _saved = true;
            if (mounted && !_closing) setState(() {});
          },
        );
      }
      if (!mounted || _closing) {
        if (_sameAccount) {
          final receipt = _safety.receipt(_id);
          _notifyDetached(
            sent
                ? V3ReportReviewerCopy.detached(
                    l,
                    duplicate: receipt?.duplicate == true,
                  )
                : l.v3rPendingTitle,
          );
        }
        return;
      }
      if (!_sameAccount) {
        setState(() => _busy = false);
        return;
      }
      setState(() {
        _busy = false;
        if (sent) {
          _completed = true;
          _receipt = _safety.receipt(_id);
          _step = _Step.result;
        }
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } on V3PendingReportConflict {
      if (!mounted || _closing) return;
      setState(() {
        _busy = false;
        _error = 'conflict';
      });
    } catch (_) {
      if (!mounted || _closing) {
        _notifyDetached(_saved ? l.v3rPendingTitle : l.v3rErrorSave);
        return;
      }
      setState(() {
        _busy = false;
        if (!_saved || correcting) _error = 'save';
      });
    }
  }

  Future<void> _cancelQueued() async {
    if (_busy || !_saved || !_sameAccount) return;
    setState(() => _busy = true);
    try {
      final pending = _safety.pendingReport(_id);
      await _safety.cancelPending(_id, expectedGeneration: _generation);
      if (!mounted || _closing) return;
      final receipt = _safety.receipt(_id);
      setState(() {
        _busy = false;
        if (pending == null && receipt != null) {
          _completed = true;
          _receipt = receipt;
          _step = _Step.result;
        } else {
          _saved = false;
          _activeId = null;
          _error = null;
          _sourceError = null;
          _signalsError = null;
          _dismissedServerErrors.clear();
          _step = _Step.details;
        }
      });
    } catch (_) {
      if (!mounted || _closing) return;
      setState(() {
        _busy = false;
        _error = 'cancel';
      });
    }
  }

  bool _hasUnsavedCorrections() {
    final reason = _reason;
    if (reason == null || _detailsFailure == null) return false;
    final pending = _safety.pendingReport(_id);
    if (pending == null) return false;
    final saved = _restore(pending);
    return _controller(reason).text.trim() != saved.text.trim() ||
        !setEquals(_signals[reason] ?? <String>{}, saved.signals.toSet()) ||
        _source(reason).text.trim() != saved.source.trim();
  }

  Future<void> _close() async {
    if (_closing || _confirming) return;
    if (_sameAccount && !_completed && _saved && _hasUnsavedCorrections()) {
      if (!_busy) await _confirmDiscard(V3ReportResult.done);
      return;
    }
    if (!_sameAccount || _completed || _saved) {
      _finish(V3ReportResult.done);
      return;
    }
    if (_busy) return;
    final dirty =
        [..._notes.values, ..._sources.values].any(
          (c) => c.text.trim().isNotEmpty,
        ) ||
        _signals.values.any((s) => s.isNotEmpty);
    if (!dirty) {
      _finish();
      return;
    }
    await _confirmDiscard(null);
  }

  Future<void> _confirmDiscard(V3ReportResult? result) async {
    final l = context.l10n;
    _confirming = true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l.v3rDiscardTitle),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l.v3rDiscardKeep),
          ),
          TextButton(
            key: const Key('v3_report_discard'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l.v3rDiscardConfirm),
          ),
        ],
      ),
    );
    _confirming = false;
    if (discard == true && mounted) _finish(result);
  }

  bool get _reply =>
      widget.item.entityType == 'post' || widget.item.entityType == 'comment';

  String get _name {
    final item = widget.item;
    if (item.payload['anonymous'] == true ||
        item.payload['is_anonymous'] == true) {
      return context.l10n.v3rAnonymous;
    }
    final name = item.authorDisplayName?.trim() ?? '';
    if (name.isNotEmpty) return name;
    final handle = item.authorHandle?.trim() ?? '';
    return handle.isNotEmpty ? handle : context.l10n.v3rMember;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final style = ElixScreenStyleData.of(context);
    final media = MediaQuery.of(context);
    final available = media.size.height - media.viewInsets.bottom;
    final title = _step == _Step.picker
        ? (widget.accountReport
              ? l.v3rEntryAccount
              : _reply
              ? l.v3rEntryReply
              : l.v3rEntryPost)
        : _step == _Step.result
        ? (_receipt?.duplicate == true
              ? l.v3rDuplicateTitle
              : l.v3rSuccessTitle)
        : v3ReportReasonLabel(l, _reason ?? '');

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_step == _Step.details && !_saved && !_busy) {
          _back();
        } else {
          _close();
        }
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: available * 0.92),
            child: !_sameAccount
                ? Padding(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(l.v3rAccountChanged),
                        TextButton(
                          onPressed: () => _finish(),
                          child: Text(l.v3rClose),
                        ),
                      ],
                    ),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 8),
                      Center(
                        child: ExcludeSemantics(
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(
                              color: style.rule,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                        child: Row(
                          children: [
                            if (_step == _Step.details && !_saved)
                              IconButton(
                                key: const Key('v3_report_back'),
                                tooltip: l.v3rBack,
                                onPressed: _busy ? null : _back,
                                icon: const Icon(CupertinoIcons.back),
                              )
                            else
                              const SizedBox(width: 14),
                            Expanded(
                              child: Semantics(
                                header: true,
                                child: Text(
                                  title,
                                  style: TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w600,
                                    color: style.foreground,
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              key: const Key('v3_report_close'),
                              tooltip: l.v3rClose,
                              onPressed: _busy && !_saved ? null : _close,
                              icon: const Icon(CupertinoIcons.xmark, size: 20),
                            ),
                          ],
                        ),
                      ),
                      Flexible(
                        child: SingleChildScrollView(
                          key: const Key('v3_report_scroll'),
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _summary(context),
                              const SizedBox(height: 16),
                              if (_step == _Step.picker) ..._picker(context),
                              if (_step == _Step.details) ..._details(context),
                              if (_step == _Step.result) ..._result(context),
                            ],
                          ),
                        ),
                      ),
                      if (_step != _Step.picker)
                        Container(
                          decoration: BoxDecoration(
                            color: style.surface,
                            border: Border(
                              top: BorderSide(
                                color: style.ruleSoft,
                                width: AnsibleDesign.hairline,
                              ),
                            ),
                          ),
                          constraints: BoxConstraints(
                            maxHeight: available * 0.4,
                          ),
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
                            child: _footer(context),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _summary(BuildContext context) {
    final l = context.l10n;
    final style = ElixScreenStyleData.of(context);
    final item = widget.item;
    final account =
        widget.accountReport ||
        (_step != _Step.picker &&
            _reason == V3ReportCategories.suspectedAutomatedAccount);
    final name = _name;
    final type = item.entityType == 'profile'
        ? l.v3rProfile
        : _reply
        ? l.v3rReply
        : l.v3rPost;
    final parts = <String>[
      if (item.payload['title'] != null) item.payload['title'].toString(),
      (item.payload['content'] ??
              item.payload['body'] ??
              item.payload['text'] ??
              '')
          .toString(),
    ].where((s) => s.trim().isNotEmpty).toList();

    return Container(
      key: const Key('v3_report_summary'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(AnsibleDesign.compactRadius),
        border: Border.all(color: style.ruleSoft),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: CircleAvatar(
              radius: 16,
              backgroundColor: style.accent.withValues(alpha: .12),
              foregroundColor: style.accent,
              child: Text(name.characters.firstOrNull?.toUpperCase() ?? 'E'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  account ? l.v3rAiTarget(name) : '$name · $type',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: style.foreground,
                  ),
                ),
                if (account && item.entityType != 'profile')
                  Text(
                    _reply ? l.v3rAiFromReply : l.v3rAiFromPost,
                    style: TextStyle(fontSize: 12, color: style.muted),
                  ),
                if (!account && parts.isNotEmpty)
                  Text(
                    parts.join('\n'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: style.muted),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _picker(BuildContext context) {
    final l = context.l10n;
    final style = ElixScreenStyleData.of(context);
    final groups = widget.accountReport
        ? <(String, List<String>)>[
            (
              l.v3rGroupAccount,
              V3ReportCategories.accountOrdered.take(4).toList(),
            ),
            (
              l.v3rGroupOther,
              V3ReportCategories.accountOrdered.skip(4).toList(),
            ),
          ]
        : <(String, List<String>)>[
            (l.v3rGroupInfo, V3ReportCategories.ordered.take(2).toList()),
            (
              l.v3rGroupBehavior,
              V3ReportCategories.ordered.skip(2).take(5).toList(),
            ),
            ('', [V3ReportCategories.other]),
          ];
    return [
      if (widget.blockUser)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            [l.v3rEntryBlock, l.v3rEntryBlockHint].join(' · '),
            style: TextStyle(color: style.foreground),
          ),
        ),
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(l.v3rPickerPrompt, style: TextStyle(color: style.muted)),
      ),
      if (widget.accountReport)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            l.v3rProfileMisinfoHint,
            key: const Key('v3_report_profile_hint'),
            style: TextStyle(color: style.muted),
          ),
        ),
      RadioGroup<String>(
        groupValue: _reason,
        onChanged: (value) {
          if (value != null) _select(value);
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final group in groups) ...[
              if (group.$1.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 6),
                  child: Semantics(
                    header: true,
                    child: Text(
                      group.$1,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: style.muted,
                      ),
                    ),
                  ),
                )
              else
                const SizedBox(height: 12),
              Material(
                color: style.surface,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  side: BorderSide(color: style.rule, width: .5),
                  borderRadius: BorderRadius.circular(
                    AnsibleDesign.compactRadius,
                  ),
                ),
                child: Column(
                  children: [
                    for (var i = 0; i < group.$2.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 1,
                          thickness: .5,
                          color: style.ruleSoft,
                          indent: 48,
                        ),
                      _category(context, group.$2[i]),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    ];
  }

  Widget _category(BuildContext context, String code) {
    final l = context.l10n;
    final style = ElixScreenStyleData.of(context);
    final description = switch (code) {
      V3ReportCategories.suspectedMisinformation => l.v3rCatMisinfoDesc,
      V3ReportCategories.suspectedAutomatedAccount =>
        widget.accountReport ? l.v3rAiProfile : l.v3rCatAiDesc,
      _ => null,
    };
    final existing = _safety.pendingReport(
      V3SafetyState.reportId(
        widget.item.entityType,
        widget.item.entityId,
        widget.blockUser,
        code,
      ),
    );
    return RadioListTile<String>(
      key: Key('report_reason_$code'),
      value: code,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      controlAffinity: ListTileControlAffinity.leading,
      activeColor: style.accent,
      selected: _reason == code,
      selectedTileColor: style.accent.withValues(alpha: .10),
      title: Text(
        v3ReportReasonLabel(l, code),
        style: TextStyle(fontSize: 15, color: style.foreground),
      ),
      subtitle: description == null
          ? null
          : Text(
              description,
              style: TextStyle(fontSize: 12.5, color: style.muted),
            ),
      secondary: existing?.reasonCode == code
          ? Icon(
              Icons.schedule,
              color: style.muted,
              semanticLabel: l.v3rPendingTitle,
            )
          : Icon(CupertinoIcons.forward, size: 17, color: style.muted),
    );
  }

  List<Widget> _details(BuildContext context) {
    final l = context.l10n;
    final style = ElixScreenStyleData.of(context);
    final colors = Theme.of(context).colorScheme;
    final reason = _reason!;
    final locked = _busy || (_saved && _detailsFailure == null);
    final pending = _saved ? _safety.pendingReport(_id) : null;
    final limit = V3ReportCategories.isNew(reason)
        ? V3ReportCategories.newCategoryNoteLength
        : V3ReportCategories.maxNoteLength;
    final messages = <String>[];
    if (_error == 'conflict') messages.add(l.v3rConflict);
    if (_error == 'save') messages.add(l.v3rErrorSave);
    if (_error == 'cancel') messages.add(l.v3rCancelFailed);
    if (_saved && !_busy) {
      if (pending == null) {
        messages.add(l.v3rErrorUnknown);
      } else {
        messages.add(
          pending.permanentlyFailed
              ? l.v3rPendingFailed
              : l.v3rPendingTitle,
        );
        if (_detailsFailure == null) {
          messages.add(v3ReportPendingMessage(l, pending));
        }
        if (pending.failure != null &&
            pending.failure != V3ReportFailure.network) {
          messages.add(l.v3rQueuedSaved);
        }
      }
    }

    return [
      if (widget.blockUser)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            _saved
                ? l.v3rBlockDone
                : [l.v3rEntryBlock, l.v3rEntryBlockHint].join(' · '),
            style: TextStyle(color: style.foreground),
          ),
        ),
      if (messages.isNotEmpty) ...[
        Semantics(
          liveRegion: true,
          child: Container(
            key: const Key('v3_report_error'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.errorContainer,
              borderRadius: BorderRadius.circular(AnsibleDesign.compactRadius),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < messages.length; i++)
                  Padding(
                    padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
                    child: Text(
                      messages[i],
                      style: TextStyle(
                        color: colors.onErrorContainer,
                        fontWeight: i == 0 ? FontWeight.w600 : FontWeight.w400,
                        height: 1.4,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_saved || _error == 'conflict')
          TextButton.icon(
            key: const Key('v3_report_view_pending'),
            onPressed: _busy
                ? null
                : () {
                    if (_error == 'conflict' || _hasUnsavedCorrections()) {
                      _confirmDiscard(V3ReportResult.viewPending);
                    } else {
                      _finish(V3ReportResult.viewPending);
                    }
                  },
            icon: const Icon(Icons.outbox_outlined),
            label: Text(l.v3rPendingView),
          ),
        if (pending != null)
          TextButton(
            key: const Key('v3_report_edit_pending'),
            onPressed: _busy || pending.sending ? null : _cancelQueued,
            child: Text(l.v3rEdit),
          ),
        if (pending?.failure == V3ReportFailure.rateLimited)
          TextButton(
            key: const Key('v3_report_support'),
            onPressed: () async {
              final uri = Uri.parse(
                AppEnvironment.forumWebBaseUrl,
              ).resolve('/support');
              try {
                await const UrlLauncherExternalUrlLauncher().open(uri);
              } catch (_) {
                // Support remains available from Safety and blocked users.
              }
            },
            child: Text(l.v3rSupport),
          ),
        const SizedBox(height: 12),
      ],
      if (reason == V3ReportCategories.suspectedMisinformation) ...[
        Text(l.v3rCatMisinfoDesc, style: TextStyle(color: style.foreground)),
        const SizedBox(height: 6),
        Text(
          l.v3rMisinfoOpinion,
          style: TextStyle(fontSize: 13, color: style.muted),
        ),
        const SizedBox(height: 16),
      ],
      if (reason == V3ReportCategories.suspectedAutomatedAccount) ...[
        Text(l.v3rAiHint, style: TextStyle(color: style.foreground)),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            key: const Key('v3_report_switch_impersonation'),
            onPressed: locked
                ? null
                : () => _select(V3ReportCategories.impersonation),
            child: Text(l.v3rAiSwitch),
          ),
        ),
        const SizedBox(height: 8),
      ],
      if (V3ReportCategories.isNew(reason)) ...[
        Text(
          reason == V3ReportCategories.suspectedMisinformation
              ? l.v3rMisinfoQuestion
              : l.v3rAiQuestion,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: style.foreground,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final signal in V3ReportCategories.signalsFor(reason))
              FilterChip(
                key: Key('v3_report_signal_$signal'),
                label: Text(v3ReportSignalLabel(l, signal)),
                selected: (_signals[reason] ?? <String>{}).contains(signal),
                showCheckmark: true,
                materialTapTargetSize: MaterialTapTargetSize.padded,
                selectedColor: style.accent.withValues(alpha: .18),
                onSelected: locked
                    ? null
                    : (selected) {
                        setState(() {
                          _signalsError = null;
                          _dismissedServerErrors.add('signals');
                          final set = _signals.putIfAbsent(
                            reason,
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
        const SizedBox(height: 16),
      ],
      if (V3ReportCategories.isNew(reason) &&
          (_signalsError != null ||
              (pending?.failure == V3ReportFailure.invalidSignals &&
                  !_dismissedServerErrors.contains('signals'))))
        Padding(
          key: const Key('v3_report_signals_error'),
          padding: const EdgeInsets.only(top: 6),
          child: Semantics(
            liveRegion: true,
            child: Text(
              v3ReportSignalsError(l),
              style: TextStyle(color: colors.error),
            ),
          ),
        ),
      if (reason == V3ReportCategories.suspectedMisinformation) ...[
        TextField(
          key: const Key('v3_report_source'),
          controller: _source(reason),
          readOnly: locked,
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: l.v3rMisinfoUrl,
            hintText: 'https://',
            errorText: _sourceError != null
                ? v3ReportSourceError(l)
                : pending?.failure == V3ReportFailure.invalidSourceUrl &&
                      !_dismissedServerErrors.contains('source')
                ? v3ReportSourceError(l, server: true)
                : null,
            errorMaxLines: 4,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(
                AnsibleDesign.compactRadius,
              ),
            ),
          ),
          onChanged: (_) {
            if (_sourceError != null ||
                pending?.failure == V3ReportFailure.invalidSourceUrl) {
              setState(() {
                _sourceError = null;
                _dismissedServerErrors.add('source');
              });
            }
          },
        ),
        const SizedBox(height: 16),
      ],
      TextField(
        key: const Key('report_note_field'),
        controller: _controller(reason),
        readOnly: locked,
        minLines: 3,
        maxLines: 6,
        maxLength: limit,
        // Keep everything the user entered; submission validates the length.
        maxLengthEnforcement: MaxLengthEnforcement.none,
        decoration: InputDecoration(
          labelText: reason == V3ReportCategories.other
              ? l.v3rOtherNote
              : l.v3rNote,
          hintText: reason == V3ReportCategories.suspectedMisinformation
              ? l.v3rMisinfoNotePlaceholder
              : null,
          alignLabelWithHint: true,
          errorMaxLines: 4,
          errorText: switch (_validation) {
            'note_required' => l.v3rOtherError,
            'note_too_long' => limit == 300 ? l.v3rNoteError : l.v3rInvalid,

            null => null,
            'invalid_reason_code' => v3ReportInvalidCategory(l, reason,
                widget.item.entityType),
            _ => l.v3rInvalid,
          },
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AnsibleDesign.compactRadius),
          ),
        ),
        onChanged: (_) {
          if (_validation != null) setState(() => _validation = null);
        },
      ),
      const SizedBox(height: 4),
      Text(
        l.v3rPrivacyInput,
        style: TextStyle(fontSize: 12.5, color: style.muted),
      ),
      const SizedBox(height: 12),
      Text(
        [l.v3rOffline, V3ReportReviewerCopy.before(l)].join(' '),
        key: const Key('v3_report_notice'),
        style: TextStyle(fontSize: 12.5, height: 1.5, color: style.muted),
      ),
    ];
  }

  List<Widget> _result(BuildContext context) {
    final l = context.l10n;
    final style = ElixScreenStyleData.of(context);
    final receipt = _receipt;
    final duplicate = receipt?.duplicate == true;
    final l10n = context.l10n;
    final reason = _reason;
    final details = <String>[];
    if (reason != null) {
      for (final signal in _signals[reason] ?? <String>{}) {
        details.add(v3ReportSignalLabel(l10n, signal));
      }
      if (reason == V3ReportCategories.suspectedMisinformation &&
          _source(reason).text.trim().isNotEmpty) {
        details.add(_source(reason).text.trim());
      }
      final text = _controller(reason).text.trim();
      if (text.isNotEmpty) details.add(text);
    }
    final note = details.join(String.fromCharCode(10));
    return [
      Semantics(
        liveRegion: true,
        child: Column(
          key: Key(duplicate ? 'v3_report_duplicate' : 'v3_report_success'),
          children: [
            Icon(
              duplicate ? Icons.info_outline : Icons.check_circle_outline,
              size: 44,
              color: style.accent,
            ),
            const SizedBox(height: 12),
            Text(
              v3ReportReasonLabel(l, _reason ?? ''),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: style.foreground,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      if (widget.blockUser) ...[
        Text(l.v3rBlockDone, style: TextStyle(color: style.foreground)),
        const SizedBox(height: 12),
      ],
      if (duplicate) ...[
        Text(
          V3ReportReviewerCopy.duplicate(
            l,
            v3ReportReasonLabel(l, _reason ?? ''),
            receipt?.reviewer,
          ),
        ),
        const SizedBox(height: 12),
        Text(V3ReportReviewerCopy.feedback(l)),
        if (note.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(l.v3rDuplicateExtra),
          const SizedBox(height: 6),
          SelectableText(note, key: const Key('v3_report_duplicate_note')),
        ],
      ] else ...[
        Text(
          V3ReportReviewerCopy.success(l, receipt?.reviewer),
          key: const Key('v3_report_success_reviewer'),
        ),
        const SizedBox(height: 12),
        Text(l.v3rSuccessAnonymous),
        const SizedBox(height: 4),
        Text(l.v3rSuccessRecorded),
        const SizedBox(height: 4),
        Text(l.v3rSuccessPublic),
        const SizedBox(height: 12),
        ...[
          for (final line in V3ReportReviewerCopy.completion(
            l,
            _reason ?? '',
            receipt?.reviewer,
          ))
            Text(line, style: TextStyle(color: style.muted)),
        ],
      ],
      if (receipt != null) ...[
        const SizedBox(height: 12),
        Text(
          l.v3rSuccessId(receipt.id.toString()),
          style: TextStyle(color: style.muted),
        ),
      ],
    ];
  }

  Widget _indicator(IconData icon, String text) {
    final style = ElixScreenStyleData.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(child: Icon(icon, size: 14, color: style.muted)),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            style: TextStyle(fontSize: 11.5, color: style.muted),
          ),
        ),
      ],
    );
  }

  Widget _footer(BuildContext context) {
    final l = context.l10n;
    final style = ElixScreenStyleData.of(context);
    final primary = FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(48),
      backgroundColor: style.accent,
      foregroundColor: Theme.of(context).brightness == Brightness.dark
          ? AnsibleDesign.darkPaper
          : AnsibleDesign.paperWhite,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AnsibleDesign.compactRadius),
      ),
    );
    if (_step == _Step.result) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_receipt?.duplicate == true)
            TextButton(
              key: const Key('v3_report_choose_another'),
              onPressed: () {
                setState(() {
                  _completed = false;
                  _saved = false;
                  _activeId = null;
                  _receipt = null;
                  _step = _Step.picker;
                });
              },
              child: Text(l.v3rDuplicateOther),
            ),
          FilledButton(
            key: const Key('v3_report_done'),
            style: primary,
            onPressed: () => _finish(V3ReportResult.done),
            child: Text(l.v3rDone),
          ),
        ],
      );
    }

    final pending = _saved ? _safety.pendingReport(_id) : null;
    final enabled =
        !_busy &&
        (!_saved || (pending != null && pending.canRetry(_safety.now)));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 12,
          runSpacing: 5,
          children: [
            _indicator(Icons.lock_outline, l.v3rBeforePrivate),
            _indicator(Icons.person_outline, V3ReportReviewerCopy.manual(l)),
            _indicator(Icons.check_circle_outline, l.v3rBeforeNoaction),
          ],
        ),
        const SizedBox(height: 10),
        FilledButton(
          key: Key(
            widget.blockUser
                ? 'block_and_report_submit_button'
                : 'report_submit_button',
          ),
          style: primary,
          onPressed: enabled ? _submit : null,
          child: Semantics(
            liveRegion: _busy,
            child: Text(
              _busy
                  ? l.v3rSending
                  : _saved || _error == 'save'
                  ? l.v3rRetry
                  : widget.blockUser
                  ? l.v3rSubmitBlock
                  : l.v3rSubmit,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );
  }
}
