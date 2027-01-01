import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../l10n/trust_copy.dart';

Map? _map(Object? value) => value is Map ? value : null;

/// Display-only view of a board's independent reading, tier and credential rules.
class V3BoardRequirements {
  V3BoardRequirements(Map<String, dynamic> board) {
    final posting = _map(board['posting_policy']);
    final access = _map(board['access_policy']);
    _access = access;
    _posting = posting;
    final raw = posting?['min_post_tier'];
    if (raw == null || raw == '') {
      level = 0;
    } else {
      Object? normalized = raw;
      if (raw is String && const ['0', '1', '2'].contains(raw)) {
        normalized = int.parse(raw);
      }
      level = knownTrustTier(normalized)?.level;
    }
    final read = _map(access?['read'])?['requirement'];
    readRequirement = read is String ? read : null;
    final post = _map(access?['post'])?['requirement'];
    postRequirement = post is String ? post : null;
    final visibility =
        board['content_visibility'] ?? access?['content_visibility'];
    isPublicRead =
        readRequirement == 'public' &&
        (visibility == null || visibility == 'public');
    known =
        level != null &&
        (posting != null || access != null) &&
        !(postRequirement == 'posting_policy' && posting == null);
  }

  Map? _access;
  Map? _posting;
  int? level;
  String? readRequirement;
  String? postRequirement;
  bool isPublicRead = false;
  bool known = false;

  static bool _isCredential(String? requirement) =>
      requirement != null &&
      !const [
        'public',
        'posting_policy',
        'board_moderator',
      ].contains(requirement);

  bool get moderatorsOnly => postRequirement == 'board_moderator';
  bool get postNeedsCredential => _isCredential(postRequirement);
  bool get readNeedsCredential => _isCredential(readRequirement);

  Map? _credential(String? requirement) {
    final value = _map(_access?['requirements'])?[requirement];
    return _map(value);
  }

  Map? get postCredential => _credential(postRequirement);
  Map? get readCredential => _credential(readRequirement);

  List<String> get attributes {
    final result = <String>[];
    final direct = _posting?['required_attributes'];
    if (direct is List) {
      for (final a in direct) {
        final value = a.toString().trim();
        if (const ['twn_citizen', 'age_18_plus'].contains(value) &&
            !result.contains(value)) {
          result.add(value);
        }
      }
    }
    final legacy = _posting?['required_credentials'];
    final list = legacy is List
        ? legacy
        : (legacy is Map ? [legacy] : const []);
    for (final c in list) {
      if (c is! Map) continue;
      String? value;
      if (c['type'] == 'NationalityCredential' &&
          _map(c['claims'])?['nationality'] == 'TWN') {
        value = 'twn_citizen';
      } else if (c['type'] == 'AgeOver18Credential') {
        value = 'age_18_plus';
      }
      if (value != null && !result.contains(value)) result.add(value);
    }
    return result;
  }

  String reading(BuildContext context) {
    if (isPublicRead) return context.uiCopy(zh: '公開閱讀', en: 'Public reading');
    if (readNeedsCredential) {
      final name = boardCredentialName(context, readCredential);
      if (name == null) {
        return context.uiCopy(
          zh: '閱讀需持有此看板指定的憑證',
          en: 'Reading requires the credential specified by this board',
        );
      }
      return context.uiCopy(
        zh: '閱讀需持有 ' + name,
        en: 'Reading requires ' + name,
      );
    }
    return context.uiCopy(
      zh: '暫時無法確認閱讀條件',
      en: 'Unable to confirm reading requirements right now',
    );
  }

