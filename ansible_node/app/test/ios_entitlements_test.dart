import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

Object? _value(XmlElement e) {
  switch (e.name.local) {
    case 'dict':
      final children = e.childElements.toList();
      final result = <String, Object?>{};
      for (var i = 0; i < children.length; i += 2) {
        result[children[i].innerText] = _value(children[i + 1]);
      }
      return result;
    case 'array':
      return e.childElements.map(_value).toList();
    case 'string':
      return e.innerText;
    case 'true':
      return true;
    case 'false':
      return false;
    default:
      return e.innerText;
  }
}

Map<String, Object?> _plist(String path) {
  final doc = XmlDocument.parse(File(path).readAsStringSync());
  return _value(doc.rootElement.childElements.first)! as Map<String, Object?>;
}

void main() {
  final project = File('ios/Runner.xcodeproj/project.pbxproj')
      .readAsStringSync();

  String configuration(String id, String name) {
    final start = project.indexOf('$id /* $name */ = {');
    expect(
      start,
      greaterThanOrEqualTo(0),
      reason: 'Missing $name configuration',
    );
    final lines = project.substring(start).split('\n');
    final end = lines.indexWhere((line) => line == '\t\t};');
    expect(end, greaterThan(0));
    return lines.take(end).join('\n');
  }

  const configurations = {
    'Debug': '97C147061CF9000F007C117D',
    'Release': '97C147071CF9000F007C117D',
    'Profile': '249021D4217E4FDB00AE95B9',
  };

  configurations.forEach((name, id) {
    test('iOS $name uses the expected entitlements and local networking', () {
      final debug = name == 'Debug';
      final config = configuration(id, name);
      final entitlementPath = debug
          ? 'Runner/Runner.entitlements'
          : 'Runner/RunnerRelease.entitlements';

      expect(config, contains('CODE_SIGN_ENTITLEMENTS = $entitlementPath;'));
      expect(config, contains('INFOPLIST_FILE = Runner/Info.plist;'));
      expect(
        config,
        contains('ELIX_ALLOWS_LOCAL_NETWORKING = ${debug ? 'true' : 'false'};'),
      );

      final entitlements = _plist('ios/$entitlementPath');
      final environment = debug ? 'development' : 'production';
      expect(
        entitlements['com.apple.developer.devicecheck.appattest-environment'],
        environment,
      );
      expect(entitlements['aps-environment'], environment);
      expect(entitlements['com.apple.developer.nfc.readersession.formats'], [
        'TAG',
      ]);

      final domains =
          entitlements['com.apple.developer.associated-domains']! as List;
      if (debug) {
        // Development-only domains remain available for local Debug testing.
        expect(
          domains,
          unorderedEquals([
            'applinks:relay-dev.elix.cool',
            'applinks:relay.elix.cool',
            'applinks:forum.elix.cool',
            'applinks:dev.elix.cool',
            'applinks:elix.cool',
            'webcredentials:dev.elix.cool',
            'webcredentials:elix.cool',
          ]),
        );
      } else {
        expect(
          domains,
          unorderedEquals([
            'applinks:relay.elix.cool',
            'applinks:elix.cool',
            'webcredentials:elix.cool',
          ]),
        );
      }
    });
  });

  test('iOS Info.plist defaults to disabled local HTTP networking', () {
    final info = _plist('ios/Runner/Info.plist');
    final ats = info['NSAppTransportSecurity']! as Map<String, Object?>;
    expect(ats['NSAllowsLocalNetworking'], isFalse);
    expect(ats.containsKey('NSAllowsArbitraryLoads'), isFalse);
    expect(ats.containsKey('NSExceptionDomains'), isFalse);

    expect(
      project,
      contains('E11C0001F000000100000001 /* Configure local networking */,'),
    );
    expect(project, contains('scripts/configure_local_networking.sh'));
    expect(
      File('ios/scripts/configure_local_networking.sh').existsSync(),
      isTrue,
    );
  });

  group('iOS local networking build phase', () {
    late Directory temp;
    late File output;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('elix_ats_test_');
      output = File('${temp.path}/Info.plist');
      File('ios/Runner/Info.plist').copySync(output.path);
    });

    tearDown(() {
      temp.deleteSync(recursive: true);
    });

    ProcessResult run(String config, String value) {
      return Process.runSync(
        '/bin/sh',
        ['ios/scripts/configure_local_networking.sh'],
        environment: {
          'TARGET_BUILD_DIR': temp.path,
          'INFOPLIST_PATH': 'Info.plist',
          'CONFIGURATION': config,
          'ELIX_ALLOWS_LOCAL_NETWORKING': value,
        },
      );
    }

    Object? localNetworking() {
      final ats =
          _plist(output.path)['NSAppTransportSecurity']!
              as Map<String, Object?>;
      return ats['NSAllowsLocalNetworking'];
    }

    for (final config in ['Debug', 'Release', 'Profile']) {
      test('$config writes a Boolean local networking value', () {
        final enabled = config == 'Debug';
        final result = run(config, enabled ? 'true' : 'false');
        expect(result.exitCode, 0, reason: result.stderr.toString());
        expect(localNetworking(), enabled);
      });
    }

    for (final config in ['Release', 'Profile']) {
      test('$config rejects enabling local networking', () {
        expect(run(config, 'true').exitCode, isNot(0));
        expect(localNetworking(), isFalse);
      });
    }

    test('missing setting fails the build', () {
      expect(run('Release', '').exitCode, isNot(0));
    });
  }, skip: Platform.isWindows ? 'Requires a POSIX shell' : false);
}
