import 'package:shared_preferences/shared_preferences.dart';

import 'dart:async';
import 'dart:convert';

import 'package:ansible_node/screens/v3_thin_client_shell.dart';
import 'package:ansible_node/services/app_view_timeline_client.dart';
import 'package:ansible_node/services/client_integrity_service.dart';
import 'package:ansible_node/services/forum_host_client.dart';
import 'package:ansible_node/services/v3_relay_client.dart';
import 'package:ansible_node/services/v3_session_store.dart';
import 'package:ansible_node/services/v3_thin_client_service.dart';
import 'package:ansible_node/services/webauthn_platform.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:passkeys/authenticator.dart';
import 'package:passkeys/types.dart';

class _Authenticator extends PasskeyAuthenticator {
  AuthenticateRequestType? request;

  @override
  Future<AuthenticateResponseType> authenticate(
    AuthenticateRequestType value,
  ) async {
    request = value;
    return const AuthenticateResponseType(
      id: 'credential',
      rawId: 'credential',
      clientDataJSON: 'client-data',
      authenticatorData: 'auth-data',
      signature: 'signature',
      userHandle: 'user',
    );
  }
}

class _PendingWebAuthn implements WebAuthnPlatform {
  final attempts = <Completer<Map<String, dynamic>>>[];

  @override
  Future<Map<String, dynamic>> authenticate(Map<String, dynamic> options) {
    final attempt = Completer<Map<String, dynamic>>();
    attempts.add(attempt);
    return attempt.future;
  }

  @override
  Future<Map<String, dynamic>> register(Map<String, dynamic> options) =>
      throw StateError('Registration must not run during sign-in');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'explicit native login permits the full system credential picker',
    () async {
      final authenticator = _Authenticator();
      final platform = NativeWebAuthnPlatform(authenticator: authenticator);
      final result = await platform.authenticate({
        'rpId': 'elix.cool',
        'challenge': 'challenge',
        'allowCredentials': [],
        'userVerification': 'required',
      });
      expect(
        authenticator.request!.preferImmediatelyAvailableCredentials,
        isFalse,
      );
      expect(authenticator.request!.canBeSecurityKey, isTrue);
      expect(authenticator.request!.allowCredentials, isNull);
      expect(authenticator.request!.relyingPartyId, 'elix.cool');
      expect(authenticator.request!.userVerification, 'required');
      expect(result['response']['signature'], 'signature');
    },
  );

  for (final host in ['relay.elix.cool', 'relay-dev.elix.cool']) {
    final staging = host == 'relay-dev.elix.cool';
    testWidgets(
      '$host sign-in ignores hidden registration handle and cancellation allows retry',
      (tester) async {
        final loginBodies = <Map<String, dynamic>>[];
        final webAuthn = _PendingWebAuthn();
        final client = MockClient((request) async {
          if (request.url.path == '/api/v3/auth/passkey/login/options') {
            loginBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
            return http.Response(
              jsonEncode({
                'challenge_id': 'login-${loginBodies.length}',
                'publicKey': {
                  'rpId': staging ? 'dev.elix.cool' : 'elix.cool',
                  'challenge': 'challenge',
                  'allowCredentials': [],
                },
              }),
              200,
            );
          }
          expect(
            request.url.path.contains('/verify'),
            isFalse,
            reason: 'An incomplete ceremony must never reach verification/session issuance',
          );
          return http.Response(jsonEncode({'items': [], 'boards': []}), 200);
        });
        final service = V3ThinClientService(
          relayClient: V3RelayClient(baseUrl: 'https://$host', client: client),
          appViewClient: AppViewTimelineClient(
            baseUrl: 'https://$host',
            client: client,
          ),
          forumHostClient: ForumHostClient(
            baseUrl: 'https://$host',
            client: client,
          ),
          integrityService: ClientIntegrityService(),
          sessionStore: V3SessionStore(storage: InMemoryV3Store()),
          webAuthnPlatform: webAuthn,
          clientTypeOverride: 'ios',
        );
        addTearDown(service.dispose);
        await tester.pumpWidget(V3ThinClientApp(service: service));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('v3_signin_button')));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(const Key('accept_terms_checkbox')),
          150,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('accept_terms_checkbox')));
        await tester.pump();
        await tester.scrollUntilVisible(
          find.byKey(const Key('accept_terms_continue')),
          150,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('accept_terms_continue')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('dev.elix.cool'),
          staging ? findsOneWidget : findsNothing,
        );
        await tester.enterText(
          find.byKey(const Key('v3_auth_handle_input')),
          'unrelated_draft',
        );
        await tester.tap(find.byKey(const Key('v3_auth_mode_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('v3_auth_passkey_button')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('dev.elix.cool'),
          staging ? findsOneWidget : findsNothing,
        );
        expect(loginBodies.single['handle'], isNull);
        expect(webAuthn.attempts.length, 1);
        expect(
          tester
              .widget<TextButton>(find.byKey(const Key('v3_auth_mode_button')))
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const Key('v3_auth_passkey_button')),
              )
              .onPressed,
          isNull,
        );
        webAuthn.attempts.single.completeError(PasskeyAuthCancelledException());
        await tester.pumpAndSettle();
        final message = tester
            .widget<Text>(find.byKey(const Key('v3_auth_error')))
            .data!;
        expect(message, isNot(contains('Instance of')));
        expect(message, isNot(contains('Exception')));
        expect(service.isAuthenticated, isFalse);
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const Key('v3_auth_passkey_button')),
              )
              .onPressed,
          isNotNull,
        );
        await tester.tap(find.byKey(const Key('v3_auth_passkey_button')));
        await tester.pumpAndSettle();
        expect(loginBodies.length, 2);
        webAuthn.attempts.last.completeError(NoCredentialsAvailableException());
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(find.byKey(const Key('v3_auth_error'))).data,
          isNot(message),
        );
        expect(service.isAuthenticated, isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
