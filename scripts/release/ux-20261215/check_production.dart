import '../../../ansible_node/app/lib/config/app_environment.dart';

void main() {
  if (!AppEnvironment.isProduction ||
      AppEnvironment.showDiscussionPilots ||
      AppEnvironment.defaultRelayBaseUrl != 'https://relay.elix.cool' ||
      AppEnvironment.allowInsecureSigningFallback ||
      AppEnvironment.allowInsecureIdentityFallback ||
      const bool.fromEnvironment('ELIX_CV_PREVIEW')) {
    throw StateError('Unexpected production configuration');
  }
  print('Production Relay and pilot controls verified');
}
