import 'package:ansible_node/services/featured_consensus.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, dynamic> topic(
    String id,
    int created,
    int? count, {
    String status = 'collecting',
    String report = 'ready',
  }) => {
    'id': id,
    'title': id,
    'created': created,
    'status': status,
    'report': {
      'status': report,
      'cohort': 'verified_human',
      'participant_count': count,
    },
  };
  Map<String, dynamic> directory(List<Map<String, dynamic>> topics) => {
    'boards': [
      {'id': 'b', 'topics': topics},
      {
        'id': 'hidden',
        'topics': [topic('hidden', 99, 999)],
      },
    ],
  };
  test('standalone topics do not require a pilot board', () {
    final b = {
      'id': 'elix:public',
      'standalone': true,
      'topics': [topic('new', 2, 40)],
    };
    expect(
      featuredConsensus({
        'boards': [b],
      }, {})?['id'],
      'new',
    );
    b['standalone'] = false;
    expect(
      featuredConsensus({
        'boards': [b],
      }, {}),
      isNull,
    );
  });
  test(
    'featured topic uses published counts, ignores suppressed and closed',
    () {
      final data = directory([
        topic('closed', 100, 999, status: 'published'),
        topic('review', 99, 1000, report: 'under_review'),
        topic('safe', 2, 40),
        topic('popular', 1, 80),
        topic('recent', 9, null, report: 'insufficient'),
      ]);
      expect(featuredConsensus(data, {'b'})?['id'], 'popular');
      expect(
        featuredConsensus(
          directory([topic('a', 1, null), topic('b', 2, null)]),
          {'b'},
        )?['id'],
        'b',
      );
      expect(featuredConsensus(data, {}), isNull);
    },
  );
  test(
    'featured selects next eligible topic or nothing after visible IDs are excluded',
    () {
      final data = directory([
        topic('latest', 3, 99),
        topic('hot', 2, 88),
        topic('next', 1, 77),
      ]);
      expect(
        featuredConsensus(data, {'b'}, excludedIds: {'latest', 'hot'})?['id'],
        'next',
      );
      expect(
        featuredConsensus(data, {'b'}, excludedIds: {'latest', 'hot', 'next'}),
        isNull,
      );
    },
  );
}
