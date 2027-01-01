// Typed view of the B7 dual-cohort consensus snapshot.
enum ConsensusCohort {
  verifiedHuman('verified_human'),
  allAccounts('all_accounts');

  const ConsensusCohort(this.apiName);
  final String apiName;
}

enum ConsensusComparisonMode { compare, verifiedHuman, allAccounts }

enum ConsensusClassification {
  crossGroupAgree('cross_group_agree'),
  crossGroupDisagree('cross_group_disagree'),
  polarized('polarized'),
  overallSplit('overall_split'),
  other('other');

  const ConsensusClassification(this.apiName);
  final String apiName;

  static ConsensusClassification? parse(Object? value) {
    for (final c in values) {
      if (c.apiName == value) return c;
    }
    return null;
  }
}

int? _count(Object? v) => v is int && v >= 0 ? v : null;
int? _threshold(Object? v) => v is int && v > 0 ? v : null;
String? _string(Object? v) => v is String ? v : null;
List<String> _strings(Object? v) =>
    v is List ? List.unmodifiable(v.whereType<String>()) : const [];
double? _ratio(Object? v) {
  if (v is! num) return null;
  final d = v.toDouble();
  return d.isFinite && d >= 0 && d <= 1 ? d : null;
}

class ConsensusCohortItem {
  const ConsensusCohortItem({
    required this.statementId,
    this.classification,
    this.different,
    this.reasonCodes = const [],
    this.agreeRatio,
    this.disagreeRatio,
    this.privacySuppressed = false,
  });

  factory ConsensusCohortItem.fromJson(Map json) {
    final reasons = _strings(json['reason_codes']);
    final suppressed =
        reasons.contains('privacy_suppressed') ||
        json['privacy_suppressed'] == true ||
        json['status'] == 'privacy_suppressed';
    final insufficient = reasons.contains('insufficient_n');
    final hidden = insufficient;
    return ConsensusCohortItem(
      statementId: json['statement_id'] as String,
      classification: hidden
          ? null
          : ConsensusClassification.parse(json['classification']),
      different: suppressed || hidden
          ? null
          : json['different'] is bool
          ? json['different'] as bool
          : null,
      reasonCodes: reasons,
      // B7 ratios are the only source of percentages here.
      agreeRatio: suppressed || hidden ? null : _ratio(json['agree_ratio']),
      disagreeRatio: suppressed || hidden
          ? null
          : _ratio(json['disagree_ratio']),
      privacySuppressed: suppressed,
    );
  }

  final String statementId;
  final ConsensusClassification? classification;
  final bool? different;
  final List<String> reasonCodes;
  final double? agreeRatio, disagreeRatio;
  final bool privacySuppressed;

  bool get comparable =>
      !privacySuppressed &&
      classification != null &&
      agreeRatio != null &&
      disagreeRatio != null;
}

sealed class ConsensusCohortReport {
  const ConsensusCohortReport();

  factory ConsensusCohortReport.parse(Object? raw, ConsensusCohort expected) {
    if (raw is! Map) return const ConsensusMissingCohort();
    final status = raw['status'];
    if (status == 'below_threshold') {
      return ConsensusBelowThreshold(
        participantCount: _count(raw['participant_count']),
        threshold: _threshold(raw['threshold']),
      );
    }
    final cohort = _string(raw['cohort']);
    if (cohort != null && cohort != expected.apiName) {
      return const ConsensusMissingCohort();
    }
    if (status == 'ready') {
      final count = _count(raw['participant_count']);
      final threshold = _threshold(raw['threshold']);
      if (threshold == null) {
        return const ConsensusUnavailableCohort(status: 'invalid');
      }
      if (count == null || count < threshold) {
        return ConsensusBelowThreshold(
          participantCount: count,
          threshold: threshold,
        );
      }
      final items = <String, ConsensusCohortItem>{};
      final rawItems = raw['items'];
      if (rawItems is List) {
        for (final item in rawItems) {
          if (item is Map && item['statement_id'] is String) {
            final parsed = ConsensusCohortItem.fromJson(item);
            items[parsed.statementId] = parsed;
          }
        }
      }
      return ConsensusReadyCohort(
        cohort: cohort ?? expected.apiName,
        participantCount: count,
        threshold: threshold,
        mode: _string(raw['mode']),
        algorithmVersion: _string(raw['algorithm_version']),
        asOf: _string(raw['as_of']),
        reasonCodes: _strings(raw['reason_codes']),
        items: Map.unmodifiable(items),
      );
    }
    return ConsensusUnavailableCohort(
      status: status is String ? status : 'unavailable',
      cohort: cohort,
      reasonCodes: _strings(raw['reason_codes']),
    );
  }
}

final class ConsensusBelowThreshold extends ConsensusCohortReport {
  const ConsensusBelowThreshold({this.participantCount, this.threshold});
  final int? participantCount;
  final int? threshold;
}

final class ConsensusReadyCohort extends ConsensusCohortReport {
  const ConsensusReadyCohort({
    required this.cohort,
    required this.participantCount,
    required this.threshold,
    required this.items,
    this.mode,
    this.algorithmVersion,
    this.asOf,
    this.reasonCodes = const [],
  });

  final String cohort;
  final int participantCount;
  final int threshold;
  final String? mode, algorithmVersion, asOf;
  final List<String> reasonCodes;
  final Map<String, ConsensusCohortItem> items;

  ConsensusCohortItem? item(String id) => items[id];
}

final class ConsensusUnavailableCohort extends ConsensusCohortReport {
  const ConsensusUnavailableCohort({
    required this.status,
    this.cohort,
    this.reasonCodes = const [],
  });
  final String status;
  final String? cohort;
  final List<String> reasonCodes;

