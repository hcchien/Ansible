import 'package:ansible_node/services/consensus_source_references.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'source references enrich only listed HTTPS URLs and preserve older links',
    () {
      final result = consensusSourceReferences({
        'source_urls': [
          'https://example.org/story',
          'https://example.com/other',
          'javascript:alert(1)',
        ],
        'source_references': [
          {
            'url': 'https://example.org/story',
            'title': 'Article',
            'publisher': 'News',
            'viewpoint': 'Costs',
          },
          {'url': 'https://not-listed.example/story', 'viewpoint': 'Ignore'},
        ],
      });
      expect(result.length, 2);
      expect(result.first['viewpoint'], 'Costs');
      expect(result.first['title'], 'Article');
      expect(result.last['title'], 'example.com');
      expect(result.last.containsKey('viewpoint'), isFalse);
      expect(consensusSourceReferences({'source_urls': []}), isEmpty);
    },
  );
}
