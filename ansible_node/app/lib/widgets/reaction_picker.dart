import 'package:ansible_store/ansible_store.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';

class ReactionPickerResult {
  const ReactionPickerResult.select(this.type) : remove = false;

  const ReactionPickerResult.remove() : type = null, remove = true;

  final ReactionType? type;
  final bool remove;
}

const _reactionEmoji = {
  ReactionType.thumbsUp: '👍',
  ReactionType.happy: '😄',
  ReactionType.sad: '😢',
  ReactionType.angry: '😠',
  ReactionType.heart: '❤️',
};

String reactionEmoji(ReactionType type) => _reactionEmoji[type]!;

/// Shared adaptive picker for every Flutter target (web, mobile, desktop).
Future<ReactionPickerResult?> showReactionPicker(
  BuildContext context, {
  required ReactionType? selected,
}) {
  return showModalBottomSheet<ReactionPickerResult>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final type in ReactionType.values)
              ChoiceChip(
                selectedColor: Theme.of(context).colorScheme.primaryContainer,
                label: ColorFiltered(
                  colorFilter: ColorFilter.mode(
                    type == selected ? Colors.transparent : Colors.grey,
                    BlendMode.saturation,
                  ),
                  child: Text(
                    _reactionEmoji[type]!,
                    style: const TextStyle(fontSize: 24),
                    semanticsLabel: reactionLabel(context, type),
                  ),
                ),
                selected: type == selected,
                onSelected: (_) => Navigator.pop(
                  context,
                  type == selected
                      ? const ReactionPickerResult.remove()
                      : ReactionPickerResult.select(type),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

String reactionLabel(BuildContext context, ReactionType type) => switch (type) {
  ReactionType.thumbsUp => context.uiCopy(zh: '讚', en: 'Like'),
  ReactionType.happy => context.uiCopy(zh: '開心', en: 'Happy'),
  ReactionType.sad => context.uiCopy(zh: '難過', en: 'Sad'),
  ReactionType.angry => context.uiCopy(zh: '生氣', en: 'Angry'),
  ReactionType.heart => context.uiCopy(zh: '愛心', en: 'Love'),
};
