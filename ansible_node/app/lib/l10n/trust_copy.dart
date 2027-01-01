import 'package:flutter/material.dart';

import 'app_l10n.dart';
import '../services/v3_session_store.dart';

const trustCopyTable = <String, (String, String)>{
  'passkey.registration.explanation': (
    "Passkey 只是登入方式，不會提供任何驗證等級。這個畫面會在你的裝置上建立並保存自管帳號的金鑰。Elix 代管的帳號則用 Passkey 登入，公開內容由 Elix 伺服器代為簽署。",
    "A Passkey is only a way to sign in and does not grant any verification level. This screen creates and stores a key on your device for a self-managed account. Accounts managed by Elix use a Passkey to sign in, and the Elix server signs their public content.",
  ),
  'passkey.registration.title': (
    "用 Passkey 建立帳號",
    "Create an account with a Passkey",
  ),
  'passkey.registration.footer': (
    "自管帳號的金鑰保存在此裝置上",
    "Your self-managed account's key is stored on this device",
  ),
  'community.vouching.paused': (
    "社群見證暫停使用：目前無法確認這項見證是否有效。暫停期間，你無法憑這項見證被列入審議的「已驗證參與者」，社群見證也不會公開。若見證人的證件驗證到期，見證人可在到期後 7 天內重新驗證。期限內確認有效即會恢復，否則社群見證會失效。",
    "We can't currently confirm that your community vouching is valid, so it is paused. While it is paused, deliberations won't use it to count your responses under “Verified participants,” and it won't be shown publicly. If the ID verification of someone who vouched for you has expired, they have 7 days after it expires to verify again. If everything is confirmed in time, community vouching resumes; otherwise, it ends.",
  ),
  'credential.citizenCard.name': (
    "自然人憑證 NFC 驗證",
    "Citizen Digital Certificate NFC check",
  ),
  'credential.citizenCard.added': (
    "已將自然人憑證的驗證結果加密存入你的卡包。驗證服務只收到驗證證明、帳號識別碼及相關驗證資料，並會保留防止重複驗證的代碼；你的姓名、身分證字號和卡片密碼不會送出。這項驗證不證明年齡或國籍，也不會改變你的驗證等級。",
    "Your Citizen Digital Certificate check has been saved, encrypted, in your Wallet. The verification service receives only verification proof, your account identifier, and related verification data, and keeps a code to prevent duplicate verification. Your name, national ID number, and card PIN are not sent. This check does not prove your age or nationality and does not change your verification level.",
  ),
  'credential.citizenCard.disclosure': (
    "手機會讀取你的自然人憑證，並在手機上產生證明。驗證服務會收到證明、你的帳號識別碼及相關驗證資料，並保留防止重複驗證的代碼。姓名、身分證字號、卡片密碼和卡片上的原始資料不會送出。這項驗證不證明年齡或國籍，也不會改變你的驗證等級。",
    "Your phone reads your Citizen Digital Certificate and creates a proof on your phone. The verification service receives the proof, your account identifier, and related verification data, and keeps a code to prevent duplicate verification. Your name, national ID number, card PIN, and raw card data are not sent. This check does not prove your age or nationality and does not change your verification level.",
  ),
  'credential.citizenCard.consent': (
    "我同意依上述方式進行這次驗證",
    "I agree to this check as described above",
  ),
  'settings.externalContent.description': (
    "在允許引入外部內容的看板顯示這些內容；預設關閉。這些內容來自外部來源，Elix 未提供完整性檢查。",
    "Show external content on boards that allow it; off by default. This content is from an external source; Elix does not provide an integrity check.",
  ),
  'reply.blocked.lv2.action.app': ("開始證件驗證", "Start ID check"),
  'feed.humansOnly': ("只看 Lv.2", "Lv.2 only"),
  'error.postingRequiresTier.fallback': (
    "此看板需要較高的驗證等級才能發文。請到「驗證等級」完成驗證後再試一次。",
    "This board requires a higher verification level to post. Go to “Verification level” to complete verification, then try again.",
  ),
  'deliberation.legacy': (
    '這份報告的已驗證參與者只包含作答和統計時都具有效 Lv.2 的帳號。這不代表這些意見較正確。',
    'In this report, verified participants include only accounts with Lv.2 valid both when answering and when counting. This does not mean these opinions are more correct.',
  ),
  'deliberation.current': (
    '這組包含具有效 Lv.2 證件驗證的帳號，也包括具有效社群見證、且同意納入統計的 Lv.0 和 Lv.1 帳號。這些資格在作答和統計時都必須有效。具有社群見證不會改變帳號等級，也不會改變該場審議的回答條件。這不代表這些意見較正確或較具代表性。',
    'This group includes accounts with valid Lv.2 ID verification, as well as Lv.0 and Lv.1 accounts with valid community vouching that agreed to be included. These qualifications must be valid both when answering and when counting. Community vouching does not change an account’s level or the requirements for answering that deliberation. This does not mean these opinions are more correct or more representative.',
  ),
  'trust.badge.lv0': ('Lv.0 基本帳號', 'Lv.0 Basic account'),
  'trust.summary.lv0': (
    '這是已建立的基本帳號，目前沒有 Lv.1 或 Lv.2 驗證。',
    'This is a basic account without current Lv.1 or Lv.2 verification.',
  ),
  'trust.explain.lv0': (
    '使用 Passkey 或 Email 註冊、或只驗證過 Email 的帳號，都屬於基本帳號。這不代表這個帳號有問題。若要參加有門檻的討論，可以再選擇是否驗證。',
    'Accounts created with a Passkey or email, including those that only verified an email address, are basic accounts. This does not mean there is anything wrong with the account. If you want to join a discussion that requires verification, you can choose whether to verify.',
  ),
  'trust.badge.lv1': ('Lv.1 帳號驗證', 'Lv.1 Account check'),
  'trust.badge.lv2': ('Lv.2 證件驗證', 'Lv.2 ID check'),
  'trust.summary.lv1': (
    '此帳號已用 Google 或 GitHub 完成驗證。',
    'This account was verified through Google or GitHub.',
  ),
  'trust.explain.lv1': (
    'Lv.1 會檢查 Google 或 GitHub 帳號，減少重複帳號。這不是證件驗證，也不保證每個帳號背後都是不同的真人。此標示不代表內容正確。',
    'Lv.1 checks a Google or GitHub account to reduce duplicate accounts. It is not ID verification and does not guarantee a different real person behind every account. This label does not mean the content is correct.',
  ),
  'trust.summary.lv2': (
    '此帳號已完成證件驗證，目前主要使用護照 NFC。',
    'This account has completed ID verification, currently mainly by passport NFC.',
  ),
  'trust.explain.lv2': (
    '證件驗證會確認證件並限制重複使用，不會公開姓名或證件號碼。因為護照可以換發，一個人也可能持有多國護照，這不保證是唯一的真人。這也不代表內容正確或未使用 AI。',
    'ID verification checks a document and limits repeated use without revealing a name or document number. Because passports can be renewed and a person may hold passports from multiple countries, this does not guarantee a unique real person. It also does not mean the content is correct or was written without AI.',
  ),
  'trust.field.level': ('驗證等級', 'Verification level'),
  'common.moreOptions': ('更多選項', 'More options'),
  'content.info.title': ('內容資訊', 'Content information'),
  'content.signature.verified': (
    '內容自發布後未被更改（由 Elix 伺服器驗證）',
    'Unchanged since publication (verified by the Elix server)',
  ),
  'content.signature.verified.summary': (
    '這項檢查只針對這則內容自發布後是否被更改。',
    'This check only covers whether this item changed after publication.',
  ),
  'content.signature.verified.explain': (
    '這項結果是 Elix 伺服器針對這則內容回報的，App 與網頁不會自行檢查。代管帳號的內容由 Elix 伺服器代帳號簽署，因此這不代表作者曾在自己的裝置上簽署。這也不代表作者是真人、內容正確，或與作者的帳號驗證等級有關。',
    'The Elix server reports this result for this item; the app and website do not check it themselves. The Elix server signs content for managed accounts, so this does not mean the author signed it on their own device. It does not mean the author is a real person or the content is correct, and it is unrelated to the author’s account verification level.',
  ),
  'content.signature.external': (
    '來自外部來源，Elix 未提供完整性檢查',
    'From an external source; no Elix integrity check',
  ),
  'content.signature.external.summary': (
    '這則內容來自其他網站或社群。',
    'This item comes from another website or community.',
  ),
  'content.signature.external.explain': (
    'Elix 未為這則外部內容提供完整性檢查。這不代表內容有誤，也不代表 Elix 確認過內容。',
    'Elix does not provide an integrity check for this external content. This does not mean the content is incorrect, or that Elix has checked it.',
  ),
  'reply.blocked.lv1': (
    '此看板需 Lv.1 帳號驗證才能回覆',
    'Replying on this board requires Lv.1 Account check',
  ),
  'reply.blocked.lv2': (
    '此看板需 Lv.2 證件驗證才能回覆',
    'Replying on this board requires Lv.2 ID check',
  ),
  'reply.blocked.lv1.action': (
    '用 Google 或 GitHub 驗證',
    'Verify with Google or GitHub',
  ),
  'reply.blocked.lv1.credential': (
    '此看板需 Lv.1 帳號驗證並持有 {credential} 才能回覆',
    'Replying on this board requires Lv.1 Account check and {credential}',
  ),
  'reply.blocked.credential.action': ('了解取得方式', 'How to get it'),
  'board.attribute.nationality': ('台灣國籍', 'Taiwanese nationality'),
  'common.close': ('關閉', 'Close'),
  'trust.board.lv0.summary': (
    '登入任何等級的 Elix 帳號即可在此發文。',
    'Sign in with any Elix account to post here.',
  ),
  'trust.board.lv0.explain': (
    '未登入的訪客不能發文，登入後的 Lv.0、Lv.1、Lv.2 都可以。仍須遵守看板規則，被禁言時不能發文。登入不代表完成帳號或證件驗證。',
    'Visitors who are not signed in cannot post; signed-in Lv.0, Lv.1, and Lv.2 accounts can. Board rules still apply, and muted accounts cannot post. Signing in does not mean the account or ID has been verified.',
  ),
  'trust.board.lv1.summary': (
    '登入並完成 Lv.1 帳號驗證後，可在此發文。',
    'Sign in and complete Lv.1 account verification to post here.',
  ),
  'trust.board.lv1.explain': (
    'Lv.1 或 Lv.2 帳號都能在此發文，Lv.0 還不能。社群見證不能取代這裡要求的等級。符合發文條件不代表貼文內容經過確認。',
    'Lv.1 and Lv.2 accounts can post here; Lv.0 accounts cannot yet. Community vouching does not replace the required level. Meeting the posting requirements does not mean a post\'s content has been checked.',
  ),
  'trust.board.lv2.summary': (
    '完成 Lv.2 證件驗證後，可在此發文。',
    'Complete Lv.2 ID verification to post here.',
  ),
  'trust.board.lv2.explain': (
    '只有目前具有效 Lv.2 的帳號能在此發文。Lv.1 帳號即使有社群見證，也不能在此發文。符合條件不代表貼文內容正確。',
    'Only accounts with current Lv.2 verification can post here. Lv.1 accounts cannot post here even with community vouching. Meeting the requirements does not mean a post is correct.',
  ),
  'u1.V.label': ('未登入', 'Not signed in'),
  'u1.V.summary': (
    '不登入也能閱讀公開內容。',
    'You can read public content without signing in.',
  ),
  'u1.V.explain': (
    '你目前沒有登入 Elix。發文、回覆或回答審議前需要登入。登入本身不代表完成 Lv.1 或 Lv.2。',
    'You are not signed in to Elix. Sign in to post, reply, or answer a deliberation. Signing in does not itself mean you have completed Lv.1 or Lv.2.',
  ),
  'u1.L0.label': ('Lv.0 基本帳號', 'Lv.0 Basic account'),
  'u1.L0.summary': (
    '這是已建立的基本帳號，目前沒有 Lv.1 或 Lv.2 驗證。',
    'This is a basic account without current Lv.1 or Lv.2 verification.',
  ),
  'u1.L0.explain': (
    '使用 Passkey 或 Email 註冊、或只驗證過 Email 的帳號，都屬於基本帳號。這不代表這個帳號有問題。若要參加有門檻的討論，可以再選擇是否驗證。',
    'Accounts created with a Passkey or email, including those that only verified an email address, are basic accounts. This does not mean there is anything wrong with the account. If you want to join a discussion that requires verification, you can choose whether to verify.',
  ),
  'u1.L1.label': ('Lv.1 帳號驗證', 'Lv.1 Account check'),
  'u1.L1.summary': (
    '此帳號已用 Google 或 GitHub 完成驗證。',
    'This account was verified through Google or GitHub.',
  ),
  'u1.L1.explain': (
    'Lv.1 會檢查 Google 或 GitHub 帳號，減少重複帳號。這不是證件驗證，也不保證每個帳號背後都是不同的真人。此標示不代表內容正確。',
    'Lv.1 checks a Google or GitHub account to reduce duplicate accounts. It is not ID verification and does not guarantee a different real person behind every account. This label does not mean the content is correct.',
  ),
  'u1.L2.label': ('Lv.2 證件驗證', 'Lv.2 ID check'),
  'u1.L2.summary': (
    '此帳號已完成證件驗證，目前主要使用護照 NFC。',
    'This account has completed ID verification, currently mainly by passport NFC.',
  ),
  'u1.L2.explain': (
    '證件驗證會確認證件並限制重複使用，不會公開姓名或證件號碼。因為護照可以換發，一個人也可能持有多國護照，這不保證是唯一的真人。這也不代表內容正確或未使用 AI。',
    'ID verification checks a document and limits repeated use without revealing a name or document number. Because passports can be renewed and a person may hold passports from multiple countries, this does not guarantee a unique real person. It also does not mean the content is correct or was written without AI.',
  ),
  'u1.S.label': (
    '內容自發布後未被更改（由 Elix 伺服器驗證）',
    'Unchanged since publication (verified by the Elix server)',
  ),
  'u1.S.summary': (
    '這項檢查只針對這則內容自發布後是否被更改。',
    'This check only covers whether this item changed after publication.',
  ),
  'u1.S.explain': (
    '這項結果是 Elix 伺服器針對這則內容回報的，App 與網頁不會自行檢查。代管帳號的內容由 Elix 伺服器代帳號簽署，因此這不代表作者曾在自己的裝置上簽署。這也不代表作者是真人、內容正確，或與作者的帳號驗證等級有關。',
    'The Elix server reports this result for this item; the app and website do not check it themselves. The Elix server signs content for managed accounts, so this does not mean the author signed it on their own device. It does not mean the author is a real person or the content is correct, and it is unrelated to the author’s account verification level.',
  ),
  'u1.SE.label': (
    '來自外部來源，Elix 未提供完整性檢查',
    'From an external source; no Elix integrity check',
  ),
  'u1.SE.summary': (
    '這則內容來自其他網站或社群。',
    'This item comes from another website or community.',
  ),
  'u1.SE.explain': (
    'Elix 未為這則外部內容提供完整性檢查。這不代表內容有誤，也不代表 Elix 確認過內容。',
    'Elix does not provide an integrity check for this external content. This does not mean the content is incorrect, or that Elix has checked it.',
  ),
  'u1.C.label': ('社群見證', 'Community vouching'),
  'u1.C.summary': (
    '兩位 Lv.2 帳號分別確認，他們在現實中認識這個帳號的使用者。',
    'Two Lv.2 accounts separately confirmed that they know this account\'s user in real life.',
  ),
  'u1.C.explain': (
    '社群見證有效期最長 180 天，不會改變帳號等級或發言資格。見證人不公開，是否公開此標示由本人決定。它不保證作者是唯一的真人，也不代表內容正確。',
    'Community vouching lasts up to 180 days and does not change account levels or posting permissions. The people who vouched remain private, and the holder decides whether to show this label. It does not guarantee a unique real person or correct content.',
  ),
  'u1.BR.label': ('公開閱讀', 'Public reading'),
  'u1.BR.summary': (
    '不登入也能閱讀這個公開看板。',
    'You can read this public board without signing in.',
  ),
  'u1.BR.explain': (
    '公開看板的閱讀不需要登入或驗證。在這裡發文和回覆可能另有條件。能閱讀不代表平台確認過看板內容。',
    'Reading a public board requires no sign-in or verification. Posting and replying may have separate requirements. Being able to read this board does not mean Elix has checked its content.',
  ),
  'u1.BR1.label': ('閱讀需持有 {credential}', 'Reading requires {credential}'),
  'u1.BR1.summary': (
    '這個看板不是公開看板，持有「{credential}」才能閱讀。',
    'This board is not public. You need “{credential}” to read it.',
  ),
  'u1.BR1.explain': (
    '閱讀需要登入並持有此看板指定的有效憑證。Lv.2 或社群見證不能取代這張憑證。能閱讀不代表可以發文，也不代表你是板務。',
    'To read this board, sign in and hold the valid credential specified by this board. Lv.2 or community vouching does not replace this credential. Being able to read does not mean you can post or that you are a moderator.',
  ),
  'u1.BP0.label': ('發文：登入即可', 'Post: sign in'),
  'u1.BP0.summary': (
    '登入任何等級的 Elix 帳號即可在此發文。',
    'Sign in with any Elix account to post here.',
  ),
  'u1.BP0.explain': (
    '未登入的訪客不能發文，登入後的 Lv.0、Lv.1、Lv.2 都可以。仍須遵守看板規則，被禁言時不能發文。登入不代表完成帳號或證件驗證。',
    'Visitors who are not signed in cannot post; signed-in Lv.0, Lv.1, and Lv.2 accounts can. Board rules still apply, and muted accounts cannot post. Signing in does not mean the account or ID has been verified.',
  ),
  'u1.BP1.label': ('發文需 Lv.1', 'Post: Lv.1 required'),
  'u1.BP1.summary': (
    '登入並完成 Lv.1 帳號驗證後，可在此發文。',
    'Sign in and complete Lv.1 account verification to post here.',
  ),
  'u1.BP1.explain': (
    'Lv.1 或 Lv.2 帳號都能在此發文，Lv.0 還不能。社群見證不能取代這裡要求的等級。符合發文條件不代表貼文內容經過確認。',
    'Lv.1 and Lv.2 accounts can post here; Lv.0 accounts cannot yet. Community vouching does not replace the required level. Meeting the posting requirements does not mean a post\'s content has been checked.',
  ),
  'u1.BP2.label': ('發文需 Lv.2', 'Post: Lv.2 required'),
  'u1.BP2.summary': (
    '完成 Lv.2 證件驗證後，可在此發文。',
    'Complete Lv.2 ID verification to post here.',
  ),
  'u1.BP2.explain': (
    '只有目前具有效 Lv.2 的帳號能在此發文。Lv.1 帳號即使有社群見證，也不能在此發文。符合條件不代表貼文內容正確。',
    'Only accounts with current Lv.2 verification can post here. Lv.1 accounts cannot post here even with community vouching. Meeting the requirements does not mean a post is correct.',
  ),
  'u1.BC0.label': ('回覆：登入即可', 'Reply: sign in'),
  'u1.BC0.summary': (
    '登入任何等級的 Elix 帳號即可回覆。',
    'Sign in with any Elix account to reply.',
  ),
  'u1.BC0.explain': (
    '回覆沿用這個看板的發文等級條件。未登入的訪客需要先登入；討論串鎖定或帳號被禁言時不能回覆。能回覆不代表該帳號已完成驗證。',
    'Replies use this board\'s posting level requirement. Visitors need to sign in first; replies are unavailable when a thread is locked or an account is muted. Being able to reply does not mean the account is verified.',
  ),
  'u1.BC1.label': ('回覆需 Lv.1', 'Reply: Lv.1 required'),
  'u1.BC1.summary': (
    'Lv.1 或 Lv.2 帳號可以回覆這個看板的討論。',
    'Lv.1 or Lv.2 accounts can reply to discussions in this board.',
  ),
  'u1.BC1.explain': (
    '回覆與發文使用同一個看板等級條件。Lv.0 仍可閱讀公開討論，社群見證不能取代等級。回覆旁的等級標示不代表回覆內容正確。',
    'Replies and new posts use the same board level requirement. Lv.0 accounts can still read public discussions, and community vouching does not replace the required level. A level shown beside a reply does not mean the reply is correct.',
  ),
  'u1.BC2.label': ('回覆需 Lv.2', 'Reply: Lv.2 required'),
  'u1.BC2.summary': (
    '完成 Lv.2 證件驗證後，可以回覆這個看板的討論。',
    'Complete Lv.2 ID verification to reply to discussions in this board.',
  ),
  'u1.BC2.explain': (
    '回覆與發文使用同一個看板等級條件。只有目前具有效 Lv.2 的帳號可以回覆，討論串鎖定時也不能回覆。這不代表 Lv.2 帳號的回覆比較正確。',
    'Replies and new posts use the same board level requirement. Only accounts with current Lv.2 can reply, and locked threads accept no replies. This does not mean replies from Lv.2 accounts are more correct.',
  ),
  'u1.BX.label': (
    '發文需持有 {credential}；回覆需持有 {credential}',
    'Posting requires {credential}; replying requires {credential}',
  ),
  'u1.BX.summary': (
    '在這個看板發文或回覆，需要持有「{credential}」。',
    'To post or reply in this board, you need “{credential}”.',
  ),
  'u1.BX.explain': (
    '在此看板發文或回覆，需要登入、持有指定的有效憑證，並符合看板另外列出的條件。沒有等級要求時，持有憑證的 Lv.0、Lv.1、Lv.2 都可以；只有 Lv.2 而沒有這張憑證則不行。持有憑證不會改變帳號等級，也不會讓你成為板務。',
    'To post or reply here, sign in, hold the specified valid credential, and meet any other listed requirements. If no level is required, Lv.0, Lv.1, and Lv.2 accounts holding the credential qualify; an Lv.2 account without it does not. Holding the credential does not change your account level or make you a moderator.',
  ),
  'u1.BA.label': ('另需：{attribute}', 'Also needs: {attribute}'),
  'u1.BA.summary': (
    '這個看板另外要求「{attribute}」的有效證明。',
    'This board also requires valid proof: {attribute}.',
  ),
  'u1.BA.explain': (
    '此看板要求每一項列出的屬性，例如年滿 18 歲或台灣國籍。只有 Lv.2 不一定代表已提供這項屬性。此條件不改變你的帳號等級，也不代表內容正確。',
    'This board requires every listed attribute, such as being 18 or older or having Taiwanese nationality. Having Lv.2 does not necessarily mean you have provided that attribute. This requirement does not change your account level or mean content is correct.',
  ),
  'u1.BM.label': ('僅板務可發文與回覆', 'Moderators only'),
  'u1.BM.summary': (
    '這個看板只允許板務發文和回覆。',
    'Only moderators can post and reply in this board.',
  ),
  'u1.BM.explain': (
    '此限制依看板的板務角色判斷。完成任何等級的驗證、取得社群見證或持有看板憑證，都不會讓你成為板務。',
    'This restriction depends on having the moderator role in this board. Completing any verification, receiving community vouching, or holding a board credential does not make you a moderator.',
  ),
  'u1.DR.label': ('所有人可閱讀', 'Anyone can read'),
  'u1.DR.summary': (
    '不登入也能閱讀這場公開審議的觀點、結果與討論。',
    'You can read this public deliberation\'s views, results, and discussion without signing in.',
  ),
  'u1.DR.explain': (
    '閱讀不需要登入或驗證，也不會記錄成回答。未登入時可以預先選擇選項，但預覽不會送出。回答條件會另外標在回答按鈕旁。',
    'Reading requires no sign-in or verification and is not recorded as an answer. You can preview a choice before signing in, but the preview is not sent. Answer requirements appear separately beside the answer controls.',
  ),
  'u1.DA0.label': ('回答：登入即可', 'Answer: sign in'),
  'u1.DA0.summary': (
    '登入任何等級的帳號即可回答這場看板審議。',
    'Sign in with any account to answer this board deliberation.',
  ),
  'u1.DA0.explain': (
    '這場審議所屬看板開放給所有已登入帳號。送出前仍需同意資料使用方式，並符合看板其他條件。登入不代表已完成帳號或證件驗證。',
    'The board hosting this deliberation is open to all signed-in accounts. Before sending, you still need to agree to the data use and meet any other board requirements. Signing in does not mean your account or ID has been verified.',
  ),
  'u1.DA1.label': ('回答需 Lv.1 帳號驗證', 'Answer: Lv.1 account check required'),
  'u1.DA1.summary': (
    '回答需要 Lv.1 或 Lv.2；看板另有憑證要求時，也須持有該憑證。',
    'Answering requires Lv.1 or Lv.2, plus any credential required by the board.',
  ),
  'u1.DA1.explain': (
    '回答需要登入，並完成 Lv.1 帳號驗證或 Lv.2 證件驗證；看板審議若另有憑證要求，也須同時符合。社群見證不能取代這些條件。elix:public（大家怎麼看）的閱讀維持開放。',
    'To answer, sign in and complete Lv.1 account verification or Lv.2 ID verification. Board deliberations may also require a credential. Community vouching does not replace these requirements. Reading elix:public remains open.',
  ),
  'u1.DA2.label': ('回答需 Lv.2 證件驗證', 'Answer: Lv.2 ID check required'),
  'u1.DA2.summary': (
    '只有完成 Lv.2 證件驗證的帳號可以回答。',
    'Only accounts with Lv.2 ID verification can answer.',
  ),
  'u1.DA2.explain': (
    '這場看板審議沿用所屬看板的 Lv.2 條件。Lv.0 與 Lv.1 仍可閱讀公開審議，社群見證不能取代回答資格。證件驗證不代表回答內容正確。',
    'This board deliberation uses its board\'s Lv.2 requirement. Lv.0 and Lv.1 accounts can still read a public deliberation, and community vouching does not replace the answer requirement. ID verification does not mean an answer is correct.',
  ),
  'u1.P1.label': ('已驗證參與者', 'Verified participants'),
  'u1.P1.summary': (
    '包含 Lv.2 帳號，以及同意納入統計、具有效社群見證的 Lv.0 和 Lv.1 帳號。',
    'Includes Lv.2 accounts, and Lv.0 and Lv.1 accounts with valid community vouching that agreed to be included.',
  ),
  'u1.P1.explain': (
    '這組包含具有效 Lv.2 證件驗證的帳號，也包括具有效社群見證、且同意納入統計的 Lv.0 和 Lv.1 帳號。這些資格在作答和統計時都必須有效。具有社群見證不會改變帳號等級，也不會改變該場審議的回答條件。這不代表這些意見較正確或較具代表性。',
    'This group includes accounts with valid Lv.2 ID verification, as well as Lv.0 and Lv.1 accounts with valid community vouching that agreed to be included. These qualifications must be valid both when answering and when counting. Community vouching does not change an account’s level or the requirements for answering that deliberation. This does not mean these opinions are more correct or more representative.',
  ),
  'u1.P2.label': ('全體意見', 'All opinions'),
  'u1.P2.summary': (
    '彙整這場審議中所有可計入的帳號回答。',
    'Summarizes all counted responses from accounts in this deliberation.',
  ),
  'u1.P2.explain': (
    '這組包含這場審議中所有目前符合資格的回答帳號，已驗證參與者也在其中。兩組不能相加。結果只來自這場審議的參與者，不代表全體民意。',
    'This group includes all currently eligible accounts that answered this deliberation, including verified participants. The two groups cannot be added together. Results come only from participants in this deliberation and do not represent public opinion as a whole.',
  ),
};

