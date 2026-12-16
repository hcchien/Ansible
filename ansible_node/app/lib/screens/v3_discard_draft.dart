import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';

Future<bool?> confirmDiscardDraft(BuildContext context) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(context.uiCopy(zh: '捨棄這份草稿？', en: 'Discard this draft?')),
    content: Text(
      context.uiCopy(
        zh: '內容只保留在這個撰寫畫面，離開後會清除。',
        en: 'This draft stays only in this composer and will be cleared.',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: Text(context.uiCopy(zh: '繼續撰寫', en: 'Keep writing')),
      ),
      TextButton(
        key: const Key('v3_discard_draft'),
        onPressed: () => Navigator.pop(context, true),
        child: Text(context.uiCopy(zh: '捨棄草稿', en: 'Discard')),
      ),
    ],
  ),
);
