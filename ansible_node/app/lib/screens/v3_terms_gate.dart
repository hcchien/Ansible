import 'package:flutter/material.dart';

import '../services/terms_acceptance_store.dart';
import 'terms_acceptance_screen.dart';

/// Always show before auth; existing sessions agree to updated terms before
/// participation. Public reading remains available when the user cancels.
Future<bool> ensureV3Terms(
  BuildContext context, {
  bool beforeAuth = false,
}) async {
  const store = TermsAcceptanceStore();
  if (!beforeAuth && await store.hasAcceptedCurrent()) return context.mounted;
  if (!context.mounted) return false;
  return await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (context) => TermsAcceptanceScreen(
            store: store,
            onAccepted: () => Navigator.pop(context, true),
          ),
        ),
      ) ==
      true;
}