  String writing(BuildContext context, {bool postOnly = false}) {
    if (!known) {
      return context.uiCopy(
        zh: '暫時無法確認發言條件',
        en: "Can't confirm participation requirements right now",
      );
    }
    if (moderatorsOnly) {
      return context.uiCopy(zh: '僅板務可發文與回覆', en: 'Moderators only');
    }
    final attrs = attributes;
    final parts = <String>[];
    final lv = level!;
    if (postNeedsCredential) {
      final name = boardCredentialName(context, postCredential);
      if (name == null) {
        final base = postOnly
            ? context.uiCopy(
                zh: '發文需持有此看板指定的憑證',
                en: 'Posting requires the credential specified by this board',
              )
            : context.uiCopy(
                zh: '回覆與發文需持有此看板指定的憑證',
                en: 'Reply & post: requires the credential specified by this board',
              );
        if (lv == 0) {
          parts.add(base);
        } else {
          parts.add(
            postOnly
                ? context.uiCopy(
                    zh:
                        '發文需 ' +
                        trustCopy(context, 'trust.badge.lv' + lv.toString()) +
                        '，且需持有此看板指定的憑證',
                    en:
                        postingTierEnglish(lv) +
                        ' and the credential specified by this board',
                  )
                : context.uiCopy(
                    zh: '回覆與發文需 Lv.' + lv.toString() + '，且需持有此看板指定的憑證',
                    en:
                        'Reply & post: Lv.' +
                        lv.toString() +
                        ' and the credential specified by this board required',
                  ),
          );
        }
      } else if (lv == 0) {
        parts.add(
          postOnly
              ? context.uiCopy(
                  zh: '發文需持有 ' + name,
                  en: 'Posting requires ' + name,
                )
              : context.uiCopy(
                  zh: '回覆與發文需持有 ' + name,
                  en: 'Reply & post: requires ' + name,
                ),
        );
      } else {
        parts.add(
          postOnly
              ? context.uiCopy(
                  zh:
                      '發文需 ' +
                      trustCopy(context, 'trust.badge.lv' + lv.toString()) +
                      '，且需持有 ' +
                      name,
                  en: postingTierEnglish(lv) + ' and ' + name,
                )
              : context.uiCopy(
                  zh: '回覆與發文需 Lv.' + lv.toString() + '，且需持有 ' + name,
                  en:
                      'Reply & post: Lv.' +
                      lv.toString() +
                      ' and ' +
                      name +
                      ' required',
                ),
        );
      }
    } else if (lv != 0 || attrs.isEmpty) {
      parts.add(boardTierLabel(context, lv, postOnly: postOnly));
    }
    for (final a in attrs) {
      final name = a == 'twn_citizen'
          ? context.uiCopy(zh: '台灣國籍', en: 'Taiwanese nationality')
          : context.uiCopy(zh: '年滿 18 歲', en: '18 or older');
      parts.add(context.uiCopy(zh: '另需：' + name, en: 'Also needs: ' + name));
    }
    return parts.join(' · ');
  }

  String summary(BuildContext context) =>
      reading(context) + ' · ' + writing(context, postOnly: true);

  List<String> explanations(BuildContext context) {
    final result = <String>[reading(context), writing(context)];
    if (readNeedsCredential) {
      final name =
          boardCredentialName(context, readCredential) ??
          context.uiCopy(
            zh: '此看板要求的憑證',
            en: 'the credential required by this board',
          );
      result.addAll([
        trustCopy(context, 'u1.BR1.summary', {'credential': name}),
        trustCopy(context, 'u1.BR1.explain'),
      ]);
    }
    if (known) {
      if (moderatorsOnly) {
        result.addAll([
          trustCopy(context, 'u1.BM.summary'),
          trustCopy(context, 'u1.BM.explain'),
        ]);
      } else {
        final lv = level!;
        if (lv == 1) {
          result.add(
            context.uiCopy(
              zh: '透過 Google 或 GitHub 完成帳號驗證，不儲存原始 Email。',
              en: 'Verify your account with Google or GitHub. Your original email address is not stored.',
            ),
          );
        } else if (lv == 2) {
          result.add(trustCopy(context, 'trust.explain.lv2'));
        } else if (!postNeedsCredential && attributes.isEmpty) {
          result.add(trustCopy(context, 'trust.board.lv0.summary'));
        }
        if (postNeedsCredential) {
          final name =
              boardCredentialName(context, postCredential) ??
              context.uiCopy(
                zh: '此看板要求的憑證',
                en: 'the credential required by this board',
              );
          result.addAll([
            trustCopy(context, 'u1.BX.summary', {'credential': name}),
            trustCopy(context, 'u1.BX.explain'),
          ]);
        }
      }
    }
    return result;
  }
}

