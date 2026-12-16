# Elix P2 驗收紀錄

2026-12-15。本機合成資料，未部署或收案。依 [PRD `8、`12](../../docs/superpowers/specs/2026-12-15-elix-consensus-and-disagreement-prd.md) 及 [P1 內測邊界](../consensus_p1/README.md)。[試辦手冊及評分工具](PILOT.md)涵蓋 17、18 和 TG07。

<a id="p2-15"></a>
## 15　公共審議

| `8 情境 | 自動化證據 |
|---|---|
| Lv.0 提案、千票干擾 | [分類測試](../consensus_p0/analysis.test.mjs)固定兩組強驗證回應後加入千票，逐項比較 |
| 跨端唯一票、最後一票撤回 | [Chrome](../consensus_p1/e2e.mjs)與 [Dart](../../ansible_node/app/tool/consensus_p1.dart)同帳號改答。[計票測試](privacy.test.mjs)驗證回覆、讚及撤回不增加人數 |
| 轉移、到期、停權、重登入與升級 | [資格生命週期](../../ansible_relay/phoenix/test/v3_qualification_lifecycle_test.exs)、[舊帳號失效](../../ansible_relay/phoenix/test/v3_verification_handoff_test.exs)、[Relay](../../ansible_relay/phoenix/test/consensus_test.exs)檢查重新確認、本人重新授權、撤銷後快取消失 |
| 失衡、未分組、改答 | 分類測試及[雙樣本 SSR](privacy.test.mjs)，檢查只有同側、低覆蓋、未分組、跳過及撤回 |
| B=40、歷史中位數 10 | Relay 模擬時鐘檢查 39/40、冷啟動 59/60、24 小時解除和重新觸發。判定函式只接收時間，不讀選項 |
| 小樣本和差分 | N=29、E=29、單側 9、兩樣本相減剩一人，SSR 無數字或共識。120 位加密案例確認單票變更保留舊安全版、撤回立即失效。舊版 426、矩陣匯出 403、私有回應 no-store。捕捉 Relay 測試日誌檢查合成文字、參與鍵、密文、權杖 |
| 關閉競爭、跨板與舊工作 | 不信任來客端等級，跨板拒絕。於重算後、寫回前阻塞工作，另一請求先撤回，恢復後驗證快照及快取皆零。停板後模擬截止第 91 天，回應與金鑰檔已消失 |
| 負載 | 見 16 |

Chrome 實際 Tab、Enter 完成三題，檢查無障礙樹、焦點、描述及隱藏結果。[Flutter 語意測試](../../ansible_node/app/test/consensus_test.dart)確認題幹與按鈕可讀。仍缺實機 VoiceOver/TalkBack、正式驗證服務、金鑰權限及備份銷毀、代理日誌與快取的獨立複驗。15 保留待驗收，禁止據此開始 18。

<a id="p2-16"></a>
## 16　負載與回退

Apple M5、10 核、32 GiB、本機 PostgreSQL 18.4、Node 26.7、Phoenix MIX_ENV=test，統計服務獨立 Unix socket。Ecto SQL Sandbox 共用測試交易。使用 10,000 組合成帳號有效授權、200 句普通陳述及 1 題立場。每人 50 筆，含立場、30 句共同題及 19 句輪替題，共 500,000 筆有效 X25519 封包。批次建立資料，時間不含建檔。透過正式重算路徑解密、分類、差分抑制、資格複核及寫入快照。

| 版本 | 完整重算 | 讀取 p95 | 最大讀取 | 觀察 |
|---|---:|---:|---:|---|
| 首輪 | 37.091 秒 | 39.195 ms | 42.081 ms | 統計過程占用資料庫連線，監控查詢排隊逾時 |
| 解密移出交易後 | 38.520 秒 | 41.127 ms | 43.457 ms | 重跑未出現查詢逾時，兩項均達標 |

每輪同時放行 50 個任務，共三輪 150 次。計時範圍包括本機 Plug 路由、資料庫、序列化與測試端解碼，每次確認 ready、10,000 人、200 句。取排序後第 143 筆。測量已發布的 GET report，未包括外網、代理、冷啟動、連續寫入下的吞吐量或完整詳情頁。快照若持續遭新寫入取代，仍需觀察重試延遲。統計傳輸上限調為 192 MiB，測試只證明此工作量。

[遷移](../../ansible_relay/phoenix/priv/repo/migrations/20261215000002_consensus_cache.exs)新增受限快取與資格異動失效觸發器。watch 欄位為 Relay 授權索引，不對外提供，於失效或到期刪除。公開端只選取指定樣本的安全報告。讀取檢查看板政策、最早有效期。沒有快取時重新對帳。重算寫回再次確認資料版本、板規與資格，陳舊結果捨棄。部署前須先遷移，回退程式後才能移除觸發器。

### 值班操作

在所有 Relay 實例套用相同設定。以下每項均經隔離測試，未切動正式站。切換環境變數須依平台重啟並確認舊實例已退出。

| 操作 | 預期 |
|---|---|
| `CONSENSUS_PAUSE_CREATE=1` | 禁建題，原題可投 |
| `CONSENSUS_PAUSE_RESPONSES=1` | 停止取投票公鑰、投票、提案及回覆，仍可撤回 |
| `CONSENSUS_PAUSE_PUBLISH=1` | 停結算與新快照，安全閱讀及撤回保留，90 天清除仍運作 |
| 暫停發布後由受權操作員在 Relay console 呼叫 `AnsibleRelay.Consensus.purge(board_id)` | 清該板報告、快取及舊快照。保留防差分所需加密計數。先確認影響範圍，已過銷毀期的資料無法重算 |
| `TASTE_PAUSE_MATCHING=1` | 候選為空、顯示停用，保留一般文章與作者撤銷路徑。審議報告值和快取未變 |
| 移除 `TASTE_ASSIST` | 兩端下次載入沒有分類範例，仍可手動選擇 |

事故紀錄限時間窗、版本、功能、原因及處置。不要貼出日誌原文、帳號、文字、參與鍵或封包。先停發與清除，隔離環境修正重測，確認資格與刪除完成，再移除停發設定並驗證新快照，最後恢復收件。不要撤掉整個看板來代替分項停用。

[Prometheus 指標](../../ansible_relay/phoenix/lib/ansible_relay/metrics.ex)不含使用者標籤。監看 elix_consensus_read_seconds 的五分鐘 p95 是否超過 0.5 秒、elix_consensus_snapshot_seconds 是否超過 300 秒、elix_consensus_failures_total 是否增加。正式告警接收者及外部監控未配置。

<a id="tg06"></a>
## TG06　隱私與操縱

[Chrome 操作](../taste/browser.mjs)實測分域關注、切換帳號、單域清除、撤銷後重新載入、離線隱藏、登出移除原文、獨立關閉。紀錄 mock 請求方法、參數及瀏覽器主控台，未見合成私人字串，讀者只發公開 GET，無審議端點或 local/session storage 寫入。Relay 用過時版本嘗試覆寫已撤銷附件回 409。一般閱讀仍可用。

[JS](../taste/taste.test.mjs)與 [Flutter](../../ansible_node/app/test/taste_test.dart)共用 Alice/Bob、2/2 至 7/10、3/10、目標排除、分店與翻拍、封鎖、合作及複核案例。100 次重寫仍只有一項證據。理由必須逐方確認。公開分享連結只含板與文章識別，個人匯出另由本人主動操作。仍須複驗正式分享預覽、跨裝置並行撤銷、App 實機離線與代理日誌。TG06 未核放真人資料。

**2026-12-15 追加複驗**　Chrome 以兩個共用偏好的面板測試。清除本領域後另一面板立即收合，目標歸零，移除元件後不留表單，頁面無未捕捉錯誤。Flutter 取消評價再選取不復活舊理由。Widget 測試驗證 inactive 時隱藏，恢復時重讀授權。確認對話框開啟後若版本或帳號改變，原確認失效。詳見 [P4 共用合成案例與重跑指令](../elix_p4/README.md)。上述測試未取代實機及部署環境驗收。

<a id="tg08"></a>
## TG08　端上原型

`TASTE_ASSIST=1` 才隨該領域公開目錄配送[固定標註範例](../../ansible_relay/phoenix/priv/taste_examples.json)。[Web](../../ansible_distribution_frontend/src/taste_assist.mjs)及 [Dart](../../ansible_node/app/lib/services/taste_assist.dart)只在作者貼上自選片段並點擊後，於本機以相鄰雙字組 Dice 相似度比對。限定有完整片語且只命中一個例子，遇否定、反諷線索、意義混合或缺少模型時保留手動輸入。僅供實驗，無法涵蓋任意反諷。對象及整體評價由本人選擇。

[九組共用案例](../taste/assist.json)含「魚很新鮮，可惜太吵」、正反混合、反諷、無依據與無模型。兩端畫面分別採用及拒絕一項，確認只有採用項改變、操作期間無請求。草稿不進公開預覽、配對或推論服務。真人使用另須專項驗收。

## 重跑

沿用 P1 的隔離資料庫、Flutter 依賴、Chrome 與 NODE_PATH。使用專用空白測試庫，勿對正式資料執行。先套用三個審議與品味相關遷移。

```bash
node tools/consensus_p0/validate.mjs
(cd tools/consensus_p0 && P0_CHROME=1 node --test *.test.mjs)
node --test tools/taste/*.test.mjs tools/elix_p2/*.test.mjs
node tools/taste/browser.mjs
(cd ansible_distribution_frontend && npm test)
(cd ansible_node/app && flutter test --no-pub test/{consensus,taste,deliberations_screen_style}_test.dart test/v3_*test.dart)
cd ansible_relay/phoenix
MIX_ENV=test mix ecto.migrate
CONSENSUS_CHROME=1 mix test test/{consensus,v3_direct_content,v3_hosted_custody,v3_passkey_auth,v3_verification_handoff,v3_qualification_lifecycle,forum_host_deliberations}_test.exs
CONSENSUS_LOAD=1 mix test test/consensus_test.exs --only test:"test P2 full encrypted workload"
```

結果為 21 份 schema、P0 20 項、品味 32 項、P2 5 項、Relay 42 項及獨立負載 1 項、Flutter 125 項通過。Web npm test、Chrome 操作及異動 Dart 靜態分析通過。

## Constitution Review

沿用[工程憲章](../../docs/superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)及[合規缺口](../../docs/superpowers/specs/2026-05-24-engineering-constitution-compliance-review.md)。未改託管身分、驗證服務、公開閱讀或外部主機範圍。快取僅限 Relay 查授權，統計仍無 DID，無新增身分去重碼。個人偏好和未採用建議不外送。合成測試不構成正式合規或擴大試辦的批准。
