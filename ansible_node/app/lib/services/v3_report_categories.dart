import 'package:flutter/widgets.dart' show StringCharacters;

/// V3 report category wire values.
/// Contract: docs/protocol/report-reasons-api.md (B1).
/// Display order: UX U3.
abstract final class V3ReportCategories {
  static const spam = 'spam';
  static const harassment = 'harassment';
  static const illegalContent = 'illegal_content';
  static const offTopic = 'off_topic';
  static const impersonation = 'impersonation';
  static const suspectedMisinformation = 'suspected_misinformation';
  static const suspectedAutomatedAccount = 'suspected_automated_or_ai_account';
  static const other = 'other';

  static const ordered = <String>[
    suspectedMisinformation,
    suspectedAutomatedAccount,
    harassment,
    impersonation,
    spam,
    illegalContent,
    offTopic,
    other,
  ];

  static const accountOrdered = <String>[
    suspectedAutomatedAccount,
    impersonation,
    harassment,
    spam,
    illegalContent,
    other,
  ];

  static const maxNoteLength = 2000;
  static const newCategoryNoteLength = 300;

  static List<String> forTarget(
    String? entityType, {
    bool accountReport = false,
  }) => entityType == 'profile' || accountReport ? accountOrdered : ordered;

  static bool isNew(String code) =>
      code == suspectedMisinformation || code == suspectedAutomatedAccount;

  static bool isValid(String code) => ordered.contains(code);

  static String? validate(
    String code,
    String? note, {
    String? entityType,
    bool accountReport = false,
  }) {
    if (!forTarget(entityType, accountReport: accountReport).contains(code)) {
      return 'invalid_reason_code';
    }
    if (code == other && (note == null || note.trim().isEmpty)) {
      return 'note_required';
    }
    if (note != null && note.characters.length > maxNoteLength) {
      return 'note_too_long';
    }
    return null;
  }

  static const maxSourceLength = 2048;

  static const misinformationSignals = <String>[
    'inaccurate',
    'outdated',
    'misleading',
    'unsourced',
  ];
  static const automatedSignals = <String>[
    'high_frequency',
    'repeated_content',
    'irrelevant_replies',
    'similar_across_accounts',
    'external_link_flood',
    'appears_automated',
  ];

  static List<String> signalsFor(String code) => switch (code) {
    suspectedMisinformation => misinformationSignals,
    suspectedAutomatedAccount => automatedSignals,
    _ => const <String>[],
  };

  static bool validSource(String value) {
    final source = value.trim();
    if (source.isEmpty) return true;
    if (source.length > maxSourceLength ||
        RegExp(r'\s').hasMatch(source) ||
        !RegExp(r'^https?://', caseSensitive: false).hasMatch(source)) {
      return false;
    }
    final uri = Uri.tryParse(source);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }
}

/// Stable labels make queued reports readable to reviewers and preserve
/// separate fields for restoring an edited report.
class V3ReportDetails {
  const V3ReportDetails({
    required this.text,
    this.signals = const [],
    this.source = '',
  });

  final String text;
  final List<String> signals;
  final String source;

  static const signalText = <String, String>{
    'inaccurate': 'Does not match the facts',
    'outdated': 'Outdated information',
    'misleading': 'Out of context or misleading',
    'unsourced': 'Lacks supporting sources',
    'high_frequency': 'Lots of posts in a short time',
    'repeated_content': 'Repeated content',
    'irrelevant_replies': 'Irrelevant replies',
    'similar_across_accounts': 'Similar content across multiple accounts',
    'external_link_flood': 'Frequent links to external sites',
    'appears_automated':
        'Claims to be human but seems to post automatically',
  };

  String encode(String reason) {
    final body = text.trim();
    if (!V3ReportCategories.isNew(reason)) return body;
    final selected = V3ReportCategories.signalsFor(
      reason,
    ).where(signals.contains).toList();
    final url = reason == V3ReportCategories.suspectedMisinformation
        ? source.trim()
        : '';
    if (selected.isEmpty && url.isEmpty) return body;
    final nl = String.fromCharCode(10);
    final out = StringBuffer('[Elix report details v1]');
    if (selected.isNotEmpty) {
      out.write(nl);
      out.write('Signals: ');
      for (var i = 0; i < selected.length; i++) {
        if (i > 0) out.write('; ');
        final signal = selected[i];
        out
          ..write(signal)
          ..write(' (')
          ..write(signalText[signal])
          ..write(')');
      }
    }
    if (url.isNotEmpty) {
      out
        ..write(nl)
        ..write('Source: ')
        ..write(url);
    }
    if (body.isNotEmpty) {
      out
        ..write(nl)
        ..write('Details:')
        ..write(nl)
        ..write(body);
    }
    return out.toString();
  }

  Map<String, dynamic> toJson() => {
    'text': text,
    'signals': signals,
    'source': source,
  };

  static V3ReportDetails restore(
    Map<String, dynamic>? json,
    String reason,
    String? note,
  ) {
    if (json == null) return V3ReportDetails(text: note ?? '');
    return V3ReportDetails(
      text: json['text'] is String ? json['text'] as String : (note ?? ''),
      signals: json['signals'] is List
          ? (json['signals'] as List)
                .whereType<String>()
                .where(V3ReportCategories.signalsFor(reason).contains)
                .toList()
          : const [],
      source: json['source'] is String ? json['source'] as String : '',
    );
  }
}
