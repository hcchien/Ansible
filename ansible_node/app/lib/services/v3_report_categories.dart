import 'package:flutter/widgets.dart' show StringCharacters;

/// V3 report category wire values.
/// Contract: docs/protocol/report-reasons-api.md (B1, B1c).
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
    if (source.characters.length > maxSourceLength ||
        source.contains(String.fromCharCode(92)) ||
        source.codeUnits.any((c) => c < 32 || c == 127) ||
        RegExp(r'\s').hasMatch(source) ||
        !RegExp(r'^https?://[^/?#]', caseSensitive: false).hasMatch(source)) {
      return false;
    }
    final uri = Uri.tryParse(source);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  /// Returns only the optional wire fields accepted for [reason].
  static Map<String, dynamic> detailFields(
    String reason, {
    String? sourceUrl,
    List<String>? signals,
  }) {
    final source = reason == suspectedMisinformation
        ? (sourceUrl ?? '').trim()
        : '';
    if (!validSource(source)) {
      throw const V3ReportDetailsException('invalid_source_url');
    }
    final selected = signals ?? const <String>[];
    final allowed = signalsFor(reason);
    if (selected.any((signal) => !allowed.contains(signal))) {
      throw const V3ReportDetailsException('invalid_signals');
    }
    return {
      if (source.isNotEmpty) 'source_url': source,
      if (selected.isNotEmpty)
        'signals': [
          for (final signal in allowed)
            if (selected.contains(signal)) signal,
        ],
    };
  }

  /// Validates either a V3 report or the signed legacy report object.
  /// Older queued reports omit both fields and are returned unchanged.
  static Map<String, dynamic> validateQueued(Map<String, dynamic> report) {
    if (!report.containsKey('source_url') && !report.containsKey('signals')) {
      return report;
    }
    final reason = report['reason_code']?.toString() ?? '';
    final source = report['source_url'];
    final signals = report['signals'];
    if (source != null && source is! String) {
      throw const V3ReportDetailsException('invalid_source_url');
    }
    if (signals != null &&
        (signals is! List || signals.any((s) => s is! String))) {
      throw const V3ReportDetailsException('invalid_signals');
    }
    final fields = detailFields(
      reason,
      sourceUrl: source as String?,
      signals: signals == null ? null : List<String>.from(signals as List),
    );
    return {
      for (final entry in report.entries)
        if (entry.key != 'source_url' && entry.key != 'signals')
          entry.key: entry.value,
      ...fields,
    };
  }
}

class V3ReportDetailsException implements Exception {
  const V3ReportDetailsException(this.code);
  final String code;

  @override
  String toString() => 'V3ReportDetailsException($code)';
}

/// The user's free text and the separate fields used to restore a report.
class V3ReportDetails {
  const V3ReportDetails({
    required this.text,
    this.signals = const [],
    this.source = '',
  });

  final String text;
  final List<String> signals;
  final String source;

  Map<String, dynamic> fields(String reason) => V3ReportCategories.detailFields(
    reason,
    sourceUrl: source,
    signals: signals,
  );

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
