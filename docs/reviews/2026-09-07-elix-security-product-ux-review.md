# Elix 安全性、功能與使用者體驗評估

日期：2026-09-07。基準：本機 `prod` 分支，HEAD `a4bbaeb`，包含當時尚未提交的修改；另實際檢視 `https://elix.cool/` 公開 Web 首頁及登入頁。

**判斷：Elix 已有可辨識的產品價值與相當完整的討論功能，但安全驗證鏈、資料備份邊界，以及使用者理解產品狀態的能力，仍需要優先補強。下一輪應先完成「能信任、能找到人、能順利參與、換機不會誤操作」的核心流程，再擴大憑證種類和聯邦協定。**

本報告是原始碼審查、重點測試、局部安全重現與公開 UI 檢視，並非完整滲透測試或安全認證。沒有修改產品程式、部署、撤銷帳號或讀取正式環境私人資料。登入檢查只建立未核准的暫時 QR challenge，沒有授權瀏覽器工作階段。

## 評估範圍與證據強度

| 證據 | 本次涵蓋 | 不能據此宣稱 |
|---|---|---|
| 原始碼 | Flutter Mobile/Desktop 共用層、部分 iOS/Android 原生金鑰與儲存、Relay、AppView、Go Issuer、Web | 正式環境已部署相同程式 |
| 本機重現 | 對 AppView 原始驗證函式的記憶體內呼叫 | 公開 API 已可直接被外部攻擊者利用 |
| 自動化測試 | Web 全測試腳本；Flutter 12 個指定檔案共 58 個案例；Issuer VC/provider/API | 每個畫面、每個平台或所有攻擊路徑都通過 |
| 即時畫面 | 公開 Web 桌面、390px、320px；登入前及 QR 產生後 | 已登入發文、真實裝置生物辨識、背景 push 實測 |
| 歷史畫面 | `design/current-screens/` 中 onboarding、composer、settings | 最新 App build 的外觀；這批圖包含舊 DID 與舊配色 |
| 未完成 | Relay/AppView DB 測試、實機換機、OS 備份還原、完整無障礙、依賴漏洞與雲端 IAM 檢查 | 全面安全、全平台可正式發布 |

優先級：P0＝相關能力擴大開放或宣稱強安全保證前必須處理；P1＝下一輪修正；P2＝在核心流程穩定後改善。優先級不是 CVSS 分數，也不等於已發生資安事件。

## Constitution Review

已閱讀工程憲法與既有合規報告。建議依序保護：不可逆的身分傷害、資料自主與明確同意、系統完整性、透明治理與退出。

- 保留不用政府證件的一般使用路徑；真人驗證只在功能或社群確有必要時要求。
- 不藉改善 UX 匯出硬體主私鑰、不將復原 QR 當成一般多裝置登入。
- 不用自動公開個人資料、自動聯邦發布或預設敏感雲端備份改善成長數字。
- 驗證徽章需與實際證據一致；主機收據不能取代作者簽章。
- 不把「主機自稱合規」直接視為已經獨立驗證的可信資格。
- 公開内容刪除與停止本機/第一方分發應可理解，但不得承諾回收所有第三方副本。

既有合規文件部分內容已落後：`RemoteNode` 已保存合規欄位，首頁 starter-board 排序也已消費主機合規資訊。`ForumHost` 沒有同樣明確的欄位，且未確認所有信任、同步與推薦路徑一致使用政策。因此不能沿用「完全未實作」，也不能宣稱全面合規。[既有合規報告](/Users/hcchien/code/Ansible/docs/superpowers/specs/2026-05-24-engineering-constitution-compliance-review.md)、[目前首頁排序](/Users/hcchien/code/Ansible/ansible_node/app/lib/screens/home_shell.dart:720)。

## 安全性：已確認的優點

