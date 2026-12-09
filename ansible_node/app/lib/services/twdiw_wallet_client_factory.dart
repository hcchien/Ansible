import 'package:ansible_store/ansible_store.dart';

import 'twdiw_oid4vci_client.dart';
import 'twdiw_status_checker.dart';
import 'twdiw_trust_authorizer.dart';

TwdiwOid4vciClient createProductionTwdiwWalletClient(
  WalletRepository walletRepository,
) {
  TwdiwProductionIssuerAuthorizer authorizer() =>
      TwdiwProductionIssuerAuthorizer();
  return TwdiwOid4vciClient(
    walletRepository: walletRepository,
    authorizer: authorizer(),
    authorizerFactory: authorizer,
    statusChecker: TwdiwOnlineStatusChecker(
      keyResolver: const TwdiwNoTrustedStatusKeys(),
    ),
  );
}
