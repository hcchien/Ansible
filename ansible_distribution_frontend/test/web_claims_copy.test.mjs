import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { t } from '../src/web_i18n.mjs';
import { V3_BOARD_TIER_PRESETS } from '../src/v3_verification_client.mjs';

const expected = {
  "zh": {
    "home.relaySourceBody": "不登入也能瀏覽公開看板與討論。可選擇依時間排序，或讓驗證等級較高的作者排在前面。",
    "home.feedNote": "預設依時間排序，你也可以改為依驗證等級排序。違反看板規則的內容可能由版務移除；公開版務日誌會記錄處置。",
    "home.promiseTitle": "閱讀與驗證",
    "home.promiseLocalTitle": "自由閱讀，需要時再驗證。",
    "home.promiseLocalBody": "不需下載 App，即可閱讀公開看板與討論。部分討論需要 Lv.1 帳號驗證或 Lv.2 證件驗證，以減少重複與濫用帳號。Lv.2 需使用手機 App 讀取護照。護照驗證會在手機上產生證明；驗證服務會收到國籍、是否年滿 18 歲等必要資訊，並保存用於防止重複驗證的代碼。帳號會記錄驗證等級及相關資格。詳見隱私權政策。",
    "home.promiseConsentTitle": "管理你的帳號與內容",
    "home.promiseConsentBody": "新帳號由 Elix 代為保管並加密儲存簽章金鑰，你可以用同一個帳號在網頁與 App 登入。刪除貼文後，貼文不再顯示；詳細的資料保留方式請見隱私權政策。",
    "account.twn_citizen": "台灣國籍",
    "profile.credential.taiwanCitizen": "台灣國籍",
    "trust.smsVerified": "Lv.1 帳號驗證"
  },
  "en": {
    "home.relaySourceBody": "Read public boards and discussions without signing in. Sort by time or show authors with higher verification levels first.",
    "home.feedNote": "Posts are sorted by time by default; you can switch to sorting by verification level. Moderators may remove content that breaks board rules. See the board's public moderator log.",
    "home.promiseTitle": "Reading and verification",
    "home.promiseLocalTitle": "Read freely, verify when needed.",
    "home.promiseLocalBody": "Read public boards and discussions without downloading the app. Some discussions require Lv.1 account verification or Lv.2 ID verification to reduce duplicate and abusive accounts. Lv.2 requires reading your passport in the phone app. Passport verification creates a proof on your phone. The verification service receives necessary information such as your nationality and whether you are 18 or older, and stores codes to prevent duplicate verification. Your account records your verification level and related eligibility. See the Privacy Policy.",
    "home.promiseConsentTitle": "Manage your account and content",
    "home.promiseConsentBody": "Elix stores and manages encrypted signing keys for new accounts, so you can use the same account on the web and in the app. Deleted posts are no longer displayed. See the Privacy Policy for details on data retention.",
    "account.twn_citizen": "Taiwanese nationality",
    "profile.credential.taiwanCitizen": "Taiwanese nationality",
    "trust.smsVerified": "Lv.1 Account check"
  }
};

for (const [locale, values] of [['zh-Hant', expected.zh], ['en', expected.en]]) {
  for (const [key, value] of Object.entries(values)) {
    assert.equal(t(key, {}, locale).trim(), value, locale + ' ' + key);
    assert.doesNotMatch(t(key, {}, locale), /匯出|export|真人熱度|popularity/i, locale + ' ' + key);
  }
}

const srcDir = fileURLToPath(new URL('../src/', import.meta.url));
function sourceFiles(dir) {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const path = join(dir, entry.name);
    if (entry.isDirectory()) return sourceFiles(path);
    if (entry.name === 'legal_pages.mjs') return [];
    return ['mjs', 'js', 'html'].includes(entry.name.split('.').pop()) ? [path] : [];
  });
}

const removed = [
  '沒有黑箱降觸及',
  'No algorithm decides',
  '帳號與內容永遠屬於你',
  'Your account and content stay portable',
  '絕不儲存真實姓名、信箱與證件明文',
  'no personal IDs or raw emails are ever stored',
  '未來可隨時匯出所有文章與金鑰',
  '純時間序／真人熱度',
  'human-weighted feeds',
  '亦支援門號驗證',
  'Lv.1 已驗證帳號（簡訊）',
  '台灣公民',
  'Taiwan citizen',
  'Taiwan citizenship verified',
];
for (const path of sourceFiles(srcDir)) {
  const source = readFileSync(path, 'utf8');
  for (const phrase of removed) {
    assert.equal(source.includes(phrase), false, path + ' still contains: ' + phrase);
  }
  // User-facing copy must not claim that Lv.1 can be verified by phone or SMS.
  // Internal identifiers such as sms_verified remain unchanged.
  assert.doesNotMatch(source, /門號驗證|簡訊驗證|簡訊門號|手機號碼驗證|透過簡訊|支援簡訊/, path);
  assert.doesNotMatch(source, /(?:verif(?:y|ied|ication)|sign.?in) (?:with|via|through|by|using) (?:a |your )?(?:phone number|mobile number|SMS|text message)/i, path);
}

for (const locale of ['zh-Hant', 'en']) {
  assert.doesNotMatch(t('trust.smsVerified', {}, locale), /簡訊|門號|SMS|phone/i);
}
for (const preset of V3_BOARD_TIER_PRESETS) {
  const visible = [preset.labelZh, preset.labelEn, preset.descriptionZh, preset.descriptionEn].filter(Boolean).join(' ');
  assert.doesNotMatch(visible, /簡訊|門號|SMS|phone number/i);
}

console.log('ok - homepage claims, SMS verification, and nationality copy');