1. 硬體身分已有不可匯出的 P-256 路徑，備份 UI 明確拒絕匯出硬體帳號的 raw key；此次對應測試通過。Windows/Linux 有明示 reduced-trust 的方向，不能和硬體平台做相同保證。
2. 私人或 local-only 內容在內容發布服務有拒絕分發的判斷；私密看板有硬體金鑰協議與加密服務。此次測試支持這些指定路徑，而非所有資料流。
3. 同步授權採 DID 範圍、固定 60 秒、前景生命週期的窗口，保留每次操作的簽章。這是降低反覆 Face ID 干擾的可用基礎。
4. 公開憑證展示有選擇與狀態模型，Relay 看板 JWT-VP 驗證有 issuer、holder、audience、nonce、期限與狀態檢查；不能因舊 Wallet 路徑較弱而否定新路徑。
5. 遠端 AI 對私人或敏感內容要求明確同意；Web server 有 CSP/focus 樣式，Web session 以 cookie 和範圍授權管理。
6. 憑證 payload 以 secure-storage 引用保存；Messenger 本文與 session state 有 secret-store 間接層。SQLite 未整庫加密不等於所有秘密都以明文放在 SQLite。

證據：[硬體金鑰](/Users/hcchien/code/Ansible/ansible_core/did/lib/src/identity_key.dart:61)、[備份拒絕](/Users/hcchien/code/Ansible/ansible_node/app/lib/screens/identity_backup_screen.dart:118)、[同步窗口](/Users/hcchien/code/Ansible/ansible_node/app/lib/services/sync_authorization_controller.dart:63)、[內容發布](/Users/hcchien/code/Ansible/ansible_node/app/lib/services/content_publication_service.dart:153)、[看板 VP](/Users/hcchien/code/Ansible/ansible_relay/phoenix/lib/ansible_relay/forum_host/board_vp_verifier.ex:15)、[AI policy](/Users/hcchien/code/Ansible/ansible_node/app/lib/services/ai/ai_privacy_policy.dart:15)。

## 安全性：需修正的具體問題

### S1．AppView 的「獨立驗證」仍依賴上游提供的身分資料與收據 — P0

**已本機重現。** `Folder.verify/1` 在 Web proof 分支，只檢查幾個欄位、operation hash，以及 payload 自帶公鑰簽署的主機收據。沒有在這條分支完整重驗 WebAuthn assertion、可信 credential delegation、RP/origin 或主機收據金鑰來源；也沒有逐項確認實際投影 payload 等於 operation 所授權的內容。

本機 probe 使用原始函式的重新命名副本，只將 private verifier 暴露給測試，沒有更改判斷邏輯。結果：

```text
web receipt with no actual WebAuthn assertion and mismatched body: {:ok, nil}
control without web proof: {:error, :bad_signature}
arbitrary DID with self-supplied signing key and no anchor: {:ok, nil}
```

最後一項顯示一般簽章路徑也只驗「此訊息對這把上游給的公鑰成立」，未自行證明這把公鑰屬於該 DID。`anchor_expires_at` 缺失或不能解析時會被接受，Relay `attach_public_key` 目前沒有帶該欄位。

**威脅條件：** 上游 firehose、Relay、資料庫或匯入路徑被竄改時，AppView 的再驗證不能充分阻擋冒名投影。這不是「任意訪客已可經正常 API 偽造發文」的證明；Relay 的入口另有授權與驗章。

**修改：** 解析並驗證 DID genesis/rotation/recovery 授權鏈；按操作發生時間解析有效作者金鑰；重驗 WebAuthn 原始 assertion 與 DID 簽署 delegation；將投影內容從已驗證 operation 決定性產生，拒絕不一致欄位。主機收據保留為接收證明。

**驗收：** 自選公鑰＋他人 DID、假的 UV 布林值、未知 receipt key、改 body/visibility/op_type、過期或撤銷 delegation 一律拒絕；合法金鑰輪替前的历史操作仍能驗證。不可只增加「以現在時間判斷 anchor 到期」而破壞歷史重播。

證據：[驗證入口與 Web proof](/Users/hcchien/code/Ansible/ansible_appview/phoenix/lib/ansible_appview/ingest/folder.ex:278)、[anchor 接受缺值](/Users/hcchien/code/Ansible/ansible_appview/phoenix/lib/ansible_appview/ingest/folder.ex:348)、[Relay 附加欄位](/Users/hcchien/code/Ansible/ansible_relay/phoenix/lib/ansible_relay/web/controllers/ops_controller.ex:678)、[probe](/Users/hcchien/code/Ansible/docs/reviews/evidence/2026-09-07-elix/appview_verifier_probe.exs)。

### S2．Android SQLite 的備份排除目錄不符 — P0

