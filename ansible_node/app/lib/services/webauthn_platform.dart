import 'package:passkeys/authenticator.dart';
import 'package:passkeys/types.dart';

abstract class WebAuthnPlatform {
  Future<Map<String, dynamic>> register(Map<String, dynamic> options);
  Future<Map<String, dynamic>> authenticate(Map<String, dynamic> options);
}

class NativeWebAuthnPlatform implements WebAuthnPlatform {
  NativeWebAuthnPlatform({PasskeyAuthenticator? authenticator})
    : _authenticator = authenticator ?? PasskeyAuthenticator();

  final PasskeyAuthenticator _authenticator;

  @override
  Future<Map<String, dynamic>> register(Map<String, dynamic> options) async {
    final result = await _authenticator.register(
      RegisterRequestType.fromJson(options),
    );
    return result.toJson();
  }

  @override
  Future<Map<String, dynamic>> authenticate(
    Map<String, dynamic> options,
  ) async {
    final result = await _authenticator.authenticate(
      AuthenticateRequestType.fromJson(
        options,
        // This is an explicit sign-in, not a silent credential availability
        // probe. Allow the system picker and cross-device authentication.
        preferImmediatelyAvailableCredentials: false,
      ),
    );
    return result.toJson();
  }
}
