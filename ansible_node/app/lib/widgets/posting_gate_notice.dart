import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../theme/ansible_design.dart';

class PostingGateNotice extends StatelessWidget {
  const PostingGateNotice({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AnsibleDesign.accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: AnsibleDesign.accent.withValues(alpha: 0.4),
          width: 0.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.verified_outlined,
                size: 18,
                color: AnsibleDesign.accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.uiCopy(
                    zh: '此看板僅限通過真人驗證的成員發文',
                    en: 'Only verified humans can post in this board',
                  ),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AnsibleDesign.ink,
                  ),
                ),
              ),
            ],
          ),
          Text(
            context.uiCopy(
              zh: '進階驗證暫停受理，閱讀不受影響。',
              en: 'New advanced verification is unavailable. You can still read this board.',
            ),
          ),
        ],
      ),
    );
  }
}
