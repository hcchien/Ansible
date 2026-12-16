import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/v3_relay_client.dart';
import '../services/v3_thin_client_service.dart';
import '../screens/v3_terms_gate.dart';

/// Public counts with one authenticated, signed reaction per account/target.
class V3ReactionActions extends StatefulWidget {
  const V3ReactionActions({
    super.key,
    required this.item,
    this.service,
    this.onReply,
  });
  final AppViewTimelineItem item;
  final V3ThinClientService? service;
  final VoidCallback? onReply;
  @override
  State<V3ReactionActions> createState() => _V3ReactionActionsState();
}

class _V3ReactionActionsState extends State<V3ReactionActions> {
  static const choices = {
    'thumbsUp': '👍',
    'happy': '😄',
    'sad': '😢',
    'angry': '😠',
  };
  Map<String, dynamic>? _mine;
  late int _count;
  bool _busy = false;
  String? _accountDid;
  String? _menuDid;
  @override
  void initState() {
    super.initState();
    _readItem();
    widget.service?.addListener(_sessionChanged);
  }

  void _sessionChanged() {
    if (!mounted) return;
    setState(() {
      if (_accountDid != widget.service?.account?.did) _readItem();
    });
  }

  @override
  void dispose() {
    widget.service?.removeListener(_sessionChanged);
    super.dispose();
  }

  void _readItem() {
    _accountDid = widget.service?.account?.did;
    _count = widget.item.reactionCount;
    final mine = widget.item.myReaction;
    _mine = mine?['authorDid'] == widget.service?.account?.did ? mine : null;
  }

  @override
  void didUpdateWidget(covariant V3ReactionActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      oldWidget.service?.removeListener(_sessionChanged);
      widget.service?.addListener(_sessionChanged);
      _readItem();
    }
    if (!identical(oldWidget.item, widget.item)) _readItem();
  }

  Future<void> _choose(String type) async {
    final service = widget.service;
    if (!mounted || _busy || service == null) return;
    final did = service.account?.did;
    if (did == null || did != _menuDid) return;
    if (!await ensureV3Terms(context) || !mounted) return;
    if (service.account?.did != did ||
        service.isAuthorBlocked(widget.item.authorDid)) {
      return;
    }
    final next = _mine?['reactionType'] == type ? null : type;
    final previous = _mine;
    setState(() => _busy = true);
    try {
      final receipt = await service.setReaction(
        target: widget.item,
        reactionType: next,
        current: previous,
      );
      if (!receipt.accepted) {
        throw StateError('reaction_not_accepted');
      }
      if (!mounted || service.account?.did != did) return;
      setState(() {
        _count =
            (_count +
                    (previous == null
                        ? 1
                        : next == null
                        ? -1
                        : 0))
                .clamp(0, 1 << 30);
        _mine = next == null
            ? null
            : {
                'id': receipt.entityId,
                'revision': receipt.publicationId,
                'authorDid': did,
                'reactionType': next,
              };
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${context.uiCopy(zh: "無法更新反應，請重試。", en: "Could not update reaction. Please retry.")}${error is V3RelayException ? ' (${error.error})' : ''}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final selected = _mine?['reactionType'];
    final canReact =
        widget.service?.isAuthenticated == true &&
        !_busy &&
        widget.item.engagementLoaded;
    final countLabel = widget.item.engagementLoaded ? '$_count' : '–';
    final replyLabel = widget.item.engagementLoaded
        ? '${widget.item.commentCount}'
        : '–';
    final reactionLabel = context.uiCopy(zh: '反應', en: 'Reactions');
    return Row(
      children: [
        PopupMenuButton<String>(
          key: Key('v3_reaction_${widget.item.entityId}'),
          enabled: canReact,
          tooltip: '$reactionLabel: $countLabel',
          position: PopupMenuPosition.under,
          onOpened: () => _menuDid = widget.service?.account?.did,
          onSelected: _choose,
          itemBuilder: (context) => [
            for (final entry in choices.entries)
              PopupMenuItem<String>(
                value: entry.key,
                child: Semantics(
                  selected: selected == entry.key,
                  label: switch (entry.key) {
                    'thumbsUp' => context.uiCopy(zh: '讚', en: 'Like'),
                    'happy' => context.uiCopy(zh: '開心', en: 'Happy'),
                    'sad' => context.uiCopy(zh: '難過', en: 'Sad'),
                    _ => context.uiCopy(zh: '生氣', en: 'Angry'),
                  },
                  child: Container(
                    width: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected == entry.key
                          ? colors.primaryContainer
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.all(8),
                    child: ColorFiltered(
                      colorFilter: ColorFilter.mode(
                        selected == entry.key
                            ? Colors.transparent
                            : Colors.grey,
                        BlendMode.saturation,
                      ),
                      child: Text(
                        entry.value,
                        style: const TextStyle(fontSize: 22),
                      ),
                    ),
                  ),
                ),
              ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected == null)
                  Icon(
                    Icons.favorite_border,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  )
                else
                  Text(
                    choices[selected] ?? '♡',
                    style: const TextStyle(fontSize: 20),
                  ),
                const SizedBox(width: 6),
                Text(
                  countLabel,
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(left: 6),
                    child: SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 6),
        TextButton(
          key: Key('v3_reply_${widget.item.entityId}'),
          onPressed: widget.onReply,
          style: TextButton.styleFrom(
            minimumSize: const Size(40, 44),
            padding: const EdgeInsets.all(8),
          ),
          child: Semantics(
            label: '${context.uiCopy(zh: "回覆", en: "Reply")}: $replyLabel',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.mode_comment_outlined, size: 20),
                const SizedBox(width: 6),
                Text(replyLabel),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