**程式路徑與規則已交叉確認，尚未做 OS 備份抽取。** App 將 `ansible.db` 放在 `getApplicationSupportDirectory()`；鎖定版本 `path_provider_android 2.2.22` 的原生實作回傳 `PathUtils.getFilesDir(context)`。但兩套備份 XML 均只以 `domain="database"` 排除該檔與 WAL/SHM。

Android 的 `file` domain 對應 `getFilesDir()`，`database` domain 對應 `getDatabasePath()`。因此這些排除規則未覆蓋實際 DB 位置，OS 雲端備份或裝置轉移可能帶走本機內容、關係與 metadata。這不表示雲端業者已讀取資料，也不表示硬體私鑰能被匯出。[Android 官方備份規則](https://developer.android.com/identity/data/autobackup?hl=en)。

**修改：** 在 cloud backup 與 device transfer、舊版和新版 XML 中排除實際 `file` 路徑的 DB/WAL/SHM；或將不應備份的資料放進 no-backup 目錄。將內容備份與身分復原分開，提供使用者主動建立的加密資料備份。

**驗收：** 實際建置 APK 後核對合併 manifest，執行備份還原演練；確認 SQLite 和附檔不進入備份，同时使用者主動匯出的內容仍可還原。

證據：[DB 位置](/Users/hcchien/code/Ansible/ansible_node/app/lib/main.dart:292)、[舊規則](/Users/hcchien/code/Ansible/ansible_node/app/android/app/src/main/res/xml/backup_rules.xml:3)、[新版規則](/Users/hcchien/code/Ansible/ansible_node/app/android/app/src/main/res/xml/data_extraction_rules.xml:3)。

### S3．一般 Wallet OID4VP 路徑只有語法驗證，且沿用 raw-key signer — P1

**已確認實際 UI 呼叫。** Wallet 掃碼器預設建立 `Oid4vpPresentationService.forWallet()`。這裡注入 `SyntacticDataIntegrityProofVerifier`，只检查 proof 類型、suite、purpose 與字串前綴；狀態 resolver 固定回傳 `active`。`LocalVpProofSigner` 讀 PLC/legacy 私鑰，不使用硬體 DID signer。

後果有兩類：Wallet 端無法據此確定 issuer 簽章真實或已撤銷憑證的新狀態；純硬體帳號若沒有 legacy key，走這條路徑會出現 `missing_holder_key`。Verifier/Relay 仍應有自己的完整驗證，因此不能推論已可偽造真人資格。新看板 ES256 JWT-VP 路徑是另一套能力，應區別處理。

**修改：** 統一簽章能力介面，按 credential format 與 holder key 選擇正確 suite；接上 issuer proof 與 status 驗證；使用「有效／已撤銷／已過期／目前無法查證」，不要把查證不可用當有效。離線狀態快取政策需有時間與用途限制，避免每次出示都向 issuer 暴露行蹤。

**驗收：** 純硬體新帳號完成掃碼出示；錯 issuer key、偽造 proof、過期/撤銷、網路不可用都有正確結果；不得為通過舊流程補回可匯出的主私鑰。

證據：[掃碼器 wiring](/Users/hcchien/code/Ansible/ansible_node/app/lib/screens/wallet_verifier_scanner_screen.dart:76)、[factory](/Users/hcchien/code/Ansible/ansible_node/app/lib/services/oid4vp_presentation_service.dart:89)、[語法 verifier 與 signer](/Users/hcchien/code/Ansible/ansible_node/app/lib/services/oid4vp_presentation_service.dart:185)。

### S4．出示同意畫面沒有從「實際要送出的資料」產生 — P1

UI 顯示 request 要求的欄位，VP builder 卻嵌入整張 credential JSON 或 compact JWT。即使憑證內不含禁止的原始身分資料，仍可能附帶國籍、憑證識別、有效期間等超出使用者看到的要求。這是欄位告知與最小揭露的缺口，不是已證明送出了原始證件。

`client_id` 和 HTTPS `response_uri` 主要從 QR 取得；有效 HTTPS URL 不等於驗證方身分已被信任。畫面應區分已驗證驗證方與未驗證請求者，列明實際接收網域。

**修改：** 先選定憑證並建立待送 envelope，再從相同資料生成同意摘要，標出必要與額外資料、用途與接收方。採用真正支援的 selective disclosure，或明確說明會提供整張最小化憑證；不可把普通 JWT 說成零知識出示。

**驗收：** 顯示欄位集合等於實際出站 payload 的資料集合；來源、額外 claims、holder 關聯性可理解；跨網域 response endpoint 有符合所支援 OID4VP profile 的綁定檢查。

證據：[同意畫面](/Users/hcchien/code/Ansible/ansible_node/app/lib/screens/wallet_verifier_consent_screen.dart:119)、[整張 VC 封装](/Users/hcchien/code/Ansible/ansible_core/vc/lib/src/vp_builder.dart:43)、[請求解析](/Users/hcchien/code/Ansible/ansible_node/app/lib/services/oid4vp_request.dart:117)。

### S5．「可復原」標示只代表曾生成備份 — P1

備份 blob 生成後立即呼叫 `markBackupCreated()`，早於使用者實際另存或驗證備份。readiness 使用一組全域偏好鍵，沒有 DID／key epoch 範圍；畫面則顯示「可復原：已備份」。這不能證明備份仍存在、密語正確、對應目前身分或可完成 Relay 復原。

**修改：** 分開顯示「尚未設定／復原資料已產生／已確認保存／已完成演練」。依 DID 與復原方法綁定，硬體帳號呈現可用的復原碼、可信裝置與等待條件；另列「本機內容備份」狀態。

**驗收：** 只按生成不顯示已驗證可復原；切換帳號與輪替金鑰不沿用錯誤狀態；演練不消耗唯一正式復原碼或更動現有主金鑰。

證據：[生成即標記](/Users/hcchien/code/Ansible/ansible_node/app/lib/screens/identity_backup_screen.dart:127)、[全域偏好鍵](/Users/hcchien/code/Ansible/ansible_node/app/lib/services/recovery_readiness_store.dart:54)、[顯示文案](/Users/hcchien/code/Ansible/ansible_node/app/lib/screens/settings_home_screen.rows.dart:568)。

### 需要持續驗證的安全面

| 面向 | 判斷與後續 |
|---|---|
| 本機資料保護 | 主 DB 沒有整庫加密；先完成資料分類、OS file protection 與備份矩陣，再決定欄位或整庫加密。不能用硬體 signing 保證本機筆記機密性。 |
| 新政府文件/憑證 | 本機修改已有 MyData 保護目錄、狀態與來源區分；需實測下載暫存清理、取消流程、原始文件保存、外傳 envelope 與使用者同意。不把本機匯入、驗證政府簽章、Elix 衍生簽發稱為同一件事。 |
| 聯邦 | Nostr/AP/AT bridge 仍是不同完成度；對外公開/未列出都不能視為私密。金鑰 custody、撤銷、刪文傳播、重試與失敗狀態應按協定呈現。 |
| 匿名與關聯性 | 穩定 DID、公開追蹤、反應 attribution 能形成關聯圖；平台不收真名不等於匿名或不能被跨文章連結。若需要板內化名，必須使用真正隔離的 identifier 與 metadata 邊界。 |
| 真人與內容可信度 | 真人驗證降低部分大量假帳號成本，不能證明內容正確，也不能完全排除受控真人帳號。不要宣稱「沒有機器人」。 |
| 治理 | 既有 reason-coded moderation 與本機保留方向值得保留；需補驗封鎖/靜音對搜尋、通知、引用、聯邦內容的一致效果，以及申訴與退出流程。 |
| 營運/供應鏈 | 本次未檢查雲端 IAM、正式部署 revision、金鑰管理、備援恢復、依賴 CVE 全清單、壓測或 incident 演練；不能從單元測試推論這些已就緒。 |

安全驗收框架可使用 [OWASP MASVS](https://mas.owasp.org/MASVS/) 的儲存、密碼、認證、網路與隱私面向；這是補齊測試的依據，並非本報告授予合規認證。

## 功能完整度與使用者需要

| 使用者任務 | 目前證據 | 最需要的修改 |
|---|---|---|
| 不註冊先看看 | 公開 Web 有真實討論與看板 | 清楚說明這是公開動態；不要顯示假的「我的訂閱」。 |
| 找人、找板、加入討論 | App 有 Discover/搜尋/訂閱與公開檔案狀態；Web 有看板清單 | 補齊 Web 搜尋、Discover、通知導覽；支援分享連結到達後接續原任務。 |
| 發文、回覆、反應 | 服務與 Web/App 測試已存在，反應 attribution 測試通過 | 統一各種發布狀態、失敗重試、身分與受眾提示；不要把儲存當已公開。 |
| 理解「別人看不看得到我」 | App `PublicProfileStatusCard` 已有真實索引查詢及狀態測試 | 將相同狀態帶到編輯完成、首次公開發文、同步頁；索引失败不能推論使用者選擇隱私。 |
| 在手機與電腦之間繼續 | Web 是 App 核准的 scoped session；原生裝置間 QR 是 recovery/re-anchor | 清楚區分 Web 登入、原生裝置加入、復原。一般同 DID 同時使用需要獨立裝置授權模型。 |
| 遺失手機後回來 | 已有復原、等待/否決、硬體 key replacement 實作 | 提供易懂的復原中心與演練；告知身分復原不代表本機筆記、附件與私密歷史全部回來。 |
| 使用特定資格看板 | 有 board policy / VP 路徑，另有政府憑證擴充 | 到受限制行動才提示「需要哪種資格／為何／誰驗證／可用替代方式」。 |
| 維護社群 | 有檢舉、鎖文、移除、原因與通知 | 主持人任務佇列、規則可見性、申訴、退出與跨來源 moderation 語義。 |
| 讓外部朋友加入 | Web 有內容與登入，但手機 QR 流程受阻 | 同機「開啟 Elix 核准」、未安裝導引、核准後回原文；不要求使用者拿第二台裝置。 |
| 讓社群長期有價值 | 首頁抽樣可見內容與測試文，作者顯示集中 | 招募少數有真實問題的社群、穩定主持人與回覆節奏；抽樣不足以推算 DAU 或全網用戶結構。 |

產品層面的推論：目前最影響一般使用者的不是協定數量，而是「這裡有誰／我能做什麼／做完成功了嗎／下次還能回來嗎」。政府憑證、Issuer 管理、AI、聯邦屬於不同使用情境，適合漸進揭露；既有設定頁將 issuer 工具折疊的方向應保留。

## UI/UX：本次即時看到的問題

### U1．Web 搜尋是假控制項，Discover 與桌面通知仍不可點 — P1

桌面頂部外觀像搜尋框，但 DOM 是 `div role="search"` 加 `span`，沒有 input。左側 Discover 與 notifications 被標記 `upcoming: true`，即使已存在 `#/notifications` 路由；手機底部通知卻可點。這是同一產品內的能力不一致。

**修改與驗收：** 接上真實搜尋頁與可操作輸入；有功能的導覽全部連通；沒有的功能清楚標示或收起。以鍵盤與觸控實際完成搜尋，不只測試文字是否出現在 HTML。

證據：[搜尋元素](/Users/hcchien/code/Ansible/ansible_distribution_frontend/src/forum_shell_renderer.mjs:68)、[停用導覽](/Users/hcchien/code/Ansible/ansible_distribution_frontend/src/forum_page_renderers.mjs:1510)、[即時公開首頁](https://elix.cool/)。

### U2．公開來源被說成「已訂閱」，唯讀使用者卻看見「可發文」 — P1

未登入首頁顯示「已訂閱看板 · 4」，但 renderer 使用的是 `viewModel.boards`，不是使用者 follow 集合；同時頂部寫匿名唯讀，看板旁寫可發文。後者可能是看板政策，不是當前使用者權限，但目前沒有說清楚。

**修改：** 匿名顯示「公開看板」，真正訂閱才進「我的看板」；「允許發文」與「你可以發文」分開。首頁標示來源和排序，不暗示匿名訪客已有個人化選擇。

證據：[看板欄來源](/Users/hcchien/code/Ansible/ansible_distribution_frontend/src/forum_page_renderers.mjs:1533)、[公開首頁](https://elix.cool/)。

### U3．手機登入要求掃自己螢幕上的 QR — P1

390px 實測產生 QR 後，頁面提供 QR 與「我已在 app 核准」，沒有可點的「開啟 App 核准」。程式持有 `deepLink`，但此渲染路徑只用它產生 QR。尚未看到未安裝者可直接使用的安裝與回原任務引導。

**修改：** 手機優先顯示「開啟 Elix 核准」，桌面顯示 QR；保留 host/origin allowlist、期限、單次 challenge 與撤銷能力。核准後回到原本想回覆的討論，不只回首頁。

證據：[QR-only rendering](/Users/hcchien/code/Ansible/ansible_distribution_frontend/src/forum_page_renderers.mjs:2089)、[登入頁](https://elix.cool/#/login)。

### U4．隱私承諾過度絕對，部分文案仍是工程描述 — P1

即時首頁顯示「不上雲、不索引、不分析」，然而使用者明確公開的內容本來就經 Relay/AppView 分發與索引；現行實作也支援自選遠端 AI。應清楚限定哪些資料預設留本機、哪些在同意後外傳。

建議主文案：「私人內容預設留在你的裝置。你選擇公開的內容會送到所選服務，並可能被搜尋或轉載。」發文提示改成「寫一則短文，或到看板開始討論」；權限清單把 `forum:edit/delete/react` 翻成使用者動作。`key material`、Relay、VP 等資訊放入詳情。

證據：[目前文案](/Users/hcchien/code/Ansible/ansible_distribution_frontend/src/web_i18n.mjs:552)、[隱私宣稱](/Users/hcchien/code/Ansible/ansible_distribution_frontend/src/web_i18n.mjs:580)、[登入說明](/Users/hcchien/code/Ansible/ansible_distribution_frontend/src/web_i18n.mjs:859)。

### U5．版面有可測量的閱讀與操作成本 — P1/P2

- 320px 首頁 `scrollWidth == innerWidth == 320`，此次沒有橫向溢位；不要將窄版面一概說成壞掉。
- 手機底部導覽文字為 8.5px，連結區域約 72×39px；可點區域不必然違反 WCAG 24px 下限，但字體閱讀成本高，可採用較大的文字及 44–48px 產品目標。
- 主發文 FAB 為白色符號搭配 `rgb(154,192,46)`，對比計算約 2.11:1。應改用深色符號或調整綠色，以檢驗必要圖示 3:1 的非文字對比要求。
- 作者連結約 12.5px 高、頁尾連結約 11px 高；需要評估實際相鄰距離與 WCAG 例外，不能只憑高度判定所有連結違規。
- 桌面首頁 PK pill 被拉成長條，手機則較正常；徽章應只包住內容。小字 PK 也應有清楚的語義說明，區分簽章、保管模式、真人資格。
- 卡片顯示長 handle 和較多狀態、短內容之間留有較大空間；建議用「顯示名稱 → 內容 → 簡短時間／互動」建立閱讀順序，完整 DID 放詳細資訊。

以 [WCAG 2.2](https://www.w3.org/TR/WCAG22/) 的對比、reflow、focus 不被遮擋和 target size 作為驗收基準。本次不是完整 WCAG audit；仍需鍵盤、VoiceOver/TalkBack、200% 字體、暗亮模式、reduced motion、鍵盤彈出後的操作測試。

## 建議的核心使用流程

**新使用者：** 先看公開內容 → 找到有興趣的板 → 需要互動時建立身分 → 選擇追蹤（可跳過）→ 第一則回覆 → 看见「已送達／待同步」→ 提示設立復原方式。沒有資格需求時不要求護照、自然人憑證或了解 DID。

**公開發布：** 編輯 → 選受眾與目標 → 預覽外傳資料 → 簽署 →「已存本機」→「服務已接收」→「已出現在公開頁」。可把中間狀態收合，但不能以單一「成功」掩蓋同步或索引延遲。

**驗證：** 在需要資格的動作上解釋要求 → 選擇已有憑證或可用取得方式 → 顯示實際出示內容與驗證方 → 完成 → 返回原動作。拒絕提供仍可回到不需資格的路徑。

**跨裝置：** 介面上明確區分「授權此瀏覽器」「加入日常使用裝置」「復原遺失身分」。加入原生裝置應用每裝置硬體金鑰、限權 delegation、可單獨撤銷與私密資料金鑰重包裝；這是需正式設計的功能，不可直接改 recovery 文案達成。

**設定：** 第一層聚焦公開個人檔案、通知、內容備份、身分復原、隱私與發布；憑證簽發、主機管理、協定 bridge、AI provider 設定保留為進階區。Mobile/Desktop/Web 應共用相同的狀態語義，版面可依裝置調整。

## 修改順序、完成條件與需求驗證

| 階段 | 修改範圍 | 可檢驗的完成條件 |
|---|---|---|
| 第一階段：安全邊界 | S1 AppView 驗證鏈、S2 真實備份目錄；同步處理 S3/S4 Wallet 契約 | 攻擊型反例拒絕、合法歷史 replay 通過；Android 備份抽取沒有 DB；硬體 Wallet 能完成正確出示。 |
| 第二階段：第一個有價值的互動 | U1 搜尋/導覽、U2 訂閱語義、U3 同機登入、U4 文案、發布狀態 | 沒有背景知識的使用者能從分享連結找到板、登入、回覆，並說對誰看得到內容。 |
| 第三階段：能安心回來 | S5 復原中心、資料備份分離、通知可達、斷線重試、狀態一致 | 換機演練、撤銷單一 Web session、斷網重開草稿、通知返回原文均有真實證據。 |
| 第四階段：平台品質 | Mobile/Desktop/Web 無障礙、共用文案與語義、格式相容矩陣 | 320px/390px/桌面、200% 文字、暗亮模式、鍵盤與讀屏流程逐項通过。 |
| 第五階段：需求證明後擴充 | 原生多裝置、更多政府憑證、聯邦、AI | 每項對應明確目標使用者與任務；具備資料流圖、威脅模型、退出方式與量測方法。 |

不預設開發工時：S1 涉及跨服務信任契約，原生多裝置更涉及身分授權與資料密鑰，不能承諾幾個畫面修改即可完成。

建議以少量真實使用者做任務測試，以下是驗證目標，不是既有研究結論：

| 對象 | 測試任務 | 應觀察的結果 |
|---|---|---|
| 一般參與者 | 從朋友連結進來，找到討論並回覆 | 任務成功、途中放棄點、是否理解登入需求 |
| 重視隱私者 | 寫私人筆記，再公開另一則內容 | 能正確指出外傳內容、接收服務和可見受眾 |
| 不熟技術者 | 設定復原，解釋手機遺失後怎麼辦 | 能區分身分復原和資料備份，不把 QR 當根金鑰副本 |
| 管理員 | 設定發文資格、處理檢舉、回覆申訴 | 能理解規則範圍、處置原因與使用者退出權 |
| 多裝置使用者 | 手機授權電腦、查看與撤銷 session | 撤銷效果明確、不必複製主私鑰 |

產品量測先選「首次有意義互動成功率」「公開／私人受眾理解率」「首次回覆等待」「復原設定完成與演練成功」「同步失敗後可自行完成重試」。使用明確同意的研究與必要的匿名聚合；不要為留存追蹤新增跨裝置行為識別。營運儀表板現有計數不等於已滿足任何新量測的隱私條件。

## 本次驗證記錄

- `ansible_distribution_frontend`: `npm test` 成功；輸出有 129 個 `ok` 記錄（不是宣稱 129 個獨立安全情境）。
- Flutter 第一組 6 檔案共 25 個案例通過：identity backup、sync authorization、content publication、private-board crypto、recovery wizard、Discover subscription。
- Flutter 第二組 6 檔案共 33 個案例通過：OID4VP request/presentation、VC presentation、public-profile status、notifications、reaction bar。
- Issuer：`go test ./internal/vc ./internal/provider ./internal/api` 三個 package 通過。
- AppView verifier probe 成功執行，結果見 S1；只驗函式邊界，未寫入資料庫。
- AppView 6 個、Relay 9 個所選 DB 測試未能驗證：本機 PostgreSQL 回傳 `FATAL 28000: role "postgres" does not exist`。這是測試環境阻擋，不是已證明 15 個產品功能錯誤。
- Web 公開首頁及登入頁以桌面、390px、320px 檢視；產生登入 QR 後未核准，結束時還原瀏覽器 viewport。

原始測試記錄：[Web](/private/tmp/elix-audit-frontend.log)、[Flutter 25](/private/tmp/elix-audit-flutter.log)、[Flutter 33](/private/tmp/elix-audit-flutter-extra.log)、[Issuer](/private/tmp/elix-audit-issuer.log)、[AppView probe](/private/tmp/elix-audit-appview-probe.log)、[AppView DB blocker](/private/tmp/elix-audit-appview.log)、[Relay DB blocker](/private/tmp/elix-audit-relay.log)。暫存記錄可能被系統清理；報告中的結論與 probe 已另存於 repository 的 review 文件。

本報告沒有沿用舊報告中「完全沒有復原／分享／搜尋／合規欄位」的結論。這些能力已有不同程度實作，真正需要處理的是完整性、安全契約與使用者流程是否一致。