String trustCopy(
  BuildContext context,
  String key, [
  Map<String, String> params = const {},
]) {
  final pair = trustCopyTable[key]!;
  var text = context.usesChineseUi
      ? pair.$1
      : context.uiCopy(zh: pair.$1, en: pair.$2);
  for (final e in params.entries) {
    text = text.replaceAll('{' + e.key + '}', e.value);
  }
  return text;
}

/// Only recognizes levels explicitly reported by the server.
V3TrustTier? knownTrustTier(Object? value) => switch (value) {
  0 || 'basic' => V3TrustTier.lv0Guest,
  1 || 'sms_verified' || 'humanity_limited' => V3TrustTier.lv1SmsHuman,
  2 || 'verified_human' || 'unique_human' => V3TrustTier.lv2StrongHuman,
  _ => null,
};

bool isAnonymousPayload(Map payload) => const [
  'anonymous',
  'is_anonymous',
  'isAnonymous',
  'pseudonymous',
  'is_pseudonymous',
].any((key) => payload[key] == true);

Future<void> showTrustInfoSheet(
  BuildContext context, {
  required String title,
  required List<String> paragraphs,
  String? sheetKey,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    requestFocus: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * .8,
          ),
          child: SingleChildScrollView(
            key: sheetKey == null ? null : Key(sheetKey),
            padding: const EdgeInsets.all(16),
            child: Focus(
              autofocus: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          header: true,
                          namesRoute: true,
                          child: Text(
                            title,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        key: const Key('v3_info_sheet_close'),
                        tooltip: trustCopy(sheetContext, 'common.close'),
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                      ),
                    ],
                  ),
                  for (var i = 0; i < paragraphs.length; i++)
                    if (paragraphs[i].isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        paragraphs[i],
                        style: i == 0
                            ? theme.textTheme.bodyLarge
                            : theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                      ),
                    ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Minimal tap target preserving the wrapped content's existing appearance.
class TrustInfoTarget extends StatelessWidget {
  const TrustInfoTarget({
    super.key,
    required this.semanticLabel,
    required this.onTap,
    required this.child,
  });
  final String semanticLabel;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final size = Theme.of(context).platform == TargetPlatform.android
        ? 48.0
        : 44.0;
    return Semantics(
      button: true,
      label: semanticLabel,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: size, minHeight: size),
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            heightFactor: 1,
            child: child,
          ),
        ),
      ),
    );
  }
}
