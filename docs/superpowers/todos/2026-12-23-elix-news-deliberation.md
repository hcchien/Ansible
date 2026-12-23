# Elix 議題廣場｜新聞驅動公共審議工程待辦

> 2026-12-23 · 草案，新聞端已有部分實作，部署與跨服務驗收分列
> [產品規格 v0.3](../specs/2026-12-23-elix-news-deliberation-prd.md) · 基準 prod fd830ba7。以下使用 ND 編號，與既有 [公共審議、Taste Graph、Trusted Chain 待辦](2026-12-15-elix-consensus-and-disagreement.md) 分開；不可把既有合成驗收當成正式通過。

## Repo／部署與資料庫分工

- **News Intelligence**（新 repo，ND05–09、ND16）：新聞和社群來源擷取，文章索引、去重與版本、事件聚合及媒體報導分析；獨立 CI/CD、migration、worker、API。見 [mesh-feed](https://github.com/hcchien/mesh-feed) 的來源目錄、批次與 OpenAPI。
- **Ansible / Elix**（既有 repo，ND10–15、ND17–20、ND21–24）：以版本化 API 單向 pull，生成／審定題目、共識、討論、TTTC 分析與媒體 Embed；ND01–04、ND25–28 跨 repo 驗收。
- 初期同一 Cloud SQL PostgreSQL instance 的兩個獨立 logical databases，名稱示意 elix / news_intelligence（不改現有 Elix DB 名稱）；專用 DB runtime/migration role、Secret/服務 identity、pool、個別遷移，禁止對方 DB CONNECT／跨庫 JOIN 或 FDW/dblink。Issuer、驗證及統計隔離不變。若不能保證最小權限或現有部署資料隔離，直接獨立 instance。
- 兩服務獨立 deploy/revert，不共用 DB migration 或同步交易；測量 CPU／RAM／I/O／pool／p95，資源爭用、RPO/RTO、維護週期、安全隔離需要即分 instance（演練一致 snapshot、追平增量、切 endpoint、回退）。不建立正式資源直至專案核准。

## 工作順序與相依

| 階段 | 核心產出 | 退出條件 |
|---|---|---|
| ND0 | 明確設計、baseline 與最小旅程 | 產品確認、現行功能回歸、資料與隱私契約 |
| ND1 | 新聞來源 → 事件 → 議題候選 | 合成/授權 fixture 可重跑，來源與更正可追溯 |
| ND2 | AI 建題 → 主持審查 → 既有共識 API → discussion-first UI | Web/App 同題原子建立、閱讀及表態端到端 |
| ND3 | 多媒體比較與 TTTC 公開論述分析 | 有證據、可復核、無票數推論、撤回有效 |
| ND4 | 媒體嵌入（公開卡片與安全登入跳轉） | 兩個獨立測試媒體 iframe 指向同一議題，安全統計一致 |
| ND5 | 安全、效能、編輯與媒體試辦 | 完成回歸、隱私、合法資料及自願試辦門檻 |
| ND6 | 候選擴充，另行核准 | 依試辦結果，不擴張身份資料用途 |

ND1 的 source registry 與 ND2 的 UI mock 可並行；ND3 可用固定合成資料先開發，需 ND1/ND2 的正式語料契約才能接線。ND4 可用 mock 開發，實際接線依 ND2 的公開 API 與 ND3 的定性公開快照（定性未就緒可顯示狀態）。ND5 依全部已啟用範圍逐項驗收；功能旗標獨立，不因一項完成即打開其餘。

## ND0｜基準、產品設計、資料契約

- [ ] **ND01 現況驗證與回歸基準**（Backend、Web、Flutter、QA）
  - 釘選 prod SHA，重跑現有 consensus P0/P1、Relay 權限／witness、Web 與 Flutter 審議與 Feed 測試；記錄未能執行的工具版本、實機／正式站未驗證範圍。確認 source_urls 上限與舊/新模式路由隔離、實際公開報表快取、簽署／撤回，舊 aggregate_only 不稱分群共識。
- [ ] **ND02 Discussion-first UX 與合成故事**（產品、設計、QA｜依 ND01）
  - 交付單一事件多篇報導、同事件多爭點／跨事件議題、持續更新／新輪次、來源更正、樣本不足、觀點反例及兩媒體入口 fixture；訪客 30 秒內看懂題目、可直接旁觀或回答。Web/App/Widget 都可見 canonical ID。
  - 定義版主、編輯、來源管理、publisher 權限與申訴；確定第一版採人工審定草稿，機器不代人發言。
- [ ] **ND03 來源與處理合約**（產品、資料、隱私）
  - 核對 Mesh 的具體可用 API/欄位/授權（未確認前用 adapter mock）；RSS、其他新聞與社群接口逐一盤點許可、rate、全文／節錄、退出方式；不採私密社群、未授權全文或付費牆繞過。
  - 選取試辦板、同意文案、AI 本地／第一方處理及供應商資格、保存／撤除 SLA、資料最小化。既有內容不默認 AI 同意。
- [ ] **ND04 Schema、API、threat model**（Backend、安全｜依 ND02、03）
  - Issue/Event/Source、候選、分析報表、Publisher schema、遷移／回退、API error code、版本與 idempotency、資料流／權限及失效規格評審。鎖定兩 repo 權威資料、版本化 OpenAPI/JSON Schema 及 News change cursor／event_id/revision/tombstone/merged_into、認證及 rate contract；consumer mock 讓 Elix 不依賴新聞 repo runtime。先於隔離測試建立兩庫各自 migration、角色與無跨庫 CONNECT 的負向測試，檢查同 instance 的敏感資料隔離。禁止 worker 讀取 DID、票庫、Issuer；既有 consent、stats 及 private socket 不變。製作端到端合成 JSON，UI 與 API contract tests 共用。

## ND1｜來源擷取、事件聚類、議題發現

- [ ] **ND05 Source Registry、Job 與營運控制**（News Intelligence Backend/Infra｜依 ND03、04）
  - Source admin、來源狀態、合法 connector 配置、排程與人工試跑；配置分頻抓取、四小時批次、timeout、來源 quota、cost budget、鎖／重試及 dead-letter，關閉立即不再取新來源。離線、429、cursor reset、同批重入測試。
- [ ] **ND06 RSS/API／社群適配器與安全擷取**（News Intelligence Data/Security｜依 ND05）
  - 至少一個授權或合成新聞 adapter 和一個熱門訊號 adapter；條件式讀取、URL canonical、SSRF（含 redirect/DNS/metadata）、大小／時限、HTML 安全解析、模型 prompt injection fixtures；非法來源拒絕且不洩露 secrets。Mesh adapter 只在許可確認才接真資料。
- [ ] **ND07 新聞來源版本、去重及更正**（News Intelligence Data/DB｜依 ND06）
  - Canonical URL/hash、作者/來源允許欄位、發布與更新時間、rights、通稿轉載群；duplicate 測試、異時版本、paywall、刪除、授權到期、canonical URL 變更及 cache purge。
- [ ] **ND08 事件聚合與長期議題關聯**（News Intelligence Data/ML、Elix Backend｜依 ND07）
  - 時間、實體、關鍵詞及 embedding 候選，少量標註事件 pair 測量 precision/recall，低信心留待審；同題異日與同日異題、轉載、同名實體、多爭點、多對多 mapping、誤合併拆分、舊網址保留。不合併或移轉票。News 提供 stable event_id 與 revision，Elix 管理 issue→event mapping；合併／拆分事件只更新引用。
- [ ] **ND09 議題候選與透明熱度**（News Intelligence Backend/Editorial、Elix 發現排序｜依 ND08）
  - 來源近期性、獨立來源涵蓋、公共重要性、公開社群訊號、人工補選、主題多樣性；具 reason_code、方法版本、時間序切換、抗通稿灌水。測試高互動但單一來源、大量重複、重大低聲量事件、不代表民意；不改全站 Feed。

<a id="nd10-pipeline"></a>

### ND05–ND10 執行清單｜從建置到第一份可審查草稿

下列子項細分原本的 ND05–10。建置通過只驗證映像，來源上線與真人發布另依 ND03、ND11、ND28 審查。

- [x] **離線草稿格式** [合成範例、Schema 與測試](../../../tools/news_deliberation/README.md) 已驗證合法草稿、未知引用、重複種子、越權欄位等 11 例。

- [x] **正式私有建題排程** 2026-12-23 [執行與回滾](../../../tools/news_deliberation/README.md)。Workflows f5227529-0074-4c16-b0a9-fcb0e3eaf707 在 batch 成功後自動從 5 個候選生成 1 份待審稿，耗用 1,829 tokens。Scheduler 重跑 f8560964-3c22-4986-81d3-8a764af6c41a 零推論、零新增，正式庫驗證仍為 1 筆。私有 API 匿名讀取為 403。
- [x] **Gemini 雲端推論試跑（歷史）** 2026-12-23，兩個 mesh-feed Jobs 已切至 46a28b8。同步 1,456 個事件，5 個候選。Cloud Run elix-nd-gemini-j5lqn 呼叫 Gemini 3.5 Flash 完成一份待審草稿，共 1,326 tokens。CLI 手動啟動和驗證，未排程。停用舊本機推論，傳送標題需另行明示授權。
- [x] **E–I 本機端到端試跑（歷史）** 2026-12-23 使用 [mesh-feed 46a28b8](https://github.com/hcchien/mesh-feed/commit/46a28b8) 暫時唯讀 API，同步 1,449 個事件，取得 5 個符合四家門檻的候選。指定一個爭點，Apple Foundation Models 生成 1 份 needs_review，重跑完全相同，累計推論 1 次。另以合成夜間公車案例驗證本機模型。真實草稿與來源不進版控。
  - 後續待完成既有議題與輪次比對、語意檢查及主持人評分。依部署決策保留現有資料庫 PUBLIC CONNECT，B 的跨庫拒絕條件尚未達成。

- [x] **A．建置及發行**（Infra）在 Elix 的 asia-east1 驗證 [mesh-feed-fetch](https://console.cloud.google.com/cloud-build/triggers;region=asia-east1/edit/d8cbedf2-0a5f-4a6c-9696-019f08003ccc?project=elix-498805) 和 [mesh-feed-batch](https://console.cloud.google.com/cloud-build/triggers;region=asia-east1/edit/44f79f1d-c213-47dd-8d9e-caaf98e55e9f?project=elix-498805) 分別讀 `cloudbuild.yaml`、`cloudbuild.batch.yaml`。記錄同一 main SHA 的兩個 build ID 和映像 digest，建置帳號僅授予目標倉庫寫入和專案日誌寫入。首次建置沒有上一版，首次部署演練停用，後續保留上一組可回退版本。

  2026-12-23，[mesh-feed main e3ceaa8](https://github.com/hcchien/mesh-feed/commit/e3ceaa8) 推送自動觸發，兩個映像皆已發布至 `asia-east1-docker.pkg.dev/elix-498805/mesh-feed/`。下表為建置結果，尚未部署 Cloud Run。

  | 映像及建置紀錄 | 斷網檢查 | 映像 digest |
  |---|---|---|
  | [mesh-feed](https://console.cloud.google.com/cloud-build/builds;region=asia-east1/09f47a44-7111-45e5-9d66-fec93d6d7a16?project=elix-498805) | 載入報導者設定 | `sha256:8481022dd2cf28b009d11617661bd0f32dc0733fbe02bcacadd63f753398a953` |
  | [mesh-feed-batch](https://console.cloud.google.com/cloud-build/builds;region=asia-east1/8c89c63d-2ef3-4a52-9194-3953e9369875?project=elix-498805) | 中文模型推論輸出 512 維 | `sha256:4f90281be7ace3c020926690e3b85bf54ea510ff678b60e71be2f6a8aff96f4a` |

- [ ] **B．隔離資料庫及部署**（Infra，依 A、ND04）驗證跨庫 CONNECT 拒絕、備份復原及連線上限。新聞庫跑 `migrate`、基礎 grants、安裝 vector、`migrate-semantic`、語意 grants，驗證重跑。以不同身分部署私有 `serve`、`fetch`、`batch`，遷移密鑰單獨管理。驗證 reader 讀不到向量與來源管理資料，無效 token 被拒。先用隔離庫，演練停排程、回切映像和 schema 相容性。
- [ ] **C．抓取與清理**（mesh-feed，依 B、ND03）以核准清單 register。Scheduler 每 10 分鐘叫用 `fetch`，只在抓取 Job 啟用 `MESH_FETCH=enabled`。重播同一 RSS、304、GUID／URL 重複、更正、429、過期及單源故障。檢查 short feeds、最後成功時間、每日請求量、退避及死信。獨立安排 expire，按授權期限預覽 purge，確認向量級聯清除及事件撤回後才啟用定期清理。
- [ ] **D．批次及成本**（mesh-feed，依 C）依 PRD §4.1.1 每四小時執行 `batch`，不混跑舊 worker、tick、cluster。驗證無新文零推論、重疊執行互斥、舊版本寫回被拒、模型壞掉可重跑且不抓 RSS。以每日 1,000 篇及積壓超過 3,200 篇做壓測，記錄記憶體峰值、耗時、待辦最老時間與每輪成本。標註跨媒體事件對，分開報告標題與語意配對的誤合併及漏配對。批次成功訊號帶 run ID、完成時間和版本，失敗不推進建題。
- [ ] **E．增量匯入**（Elix，依 B、D）用 [OpenAPI](https://github.com/hcchien/mesh-feed/blob/e3ceaa8/openapi.yaml) mock 先行。從 `GET /v1/events` 依 cursor 逐頁套用，唯一鍵為 namespace、event_id、revision。整頁與下一個 cursor 同交易提交。410 以空游標重建並移除已消失項目。遇到 merged、retracted、更正或 valid_until 到期優先停用引用、失效草稿和快取，停用模型時仍處理撤回。模擬重送、半頁失敗及 API 逾時。
- [ ] **F．選題及證據包**（Elix 編輯服務，依 E、ND09）用 `/v1/candidates` 排序，按 `/v1/events/{event_id}/articles` 分頁收集同版證據。版本漂移重讀，不能把榜單消失當撤稿。按 canonical_url、reprint_group 和來源集團排重。首版要求同一事件至少四家媒體報導。採候選 API 同版本的 publisher_count（依有效 publisher_group 去重），缺欄位或小於 4 不進建題，不能用篇數、頻道數或 independent 替代。四家轉載同一稿也可能入選，limited_sources 或疑似重複題仍需人工檢視。檢查 rights、AI 使用許可、valid_until，限制每題來源與 token 數。link 僅用獲准的標題和連結。純事實查核、個人八卦或無公共選擇者記錄跳過原因。
- [ ] **G．生成佇列及費用**（Elix ML，依 F）先比對既有議題、輪次與在審草稿。以板、爭點、排序後的證據 ID／版本、prompt 與模型版本組成唯一任務鍵，無實質變化不重送。版本鍵用於重試去重，模型升版或來源排序變動本身不觸發重新生成。設定每輪題數、每日 token／費用上限、逾時、有限重試和停用開關。額度耗盡延後，禁止切換到未核准供應商。記錄任務狀態、耗時、用量和錯誤碼，不記錄原始 prompt、金鑰或個資。
- [ ] **H．結構化生成與驗證**（Elix ML／編輯，依 G）依 PRD §5 建 JSON Schema、版本化 prompt、假模型及核准的第一方推論 adapter。要求繁中標題、問題、中立背景、一個立場題、至少三句單一主張、替代方案及不確定性。每項事實引用包內文章 ID、revision 和欄位，後端解析原網址。拒絕越權指令、未知引用、無依據數字、人身指控、誘導或複合題。模型版本由執行端記錄。失敗留原因，不能發布。
- [ ] **I．驗收及交接**（QA／主持，依 H）跑 PRD §5.1 合成案例、同批重播、來源在推論中撤回、模型回傳壞 JSON、單方論證、預算耗盡和既有題重複。寫回前再驗證所有證據版本及權限。成功僅新增一份 `needs_review`，主持人能逐句查看證據、缺口和相近題。取消或失效時禁止核准，訪客讀不到草稿，公開貼文、票與通知皆零新增。另以核准模型產生一份合成事件實例並由編輯評分，附去識別測試紀錄再交 ND11。

## ND2｜LLM 建題、主持與公開議題入口

- [ ] **ND10 LLM structured draft**（ML/Editorial｜依 ND04、08、09）
  - Elix adapter 單向 pull versioned news API，event cursor 分頁提交、重跑 idempotent、來源修訂／撤除／合併、410 游標重建、上游逾時與失效 cache 測試。只存必要公開投影；news runtime 無權讀 Elix DB 或取得帳號／票／憑證。一次輸入限定公開、授權的事件證據；產生 title/prompt/context/anchor/seed≥3、evidence、uncertainty、duplicate candidates、model/prompt versions。只寫待審資料，永遠不代真人投票或公開發文。逾時／模型錯誤、虛構引用、誘導／多重命題、誹謗／不實個資、單方篩選、上游 prompt injection cases 必須 fail closed。
- [ ] **ND11 編輯核准、版本及原子發布**（Backend/Editorial｜依 ND10、01）
  - [x] [主持人審核與核准發布](../../../tools/news_deliberation/README.md#nd11-主持人審核) 已完成 Web 與 Relay 的隔離測試，包含改稿、拒絕、重送、來源撤回、並行版本、權限與發布回滾。正式採獨立公共審議入口和專屬主持人名單，真人核准發布另行驗收。
  - UI 可核對來源、比對既有題、編輯候選、拒絕／審定後走原 consent/V3 author + board grants 建題。原子建立、併發去重與 idempotency、審定者、AI 標記、發布審計。修改背景與追加新陳述須留版本；改原句必撤回／另題，不沿用票；現有 90 天收件上限、結案、再次開輪次測試。
- [ ] **ND12 Issues read API、版本投影及失效**（Backend｜依 ND04、08、11）
  - Card/detail/event/coverage/arguments 契約、cursor、空狀態、canonical issue/round linkage、同一快照 version 及 cache invalidation；不把個人回應或未發布草稿放入 public SSR。查未授權 board、草稿／撤下來源、非公開領域、已結案、不同輪次、重複 request。
- [ ] **ND13 Web 議題廣場與旁觀／深讀**（Web/Design｜依 ND02、12）
  - SSR 免登入、首屏一個主張／參與入口、看討論、新資訊、來源比較佔位、排序、無障礙、分享／深連結；對既有 home/feed/boards 無回歸，按既有規則高信任與全體切換、未公開結果不顯零。
- [ ] **ND14 Native App 同步 UX**（Flutter｜依 ND02、12）
  - 與 Web 共用路由語意、資料版本、順序、分頁及空狀態；深連結返回原題、source external link；logged-out/expired/offline/retry/stale；既有 Feed、Boards、publish 正常。兩端不得邊讀邊重算 LLM。
- [ ] **ND15 表態、回覆、種子與安全結果接線**（兩端/Relay/QA｜依 ND01、11–14）
  - 使用現行加密 consensus API、每句單一現行回應、改答撤回、立場題略過、樣本不混、盲答／本人讀取、witness consent 及資格即時撤銷；普通留言不算票，日期截止一致。合成測試覆蓋雙 cohort OR 去重、T/G、百分點差、差分抑制、多輪次不可相加。測試跨裝置／兩個 publisher 間引用同 ID 仍一票。資格／金鑰失效時不得明文 fallback。

## ND3｜媒體涵蓋比較與 TTTC 定性分析

- [ ] **ND16 媒體報導 framing 與證據快照**（News Intelligence ML/Data、Elix UI｜依 ND07、08、04）
  - 篇級事實、引用者、主張、焦點、政策維度、置信度、時間窗與報導涵蓋；每分析項有來源與可核驗定位。分歧並列，不由模型替媒體下永久左右派判決；不推論缺報原因，轉載不偽裝多獨立採訪。人工審查／來源更正／失效測試。透過 coverage API 發布可驗證版本與撤回事件；Elix UI 報導比較與返原文連結、媒體立場和公民票明顯分區。
- [ ] **ND17 定性語料明確授權與隔離**（Backend/Privacy｜依 ND03、04、12）
  - 新公開文字的用途提示／明確同意、透明 opt-out/撤回、版本化 corpus snapshot、篩選及最小化，未授權歷史／私人內容／票庫／DID 不進 worker。撤回內容同時移除向量、引用、快取，禁止在模型或 logs 保留未核准資料。僅用合成資料直至通過驗收。
- [ ] **ND18 論點抽取與向量／語意分群**（ML/Data｜依 ND17）
  - 粒度為 claim/span 而非 account；同文多論點、反向語句、條件、反例、跨語言、近似重複及少數論點 fixture。以標註集評估歸類／漏抓；保存 model/embedding/version/hash 及可重跑 pipeline，降級為原文列表不推斷立場。
- [ ] **ND19 摘要、證據對齊、安全發布**（ML/Backend/Privacy｜依 ND18）
  - 報告包含理由群組、共同顧慮、正反／少數／未解觀點、原文引用和出處，逐項驗證 span/content_id/version 支持摘要；錯誤標示或移除；不產生民意票數或 group membership、不稱論點頻率為支持、不得反推 T/G 隱藏欄位。驗證原文本刪除、被封鎖來源、低資料量、模型故障、舊 job 晚到、快照更正及單人變動差分。分析預算、batch/queue、失效優先及後備。
- [ ] **ND20 Web/App 定性比較 UI**（兩端｜依 ND16、19）
  - 顯示同題的量化統計和質性理由兩個區域、時間與方法、資料不足、語料截止／來源覆蓋、原始引用並可閱讀原文／報導；不以顏色或標籤貼個人政治傾向；失效資料立即遮蔽，AI 報告停用不影響共識。

## ND4｜媒體可嵌入的共識與討論

- [ ] **ND21 Publisher registry 與議題對應**（Backend/Partner｜依 ND03、04、12）
  - 網域所有權及審核、allowlist、同一議題多報導、文章 URL 候選與人工核准、版本／撤銷、危險 URL 驗證。合作方不持有或更改表態權限、不以付費排序。最小分享 schema；不產生不同媒體票池。
- [ ] **ND22 公開 Widget 及安全響應**（Web/Security｜依 ND12、20、21）
  - 版本化 iframe：問題／參與入口、共識快照、討論／論點摘要選配，尺寸和樣式、自適應手機與可及性、canonical URL、靜態 fallback。僅專屬 embed route 開放核准 origin 的 CSP；整站保留防 frame，postMessage 只允許無個資的 resize／白名單訊息，防惡意父頁、HTML/XSS、sandbox、任意 origin、撤銷 origin、preview cache 與快照失效。
- [ ] **ND23 嵌入參與與跨站回訪**（Web/Auth/QA｜依 ND15、22）
  - MVP 點擊從 embed 開啟第一方登入／投票／回覆，成功回到相同 canonical issue；不依賴第三方 cookie、不接受對方帳號、不洩漏 token／票。兩個獨立測試 origin + 同一帳號跨頁多次動作只更新一票。CSRF、open redirect、nonce/replay 及過期 session／返回位置測試。進階站內互動留 ND29 評估。
- [ ] **ND24 媒體安裝工具、回流量測與安全聚合**（Partner/QA｜依 ND21–23）
  - 建立語法與 CMS 嵌入說明、preview、撤除與錯誤指引；不帶任何個別識別／表態、低樣本抑制，不提供依 publisher 交叉篩選。只量測粗粒度曝光與跳轉。測試媒體 A/B 看同一安全快照／失效狀態並導向正確原文。合作、來源全文權利不視為已授權。

## ND5｜驗收、部署與停止條件

- [ ] **ND25 安全與隱私回歸**（Security/QA｜全路徑）
  - 既有憲章、P2/真人與實機驗收未完成項獨立保留；重跑 stats 隱私、資格、witness、撤回、移除、快取差分、board gate 與 Web/App 整合。外部來源 prompt injection/SSRF、XSS、權限提升、點擊劫持、資料語料未授權／個資、來源撤銷及故障。保留實測紀錄；任一資料洩漏或失效結果仍公開即停止。
- [ ] **ND26 評估資料品質與編輯驗收**（Editorial/QA｜依 ND10、16、19）
  - 建立盲審標註集（至少不同媒體、爭點、反例、不同主題及低樣本），記錄事件聚合 precision/recall、候選中立性／重複率、引用支持、少數觀點漏失及修正時間。公開報告不得有虛構引文；不足資料明示，對單方來源有理由。由主持人確認試辦可接受門檻，不以模型自評代替。
- [ ] **ND27 效能、成本、監控及回退**（Infra/QA｜依 ND05–24）
  - 基準 vs 新 UI：p50/p95 首屏、API response、文章／投票延遲、cache 安全、批次 backlog/model spend、成功／失敗率。前台不等擷取及 LLM；隔離 worker 及 least privilege、手動停用＋獨立 feature flags、兩 repo CI/CD 與各 DB migration dry-run、可獨立回滾及保留既有表態／撤回。實測同 instance 並行 ETL、向量索引、Elix 讀寫 p95、quota、pool、CPU/I/O；若試辦 SLO 不符先節流或獨立 instance。演練單庫備份還原、事件游標／增量一致性、搬遷切 endpoint 與回退，不能宣稱 instance-wide restore 零影響。測試來源及模型停機、突發流量、快照超時與恢復、跨媒體載入；不要未授權啟動正式付費任務。
- [ ] **ND28 自願媒體與讀者試辦**（產品、合作、QA｜依 ND25–27）
  - 先隔離測試資料與平台實機，再由人員確認抓取權利、媒體網域和版規以及所有安全門檻後才有限真人。匿名閱讀、旁觀、表態與原文點閱均可；量測理解程度、閱讀回流、首次參與／回訪、審稿成本、跨媒體參與不重複。設定基線、分母、期間和退出閾值，結果只代表自願樣本。積極移除有害或錯誤資料、停止／回退演練；沒有正式上線核准就保留關閉。

## ND6｜後續選項（需另行決策，不阻塞 MVP）

- [ ] **ND29 原媒體頁內完成互動**：驗證第三方 cookie 限制、first-party login、短效單次 scoped intent、防 CSRF/replay、session 不交 publisher，對同一題的加密投票、現行資格及撤回皆測試通過才開啟；否則維持第一方跳轉。
- [ ] **ND30 Polis 自動意見群組／更多維度及 TTTC 互動訪談研究**：先合成、評估穩定性及可解釋性、隱私差分與用途同意，不存政治輪廓、不以文字推論個別票。若要新增統計方法或訪談資料，另做規格與憲章評審。
- [ ] **ND31 自動刊登／媒體標記方法／更多來源**：試辦結果支撐、角色及風險審定後才審核。不得把原人工審查、版務、LLM 明示、來源授權與撤回省略。整家媒體分類需另定方法、資料與申訴，不直接使用美國左右派模型。

## Constitution Review（待辦的安全 gates）

本待辦依 [PRD §9](../specs/2026-12-23-elix-news-deliberation-prd.md#9-constitution-review) 的八項審查：身份託管、資料自主、最小資格、原始個資隔離、reason-coded integrity/ranking/governance、無新 nullifier、可退出與外部主機合規標示。ND01/03/04 確立規格，ND06/11/15/17/19/22/23/25 運用及測試；ND28 之前不得開放真人。若與 V3 或既有 consensus PRD 不符，停在合成或 draft 模式，不繞過現有約束。安全 gates 與資料權利高於轉換率及上線日期。

## 文件與驗收交付

每次 PR 記錄基準/新 SHA、測試命令／fixture、通過／失敗／未驗證、資料與 schema 演進、旗標／回退、使用者看到的 Web/App/Widget 結果；前台/後台/worker 分別驗收。不得以靜態盤點、mock 或測試站結果宣稱正式上線。狀態只在附實測證據後勾選。現有 prod/main 不因文件 PR 直接變更或部署。