String postingTierEnglish(int level) => level == 2
    ? 'Posting requires Lv.2 ID check'
    : 'Posting requires Lv.1 account check';

String boardTierLabel(
  BuildContext context,
  int level, {
  bool postOnly = false,
}) {
  if (postOnly) {
    return switch (level) {
      0 => context.uiCopy(zh: '發文：登入即可', en: 'Post: sign in'),
      1 => context.uiCopy(zh: '發文需 Lv.1', en: 'Post: Lv.1 required'),
      2 => context.uiCopy(zh: '發文需 Lv.2', en: 'Post: Lv.2 required'),
      _ => context.uiCopy(
        zh: '暫時無法確認發言條件',
        en: "Can't confirm participation requirements right now",
      ),
    };
  }
  return switch (level) {
    0 => context.uiCopy(zh: '回覆與發文：登入即可', en: 'Reply & post: sign in'),
    1 => context.uiCopy(
      zh: '回覆與發文需 Lv.1 帳號驗證',
      en: 'Reply & post: Lv.1 account check required',
    ),
    2 => context.uiCopy(
      zh: '回覆與發文需 Lv.2 證件驗證',
      en: 'Reply & post: Lv.2 ID check required',
    ),
    _ => context.uiCopy(
      zh: '暫時無法確認發言條件',
      en: "Can't confirm participation requirements right now",
    ),
  };
}

/// Returns only a translated public name, never an internal identifier.
String? boardCredentialName(BuildContext context, Map? credential) {
  if (credential == null) return null;
  final type = credential['credential_type'] ?? credential['type'];
  final tw = context.uiCopy(zh: '台灣國籍', en: 'Taiwanese nationality');
  final age = context.uiCopy(zh: '年滿 18 歲', en: '18 or older');
  final claims = credential['claims'];
  final names = <String>[];
  if (claims != null && claims is! List && claims is! Map) return null;
  final entries = <Map>[];
  if (claims is List) {
    for (final c in claims) {
      if (c is! Map) return null;
      entries.add(c);
    }
  } else if (claims is Map) {
    for (final e in claims.entries) {
      entries.add({'path': e.key, 'value': e.value});
    }
  }
  for (final c in entries) {
    final path = (c['path']?.toString() ?? '').replaceFirst(
      'credentialSubject.',
      '',
    );
    final value = c['value'];
    final yes = value == true || value == 'true';
    String? name;
    if ((path == 'nationality' || path == 'citizenship') &&
        (value == 'TWN' || value == 'TW')) {
      name = tw;
    } else if (yes &&
        ((path == 'citizenshipVerified' &&
                type == 'TaiwanCitizenshipCredential') ||
            path == 'twn_citizen')) {
      name = tw;
    } else if (yes &&
        const ['ageOver18', 'age_over_18', 'age_18_plus'].contains(path)) {
      name = age;
    } else if (path == 'nationalityVerified' &&
        yes &&
        type == 'NationalityCredential') {
      continue;
    }
    if (name == null) return null;
    if (!names.contains(name)) names.add(name);
  }
  if (names.isNotEmpty) {
    return names.join(context.uiCopy(zh: '、', en: ' and '));
  }
  if (type == 'TaiwanCitizenshipCredential') return tw;
  if (type == 'AgeOver18Credential') return age;
  return null;
}