  bool get privacySuppressed =>
      status == 'privacy_suppressed' ||
      reasonCodes.contains('privacy_suppressed');
}

final class ConsensusMissingCohort extends ConsensusCohortReport {
  const ConsensusMissingCohort();
}

final class ConsensusSyncingCohort extends ConsensusCohortReport {
  const ConsensusSyncingCohort();
}

class DualCohortReports {
  const DualCohortReports({
    required this.verifiedHuman,
    required this.allAccounts,
    this.snapshotsMismatch = false,
    this.comparisonBlocked = false,
  });

  /// Null only when the server did not send the B7 field (legacy server).
  static DualCohortReports? fromTopic(Map topic) {
    if (!topic.containsKey('reports')) return null;
    final raw = topic['reports'];
    if (raw is! Map) {
      return const DualCohortReports(
        verifiedHuman: ConsensusMissingCohort(),
        allAccounts: ConsensusMissingCohort(),
      );
    }
    final v = ConsensusCohortReport.parse(
      raw['verified_human'],
      ConsensusCohort.verifiedHuman,
    );
    final a = ConsensusCohortReport.parse(
      raw['all_accounts'],
      ConsensusCohort.allAccounts,
    );
    final mismatch =
        v is ConsensusReadyCohort &&
        a is ConsensusReadyCohort &&
        ((v.asOf != null &&
                a.asOf != null &&
                _differentTime(v.asOf!, a.asOf!)) ||
            (v.algorithmVersion != null &&
                a.algorithmVersion != null &&
                v.algorithmVersion != a.algorithmVersion));
    final legacy = topic['report'];
    final blocked =
        (legacy is Map &&
            const ['under_review', 'recomputing'].contains(legacy['status'])) ||
        _private(raw['verified_human']) ||
        _private(raw['all_accounts']);
    if (mismatch) {
      return DualCohortReports(
        verifiedHuman: v,
        allAccounts: const ConsensusSyncingCohort(),
        snapshotsMismatch: true,
        comparisonBlocked: blocked,
      );
    }
    return DualCohortReports(
      verifiedHuman: v,
      allAccounts: a,
      comparisonBlocked: blocked,
    );
  }

  final ConsensusCohortReport verifiedHuman, allAccounts;
  final bool snapshotsMismatch;
  final bool comparisonBlocked;

  ConsensusCohortReport operator [](ConsensusCohort c) =>
      c == ConsensusCohort.verifiedHuman ? verifiedHuman : allAccounts;

  ConsensusCohortItem? item(ConsensusCohort c, String id) {
    final r = this[c];
    return r is ConsensusReadyCohort ? r.item(id) : null;
  }

  // Matches Web W6: both cohorts must publish this item before comparing it.
  bool differs(String id) {
    if (verifiedHuman is! ConsensusReadyCohort ||
        allAccounts is! ConsensusReadyCohort) {
      return false;
    }
    final v = item(ConsensusCohort.verifiedHuman, id);
    final a = item(ConsensusCohort.allAccounts, id);
    return !snapshotsMismatch &&
        !comparisonBlocked &&
        v != null &&
        a != null &&
        v.comparable &&
        a.comparable &&
        (v.different == true || a.different == true);
  }

  List<ConsensusReadyCohort> get ready => [
    if (verifiedHuman is ConsensusReadyCohort)
      verifiedHuman as ConsensusReadyCohort,
    if (allAccounts is ConsensusReadyCohort)
      allAccounts as ConsensusReadyCohort,
  ];
}

bool _private(Object? value) {
  if (value is! Map) return false;
  final reasons = value['reason_codes'];
  return value['suppressed'] == true ||
      value['privacy_suppressed'] == true ||
      value['privacy_suppression'] == true ||
      value['public'] == false ||
      value['published'] == false ||
      value['is_public'] == false ||
      value['status'] == 'privacy_suppressed' ||
      (reasons is List && reasons.contains('privacy_suppressed'));
}

/// Legacy responses contain one cohort. The server publishes different == true
/// only when both cohorts published that item in the same snapshot.
bool legacyConsensusDiffers(Map topic, Object? report, Object? item) {
  if (topic.containsKey('reports') || report is! Map || item is! Map) {
    return false;
  }
  final current = topic['report'];
  if (current is! Map || current['status'] != 'ready') return false;
  if (report['status'] != 'ready' || _private(current) || _private(report)) {
    return false;
  }
  for (final r in [current, report]) {
    final n = r['participant_count'];
    if (n != null && (n is! int || n <= 0)) return false;
    final threshold = r['threshold'];
    if (threshold != null) {
      if (threshold is! int || threshold <= 0 || n is! int || n < threshold) {
        return false;
      }
    }
  }
  if (_private(item) || item['different'] != true) return false;
  final reasons = item['reason_codes'];
  if (reasons is List && reasons.contains('insufficient_n')) return false;
  if (ConsensusClassification.parse(item['classification']) == null) {
    return false;
  }
  final agree = _count(item['agree']), disagree = _count(item['disagree']);
  if (agree == null || disagree == null || agree + disagree == 0) {
    return false;
  }
  final denominators = item['denominators'];
  if (denominators != null) {
    if (denominators is! List ||
        denominators.length != 2 ||
        denominators.any((d) => d is! int || d <= 0)) {
      return false;
    }
  }
  return true;
}

bool _differentTime(String a, String b) {
  final x = DateTime.tryParse(a), y = DateTime.tryParse(b);
  if (x != null && y != null) return !x.isAtSameMomentAs(y);
  return a != b;
}
