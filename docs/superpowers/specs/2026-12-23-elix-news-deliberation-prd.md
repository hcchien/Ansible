# Elix 議題廣場：從公共討論進入新聞（Discussion-first News & Deliberation）

> 2026-12-23 · 提案 v0.3 · mesh-feed 已有實作，Elix 已啟用 Gemini 私有建題排程，未開放自動發布
> 現況盤點基準：`prod` `fd830ba79b70e5e7efe1290f077f27c1701db79c`（靜態程式與文件查核，不等於正式部署驗收）。
> 開發工作及驗收：[工程待辦](../todos/2026-12-23-elix-news-deliberation.md)。本提案補充既有 [V3 路線圖](../../ARCHITECTURE_AND_ROADMAP_V3.md) 與 [公共審議 PRD](2026-12-15-elix-consensus-and-disagreement-prd.md)，不覆寫其權限、統計、隱私、生命週期規則。
> 2026-12-23 架構決策：News Intelligence 獨立 repo／部署／資料庫；初期可與 Elix 公開討論資料庫共用 PostgreSQL instance，服務只經版本化 API 串接。

## 1. 產品問題與核心假設

傳統 news reader 的動線是「讀新聞 → 了解事件 → 形成意見 → 討論」。但定時閱讀新聞未必是大眾已有的生活習慣，人們可能更想知道大家在關心、討論甚至爭論什麼。假設以公共討論作入口，可讓讀者先在短時間看見不同觀點、表態或旁觀，再因理解議題的需要主動閱讀報導及分析。

**討論優先，新聞作為證據及理解脈絡。** 本產品不是每日 AI 摘要、流量競逐的留言區，也不是民調或選舉預測。目標是持續、可追溯、跨媒體的公共討論。以匿名閱讀及低摩擦參與發展使用習慣，讓資訊來源獲得有意義的回流。人氣是發現訊號而非公共重要性的唯一標準。

參考產品（功能比較，不代表合作、資料使用授權或採用其程式碼）：

- [READr Mesh](https://www.readr.tw/post/3017)：新聞集市、閱讀主動權、流量／價值回到內容生產者。本提案優先探索既有新聞來源介接，而非假設 Mesh 的資料庫、會員、全文或 API 可以直接共用。
- [Ground News](https://ground.news/rating-system)：同事件多媒體涵蓋、來源立場與報導盲點；[AllSides](https://www.allsides.com/media-bias/media-bias-rating-methods) 亦可參考。台灣首版不直接套用美國左／中／右標籤。
- [Polis](https://compdemocracy.org/polis/)：獨立陳述、同意／不同意／跳過、跨立場理解；不改 Elix 現行可解釋的統計規則。
- [Talk to the City](https://talktothecity.org/)：語意分析、論點分組、主題摘要及原文證據；首版分析公開討論文字，不新增 AI 訪談、也不推論參與者的私密立場。

## 2. 產品旅程與資訊架構

| 場景 | 首屏／行為 | 目的 |
|---|---|---|
| 首次造訪或回訪 | 公共議題廣場，先見多元議題及簡潔背景，可切最新／近期關注 | 不必訂閱每日新聞，也不需登入 |
| 旁觀 | 看議題與討論、目前共識／歧異或樣本不足、分析時間、相關報導 | 可完全不投票、不發文 |
| 表態 | 一句獨立陳述，可先略讀背景，選同意／不同意／跳過，登入後回原題 | 先回答再顯示該句分布，避免從眾；不強迫答立場題 |
| 深入理解 | 看全體／高信任性意見、TTTC 論點整理、原始發言，再展開媒體比較與來源 | 分清票數、文字論點及媒體報導 |
| 主動討論 | 留言說理由、提出新陳述、引用來源 | 保持一般討論串和正式表態獨立 |
| 來源閱讀 | 選擇原始媒體報導，外站連結清楚可辨 | 尊重媒體著作權及閱讀流量 |
| 媒體入口 | 報導內嵌入指定議題的互動卡／結果／討論摘要，從原頁進入同一議題 | 各媒體的讀者共享同一討論空間，不各自拆分票池 |

議題卡包含題目、仍需理解的爭點或一項可回答的陳述、簡短背景與來源、狀態、更新時間；沒有安全統計時使用明確狀態而非零票。已回答者可看結果，未回答者可直接選擇看討論或略過；不將登入或投票變為閱讀門檻。不必先讀完新聞。回訪顯示重要新來源、新陳述及安全分析變動，不鼓勵強迫性每日簽到。

範例（合成示例）：某地討論 AI 生成內容標示規範。新聞事件為法案提出、審議、修訂；議題可以是「平台應要求合成內容加註標示」。讀者先回答「公開選舉廣告中的 AI 合成影像應標明」，完成後看分布（若達安全門檻）、理由群組與媒體報導的差異，再點讀原報導。新的修法報導應更新背景，不覆寫原陳述或重新分配舊票。

公開頁順序：議題與上下文 → 參與／討論 → 跨立場統計與論點分析 → 報導比較／時間線。可直接跳到各區。Web SSR 及原生 App 讀取同一個權威 API；Widget 用同一份安全公開投影。既有 Feed、Boards、訂閱、一般貼文及 Poll 不移除。

## 3. 現況與差距（prod 靜態盤點）

| 能力 | 已存在／可沿用 | 新增缺口與方向 |
|---|---|---|
| 公開閱讀、帳號與看板 | [V3 路線圖](../../ARCHITECTURE_AND_ROADMAP_V3.md)、[Router](../../../ansible_relay/phoenix/lib/ansible_relay/web/router.ex)、[Web SSR](../../../ansible_distribution_frontend/src/home_ssr.mjs)、[App shell](../../../ansible_node/app/lib/screens/v3_thin_client_shell.dart)：公開讀取、看板授權、即時資格、直接 CRUD／簽署、登入 | 新增議題廣場與跨頁入口；沿用公開閱讀與板規，不另建身份或整站排名 |
| 新聞／社群擷取 | 既有來源連結及分享預覽；[consensus.ex](../../../ansible_relay/phoenix/lib/ansible_relay/consensus.ex) 建題已有 source_urls（最多 10 個公開 HTTPS 連結），不是爬蟲 | 本次未找到 RSS／新聞及社群定時擷取、來源權限目錄、canonical URL 去重、事件聚合或新聞立場分析的成套實作。Mesh 是待確認的外部介接來源 |
| 事件與議題 | 看板內有 [deliberation](2026-08-29-polis-style-deliberation-design.md) 及一般討論、獨立 Poll | 新增事件與長期議題映射、來源時間線、去重／合併／拆分、狀態及重要更新 |
| AI 建題 | consensus_v1 已有標題、背景、來源、立場題、至少三句種子、主持人建立及簽署、接受與撤回 | 新增定時候選、來源證據對應、品質驗證及人工核准；不新增機器人帳號繞過發文權限 |
| Polis 式參與 | [新版 PRD](2026-12-15-elix-consensus-and-disagreement-prd.md)、[analysis.mjs](../../../tools/consensus_p0/analysis.mjs)、[stats service](../../../tools/consensus_p1/service.mjs)、[Web](../../../ansible_distribution_frontend/src/consensus_view.mjs)／[App](../../../ansible_node/app/lib/screens/consensus_screen.dart)：現行立場題明示兩方、同意／不同意／跳過、公開安全快照、全體與高信任性意見 | 沿用現行統計，新增入口、議題關聯、嵌入及回訪。舊 v1 報告只做 aggregate_only，禁用誤稱跨群共識。Polis 自動參與者分群非 MVP |
| TTTC 式文字分析 | [本地 embedding 架構](../../ai-embedding-architecture.md)、[Murmur synthesis](../../../ansible_node/app/lib/services/ai/murmur_synthesis_service.dart) 是個人構想／筆記搜尋與合成；[MCP](../../../ansible_mcp/README.md) 舊審議有顯式、限期、去識別匯出；新模式僅安全彙總／禁止匯出 | 本次未找到針對議題全體公開討論的語意分群、具來源的論點整理、反例／少數觀點保留、重算失效機制。不能把私有筆記向量或個別表態交給此分析，也不可用舊 MCP 矩陣繞過限制 |
| 媒體比較 | source_urls 及公開連結 | 新增篇級媒體 framing、不同主張／引述／報導涵蓋；資料與民眾票獨立。不以推定政治傾向分類人 |
| 跨站嵌入 | Web 正式站 [CSP](../../../ansible_distribution_frontend/server.mjs) 為 frame-ancestors 'none'；已有分享到公開網址的基礎 | 獨立唯讀嵌入路徑、來源網域控制、Widget 版本／可及性與同議題參與回到一方授權流程；不可全站解除防 clickjacking |
| 營運與試辦 | 既有合成資料、統計與登入測試及 Cloud Build | 擷取排程、成本、失敗重試、模型與資料源更新、主持人與媒體後台、可觀測性、隔離試辦與撤回；既有共識及實機隱私驗收缺口繼續追蹤 |

盤點只限 Ansible repo；未審查 Mesh 私有程式、實際 API、商業授權或正式站資料，未驗證已有功能已對所有正式使用者開放。不得使用正式真人資料來替代上述驗收。

## 4. 新聞擷取、事件聚類及長期議題

### 4.0 獨立 News Intelligence 架構（已確認的產品架構決策）

新聞擷取不是 Ansible 的 worker 或子目錄，而是一個可獨立存在的產品服務。可供 Elix、新聞媒體、未來 News Reader 或其他授權 API/MCP client 使用，不依賴 Ansible 的帳號、DID、投票或資料表。新聞服務由 [hcchien/mesh-feed](https://github.com/hcchien/mesh-feed) 維護。Elix 依 [OpenAPI](https://github.com/hcchien/mesh-feed/blob/e3ceaa8/openapi.yaml) 開發唯讀介面。

| 邊界 | News Intelligence（新 repo） | Ansible / Elix（既有 repo） |
|---|---|---|
| 職責 | RSS／API／公開社群熱門訊號適配器、排程／queue、來源索引、新聞版本／去重、向量及事件聚合、媒體報導 framing、時間軸、證據與資料權利管理 | 取回事件、來源並整理報導焦點，生成及審定議題候選；長期議題與事件／輪次映射；公共討論、TTTC 語意分析、Polis 式投票、資格、共識與 Widget |
| 權威資料 | source_config/run/document/revision、event、event_sources、coverage_snapshot；授權與撤除狀態 | issue/issue_events/issue_rounds、editorial_draft、argument_snapshot、publisher/embed_config；保留既有 consensus 與身分授權邊界 |
| 開發與部署 | 獨立原始碼、測試、CI/CD、migration、排程 worker 及 API、版本／回退／kill switch | 維持獨立原始碼與發布週期；只新增 News Intelligence adapter、議題 UI/管理與審議流程 |
| 身分隔離 | 僅持有自己的服務身份及允許來源憑證，不接收 Elix 會員、DID、個別票、驗證資料、證件或私密討論 | 不持有來源抓取 DB 帳號或向量索引權限，僅取得授權的公開新聞投影。TTTC 僅在 Elix 邊界處理明確同意的公開討論 |

概念資料流：

    RSS / News APIs / Social signals
       → News Intelligence: Articles → Events → Media coverage
       → versioned read API
       → Elix: Issue drafts → Deliberations + Discussion → TTTC → Media Embed

**部署與 PostgreSQL**：初期採一個 Cloud SQL PostgreSQL instance 下的兩個獨立 logical databases（名稱示意：elix、news_intelligence），沿用既有 Elix database 實際名稱，不為此改名／遷移。目的在降低試辦期固定資源成本與維運複雜度；不得將兩套資料放在同一 database 的不同 schema 來代替此隔離。Issuer／Verification／Nullifier 及既有統計金鑰邊界完全維持原狀，不把它們移入共用公開資料庫或提供給新服務。

- 各 repo 有自己的 migration 搭配專用 migration role，runtime 使用最小權限角色、獨立 DB 連線字串／Secret、連線池及服務身份；拒絕對方 database 的 CONNECT／schema/table/function 權限（含預設 PUBLIC grants），無 superuser／跨庫授權或 FDW/dblink。獨立 service account、API 認證、維運審計與 migration 測試。不共享 raw PII、憑證、統計解密金鑰、應用程式 secrets。
- 同 instance 只是資源共用，不構成獨立 instance 的故障、備份/PITR、instance 管理員或容量安全邊界。設定 pool 上限、查詢逾時、限量批次、匯入排程及 capacity budget，監控 instance CPU／RAM／I/O、conn、鎖、索引建置及兩服務 p95；Elix 即時讀寫出現可歸因的退化、批次耗盡資源、需要不同復原／維護／擴縮週期或更強資安隔離時，即獨立 instance。先以基準與 SLO 驗證，若現有 Elix instance 涵蓋不得共置的敏感資料或不能落實最小權限，直接分 instance，不為節省成本削弱隔離。
- 後續分離不改產品資料模型或 API：各庫自己的 backup/export/restore 策略，先演練 News Intelligence consistent snapshot 與作業游標、追平增量／維護窗、切新 DB endpoint／secret、驗證事件 ID/revision 與讀取一致性，以及回退。不要把同 instance 的復原宣稱成單一 database 的零影響 PITR；分庫復原要實測並保留另一服務。應用不得寫死 DB server 或依賴跨庫交易／shared extensions。

**接口與同步**：先採 Elix 單向 pull，不雙向同步、跨庫 JOIN、直接讀對方 SQL、或同步把 Elix 討論資料回傳新聞端。News API 獨立於 Elix API 掛載路徑，建議 `GET /v1/events?cursor=&limit=`（包含變更與 tombstone/merged_into）、`GET /v1/events/:event_id/articles?cursor=`、`GET /v1/events/:event_id/coverage`。版本化 OpenAPI／JSON Schema、兼容演進／契約測試；opaque change cursor、stable event_id、monotonic revision、updated_at、來源版本／canonical_url／rights、state。cursor 是 change feed 游標，不能僅用 published_at；同時間更新不漏資料，過期游標回 410 並以分頁 snapshot 重建快取。分析未就緒、來源失效與合併各有明確狀態。

Elix adapter 以 (source_namespace, event_id, revision) 冪等匯入少量公開證據及 cursor，分頁完成才提交進度，採增量重試退避、超時／限額、來源逾時可顯示上次有效同步時間、不偷偷當作新資料。受撤除／更正的新聞內容與分析失效後停止呈現、重新審查候選；事件／議題 ID 不可混用，合併事件亦不改寫已發布陳述或移轉票。Elix 既有議題和表態在新聞服務暫停時仍可運作。失效更正時不得持續顯示已無權使用的來源證據；如無法核對來源有效狀態則隱藏相關摘要／暫停以該來源生成新候選，並保留允許公開的使用者自己陳述。

試辦先建契約 mock、兩個 repo/CI 及 DB migration 測試，使用合成或授權來源；本文件不是建立 GCP 資源、新 repo 上線或啟動排程之操作指令。

### 4.1 來源及排程

- Source Registry：管理公開 RSS/Atom、媒體授權 API、合法社群熱門榜／公開資料接口，以及人工加入的公開來源。探索 Mesh 介接之授權、可用欄位、更新頻率、成本，提供 adapter contract，不依賴特定廠商。社群只納入明確可公開且准許再利用的資料；不登入抓私訊或封閉群、不繞付費牆、robots 或速率限制。未獲准的全文只導連結，不保存、不摘要超出授權。
- 試辦依 Asia/Taipei 排程。每小時 05、15、25、35、45、55 分啟動 Go 的 `fetch`，只處理已核准且到期的來源。各 RSS 初始間隔 10–240 分鐘，依涵蓋時間、TTL 和每日額度調整。熱門訊號另依來源契約設定。排程可獨立停用，最初在隔離站用授權或合成來源。使用 ETag / Last-Modified、游標、timeout、來源速率及預算，冪等 upsert、重試退避、dead-letter、單源斷線不阻塞其他來源。
- 安全：來源 allowlist、HTTPS、URL 正規化及 DNS/redirect SSRF 防護，封鎖內網、metadata、file scheme，限制大小、時間及 redirect；不執行文章／社群 HTML 中的指令、script 或 LLM prompt。對來源刪除、訂正、失效有撤除與重算策略。
- News Intelligence 每篇保留可稽核 metadata：來源 ID、原始和 canonical URL、標題、摘要（只在允許範圍）、發佈／更新／抓取時間、語言、來源授權狀態及內容版本雜湊。精確去重、轉載／通稿群組與近似文本去重分開，顯示獨立報導與轉載差異，不讓同集團或通稿洗高指標。
- event 是有時間與實體的事件（News Intelligence 管理）；issue 是可被反覆討論的問題（Elix 管理），以外部事件 ID／版本多對多映射。用時間窗、實體、關鍵詞及文字 embedding 找候選，聚類需可解釋的置信度與人工 merge/split；低信心留候選，不強行合併。事件合併的舊 URL 保留 redirect，議題合併不移轉個別票。
- 重要性候選：新近性、獨立來源涵蓋、公共影響、社群公開熱門訊號、編輯補選及主題多樣性。信號、時間窗、規則版本與選入原因可見。社群熱門不是民意也不是事實證據；不單靠點閱、情緒、吵架數或使用者政治偏好。單一來源重大議題可人工核准，標示來源不足。
- 階段目標是議題廣場的公開入口；不改全站 Feed。顯示純時間排序及透明的近期關注排序，具來源不足與更正提示，後續才評估其他排序。

### 4.1.1 事件更新與建題時點

- `mesh-feed-fetch` 和 `mesh-feed-batch` 是 main 推送時建置映像的 Cloud Build trigger。Cloud Run Jobs 和 Cloud Scheduler 另行部署。抓取和 API 使用同一個 Go 映像，以不同參數和執行身分啟動。抓取程序不載入模型。
- 每日 00、04、08、12、16、20 點執行 `batch`。對待分組和近 72 小時缺少目前模型、版本向量的有效文章，以 BGE-small-zh 和 pgvector 處理。標題配對看 48 小時，語意配對看 72 小時的活躍事件。採增量分組，保留既有事件 ID。資料保留天數獨立設定，90 天僅作容量估算，清理需另驗收。
- Elix 在批次成功後拉取事件變更，再用候選清單決定優先順序。只為有實質新證據且通過資格篩選的爭點建立生成任務。來源撤除、更正和過期另行處理，不依賴下一輪模型成功。詳見[工程待辦](../todos/2026-12-23-elix-news-deliberation.md#nd10-pipeline)。

### 4.2 新聞與媒體報導比較

對同一事件，以逐篇報導為單位提出有證據的框架：報導的事實性陳述、當事人／引用對象、主張（誰說）、焦點、被提出的方案及有待查證之處。每個分析項附來源 ID、原文定位／短引文（依授權）、摘要、時間、信心及「AI 整理」標示。推測不能當事實，衝突報導並列，確認不足則顯示未核實。報導的涵蓋差異僅限實際已收集的來源和時間窗，不宣稱掌握媒體所有報導，也不能因缺資料推論故意忽略。

台灣首版不用美國左／右政黨軸，避免將整家媒體永久標籤化。可探索針對議題的政策維度與 framing（如成本、權利、風險），允許多重標記及具理由的更正。任何來源層級分類要另外建立公開方法與反例／申訴程序，不應由 LLM 自動判定。報導立場和公民立場、媒體涵蓋比例和投票比例在 UI、資料和查詢分開。

## 5. LLM 自動產生公共審議題

1. 首版只從至少四家不同媒體報導的事件挑選議題。以有效報導的 publisher_group 去重，同媒體多篇、多頻道都只計一次。未達門檻仍保留事件，供後續報導加入。入選後仍須核對時效、轉載、可公開的證據與既有議題。先分類為背景、可驗證事實問題或可獨立表態的政策／價值／方案命題，避免把傳聞、個人八卦或事實真偽當多數決題。
2. LLM 只產生結構化候選：`title, prompt, context, anchor_text, seed_statements[], evidence_refs[], source_focus[], uncertainty, duplicate_candidates, language, rationale, model_version, prompt_version`。一個立場題 + 至少三句獨立、單一主張、互不矛盾的可答陳述；各方理由均衡、有替代方案、不誘導、不假引文。候選與來源皆不具票數。Gemini 在同一次生成中為每篇引用依標題整理報導焦點，以 ref 對應引用代號。主持人可逐篇編輯、預覽、核准，不推論媒體立場。
3. Schema 驗證、來源存在及是否支持陳述、敏感資料／誹謗風險、小樣本或惡意來源、相似議題檢查、不同方向的事實與價值分離。模型逾時、引用不存在、自相矛盾或單方偏置等進待複核，不靜默生成或發布。
4. 試辦採「LLM 自動建草稿 → 主持人審定、預覽、核准 → 既有 V3 consent/author/board-policy 路徑原子發布」。系統標註 AI 輔助與審定者，待審草稿不出現在公開 Feed，不偽造人類 DID、不得代投票。將來若評估自動發布須另行核准、明示服務作者、獨立審計、守板規及緊急停用，不假定現有 V3 author contract 支援服務身份。
5. 已發布的立場題、種子文字及已接受陳述不就地改寫；新的資訊可新增事件與版本化背景、提示發起者新陳述（同樣審定），有實質改題時撤回／新建並維持連結。原票不移轉。沿用 finite closes_at 最長 90 天、撤回、凍結與結案。長期 issue 可包含多輪 deliberation，清楚顯示當期與歷史，禁止把不同輪次或不同題目的票直接合計；不因每天抓新聞而每日重建。

### 5.1 生成限制與人工交接

2026-12-23 [自動建題流程](../../../tools/news_deliberation/README.md) 已部署。在每四小時 batch 成功後，以四家門檻與政策詞篩選事件，呼叫 Gemini 自動選擇爭點，驗證後直接寫入正式 Relay 的私有 editorial.drafts。來源限已核准的標題。語意去重、立場平衡、複合主張與事實支持仍需人工核對。未開放自動發布。

第一期的交付終點是 Elix 私有的 `needs_review` 草稿。LLM 只接收後端篩選好的證據包和既有相近題目的必要公開文字。模型無資料庫、瀏覽器、工具或發布權限。預設以合成資料和假模型驗證流程，實際推論須使用已核准的 Vertex AI Gemini 模型。只有 link 權限時不能抓取正文或推論內文細節。缺乏處理授權、來源不足、授權已失效或無法確認時跳過生成，留下原因。

例如合成事件「市議會討論夜間公車試辦」可產生立場題「市府應先在兩條路線試辦夜間公車六個月。」三句可分別表態的種子為「試辦路線應優先服務輪班工作者。」「夜間班次應維持日間票價。」「市府應每月公布每人次補貼金額。」試辦期間和路線數為提案參數，須與來源已證實的事實分開。若來源只有公車事故新聞，禁止把該新聞當作市議會已討論試辦的證據。

## 6. 表態、討論及 TTTC 論述分析

### 6.1 定量（既有 consensus_v1 為權威）

- 各議題各輪各帳號各陳述只有一筆現行表態（同意／不同意／跳過）。改答、撤回和未答互相區別；一般貼文、瀏覽、社群熱度、留言、按讚或 LLM 摘要不算票。
- 沿用「全體意見」「高信任性意見」；後者為有效 Lv.2 OR 有效自願社群見證且符合既有雙時點和同意規則，皆符合只算一次。不加權，不新增不安全細分。高信任樣本不足不靜默切全體。不可宣稱代表台灣人或唯一自然人、票數代表論述真實性或政策合法性。
- 明示立場題分兩組；未分組者仍保留於總體。最小樣本 T=max(30, 該議題門檻)、群體 G=max(10, 該議題門檻)，既有覆蓋、跳過、差分保護、15 分鐘安全快照及重算、撤回銷毀規則一律繼承。跨立場共識等標示只由既有分析器計算，禁止模型生成票數、顯示隱藏欄位或推論個別票。第一版不做 Polis 自動參與者分群；後續若研究，仍不得曝露政治輪廓或改排序、權限及身份。

### 6.2 定性（新增 TTTC-like 模組）

- 語料限定明確公開、與當前議題有關且仍有效的討論文章／留言／公開陳述。發佈前揭露此功能及資料用途；對引用、AI 處理與既有內容相容性採獨立明確選擇、可撤回、尊重 AI/匯出範圍。歷史內容不可默認同意。首版用本地／第一方隔離處理；委外 LLM 只在另行核准供應商、合約、保留及使用者同意後處理被允許的最小文字，不回退未授權服務。排除私密看板、私訊、私密筆記、草稿、被撤回／刪除內容、投票矩陣、DID／帳號／證件與驗證資料。
- 分析 pipeline：確定一致語料版本 → 去除敏感或無授權文字、重複與灌水 → 依文章拆成 claim spans（原文片段、觀點、理由、條件／反例、不確定）→ 文字向量與語意相似度聚類 → 群組名稱及摘要由 LLM 提案 → 逐項核對原文支持、方向及反例 → 安全公開快照。向量屬衍生資料，撤回同樣刪除。不得把「支持某方案但反對其執行」合成單一立場。
- 群組是**論點／理由群組**，不是人群或政治傾向。同一篇可能覆蓋多組；顯示文本覆蓋、受納入來源數、重複處理、語料截止時間及版本，而不是不具代表性的支持比例。少數論點以安全方式保留，不因低流量刪除。未達門檻顯示「討論資料不足」，先以原文列表替代；不將少量文本、匿名引用或群組變化連結至被保護的個別表態與身份。
- 結果卡：主張／支持與反對理由、共同顧慮、條件性主張、未解問題、反例、引用（quote/source_id/content_id/version、原文連結）。引用必須是可驗證的原文節錄或清楚標示摘要；公開引文是否顯作者依來源及原權限，禁止去匿名化、不得保留已刪除原文。對報告內的「共識」用既有統計稱呼；文字類似只叫「共同出現的論點」，作者文字和實際 vote 不互相推回。
- 事件／語料／模型版本驅動任務，增量向量、定期批次摘要（試辦每 1–4 小時；資料不足不呼叫模型），可重跑且保留版本出處，不阻塞討論與投票。過期標示，刪除、權限收回及來源更正優先失效快取，重新產生才公開；模型或引文檢查失敗保留仍有效的安全版本或顯示不可用。公開更正／檢舉入口。

## 7. 媒體嵌入及合作界面

一個正式議題 ID、同一套統計及討論；媒體報導經 publisher portal 人工選擇對應議題或輸入文章 URL 取得候選（不能自動批准，禁止影響投票排序／結果）。複數出版社可嵌同題，但不提供個別媒體讀者的票數、個別身份或任意交叉篩選。

MVP：版本化第一方 iframe/元件，選擇「問題與表態入口」「安全共識結果」「討論／論點摘要」顯示模式、尺寸與主題。顯示正在收件／已結案／不足／不可用、來源及 Elix 標示，可點開 canonical issue；免登入看公開內容。初版投票／留言於 top-level Elix 開啟、回到原議題／可選回媒體 URL；不依賴第三方 cookies。外站不得取得使用者 session、原始票、個資或驗證資訊。後續互動式 embed 若要在原媒體頁內完成投票，須先行驗證瀏覽器安全隔離、可用登入方式（第一方明示同意、原站完成登入及受限一次性授權／意圖）、防 CSRF、重放、權限及跨裝置撤回；不把 bearer/passkey 交給 publisher，不從 publisher 身份映射 Elix 帳號。動作仍走同一 V3 加密 API，否則維持 top-level 流程。

- 僅專屬公開 embed route 對已核准的媒體網域設 frame-ancestors allowlist。主站仍 frame-ancestors 'none'。不使用通配所有來源；sandbox/permissions policy、固定訊息 schema、postMessage 精確 origin/source 檢查、resize 訊息不攜私有資料。CMS 安全複製安裝碼。媒體可撤銷、審核、變更網域；Widget API 只有安全的公開快照及短 TTL／失效傳播，不提供無授權 origin 讀取。
- 每個 Widget 固定 public issue_id、可選 publisher_id/article_id（用於授權、流量及來源回流，不是身份識別）。媒體量測採最小聚合，包括顯示、開啟議題、來源點擊；不帶跨站識別碼、裝置指紋、個別票或政治輪廓。不提供 per-publisher 票數／可反推分母。低樣本不輸出、資料保存期限明示。
- 法律及合作：抓取和顯示可獨立撤回，保留 canonical 原始連結、標題及有授權摘要；不把合作方報導包裝成 Elix 原創，不繞付費牆；不涉及付費授權或商業分潤承諾，另定合作條件。

## 8. 建議資料與服務邊界（草擬契約，尚未實作）

資料表按權威 repo 分別建 migration，不為同步建立跨資料庫 FK。News Intelligence API 是事件／來源／媒體分析的唯一介面；Elix 只存必要版本化公開投影、同步游標與引用。

| 權威服務 | 記錄 | 必要內容／約束 |
|---|---|---|
| News Intelligence | source_config、source_run | adapter、授權、網域、schedule、etag/cursor、last_success、錯誤碼、預算、停用狀態；secret 只在隔離 fetcher |
| News Intelligence | source_document／source_revision | canonical URL、metadata、授權文字或引用定位、來源時間、hash、撤除狀態；不存原始社群個資、無授權全文 |
| News Intelligence | event、event_sources | 穩定 ID、時間、實體、標題、來源關聯、版本、合併／拆分稽核 |
| Elix | issue、issue_events、issue_rounds | canonical ID、board ID、display_status、上下文版本、事件關聯、現行與歷史 deliberation_id；權威表態仍在既有 consensus |
| Elix | editorial_draft | 候選來源與陳述、模型／prompt／schema 版本、品質警示、review state、審定與記錄；發布一次、冪等 |
| News Intelligence | media_analysis_snapshot | event_id、來源與版本、篇級 framing、證據、覆蓋描述、review state |
| Elix | argument_snapshot | issue/round、公開且同意語料清單摘要、claim/cluster/evidence、model/method/version、截止時間、狀態與失效；不含 DID、表態 |
| Elix | publisher、embed_config | 網域 allowlist、狀態、issue／article 關聯、模式與 API 版、revocation；與身份／票庫隔離 |

狀態：source fetch queued/running/ready/failed/disabled；event candidate/active/merged/retracted；editorial draft proposed/needs_review/approved/rejected/published；analysis pending/ready/insufficient/stale/invalid/unavailable。閱讀端只能取 ready 安全版或可解釋空狀態。可顯示 timestamped 仍有效舊版，但失效的安全資料不可呈現。權威 source/event/coverage tables 以 additive migration 進 News Intelligence DB，issue/draft/argument/embed 以 additive migration 進 Elix DB；擷取與新聞分析 worker 只讀寫 News Intelligence DB，Elix 分析 worker 具 Elix 最小 DB 權限、獨立 queue／限額、只讀允許的投影與明確寫入草稿/分析 API，不直接寫身份／投票資料。初期兩個 repo、獨立部署及 DB，視 §4.0 共用 instance；News API 契約與 Elix adapter mock 可獨立測試。向量搜尋先依規模量測才決定 Postgres/pgvector 或其他 index，不新建多套 authoritative store。保留現有 consensus 私有 socket、加密金鑰與授權對帳。前台不等 LLM 回應。

建議 Elix 對外 HTTP 契約（獨立 News Intelligence 接口見 §4.0；名稱尚待 API review，不得在未實作前宣稱可用）：

- `GET /api/v3/issues?sort=recent|attention&cursor=`、`GET /api/v3/issues/:id`：公開卡片、來源/事件、議題狀態與現行輪次、更新時間及安全摘要。
- `GET /api/v3/issues/:id/events`、`/coverage`、`/arguments`：時間線、報導比較、定性報告，分頁及版本。
- 表態／回覆／建議新陳述仍使用現有 `/api/v3/boards/:board_id/deliberations/:id/...` 與 V3 content 路徑、本人狀態 no-store；權限、加密及簽署不變。禁止將安全報表再依 publisher 或任意個人屬性交叉查詢。
- 後台（權限隔離）：News Intelligence source CRUD、event merge/split、coverage review 只在新聞 repo；Elix draft review/approve/reject、issue publish/invalidations、publisher allowlist／revoke 只在 Elix。每個 mutating endpoint 應有當前授權、版本比較、intent/idempotency 與可稽核 reason。
- `GET /embed/v1/issues/:id`：獨立公共安全投影／canonical 連結，禁止帶個人狀態；CSP 僅專屬 route；版次與停止開關。所有 caches 必須接相同失效訊號。

## 9. Constitution Review

主持人拒絕或發布後，同一新聞事件的後續版本不再自動送審。沿用現有主持人權限與審核紀錄，建題帳號透過唯讀檢視表只取得已結案事件編號，無法讀取主持人、理由或編輯內容。跨事件去重只在建題程序記憶體比對已授權且有效的報導標題，記錄跳過的原因計數，不新增身分識別、公開內容限制、跨站傳輸或外部模型輸入。不同事件的文字相似判斷只影響當輪選題，不代表主持人已對該事件做出決定。

報導焦點沿用既有主持人權限及發布同意流程。僅將已授權標題及選題指示送往模型，草稿和審核紀錄維持私有。公開資料僅新增核准的引用標題和焦點，無新增身分、資格、排名、投票、跨站或驗證資料流。

依 [工程憲章 V2.0](2026-05-24-tris-aura-engineering-constitution-design.md)、[Compliance Review](2026-05-24-engineering-constitution-compliance-review.md) 及 V3 主規格設計，本文件提出約束與未完成的驗收門檻，不主張功能已合規或可上線：

1. Custody 與 tier：沿用現有 hosted_custody / self_custody 揭露、DID 與簽署；訪客免登入閱讀，開放板低門檻，受限板依現行資格；不為 LLM 偽造使用者，不默降級既有自管身份。
2. Data leaving device：公開內容經本人確認發布；AI 處理另明示用途及邊界，僅授權公開語料；私有內容、未送出表態及私密筆記 fail closed，不交 AI 或 publisher。外媒擷取僅許可公開來源。
3. Minimal claims：資格只由既有授權／Issuer 提供最小有效狀態，媒體及 AI 不收任何個人資格，統計服務仍無 DID；高信任 OR 邏輯不外推至內容正確性與權力。
4. No raw PII：無證件、門號、provider assertions、金鑰、個別選項、原始證明進入 AI、媒體、日誌、analytics 或 AppView；公開來源也需去除不必要敏感個資與避免推論個人輪廓。
5. Integrity, ranking, governance：現行 App Attest／Play Integrity／reCAPTCHA、發文及表態的資格、限流、撤回、申訴及原因碼不變。新增發現排序可切時間序且公開訊號，不以情緒、觀點或身份做黑箱降觸及。人工主持與版務稽核、來源申訴、AI 更正、媒體停用獨立。
6. Nullifier：不新增去重身份識別碼；僅來源 canonical hash／內容 hash 非個人識別；原議題參與鍵與加密統計用途邊界不變。
7. Exit：使用者可不登入閱讀、不投票、不看特定議題、退出、撤回、申訴與依原政策匯出；AI 引用/向量同步撤除；共享 canonical URL 與內容簽章保留可攜性，不宣稱未實作的 key takeover/federation 已完成。
8. External hosts：獨立媒體來源只屬新聞連結／embed publisher，不授予 Federation Host 信任；若未來接聯邦主機仍需 compliance label／unknown、現有 V3 冷啟動限制。外部資料僅可見來源與授權描述，不宣稱來源經憲章認證。兩 repo API／DB 角色隔離不應新增跨站識別；同 instance 不等同安全隔離，若不能保障現有驗證與隱私邊界須直接分 instance。

不得擴大現有共識資料的外部匯出權、解除首頁 frame 防護或跳過現有 PRD 的上線前實機／隱私／真人驗收。以各功能旗標分離來源擷取、草稿生成、議題廣場、TTTC 和 embed；任一項停用後原 Feed、公開閱讀與撤回仍可運作。

## 10. 試辦策略、成效與未決事項

先用合成和授權資料，MVP 建議選少量議題／來源與少數自願媒體、試辦一個公開板，主持人核准。單一議題走完「新聞擷取 → 事件 → 草稿 → 核准 → 投票與討論 → 定性摘要 → 媒體嵌入 → 原文點擊 → 更新／撤回」完整旅程。關閉 TTTC 或擷取後，已有題目及票仍可讀／撤回，失效資料不得洩漏。

成效衡量（事前先定義分母及基線，以下是試辦候選指標，不是已測量值）：訪客理解題目所需時間、進入議題後主動閱讀／回答／看討論的轉換、七日回訪、跨媒體入口的安全聚合流量、原始新聞連結點擊、投票覆蓋和跳過、不同論點可見率、引文可驗證率、使用者理解度與更正回應時間；不把投票率、爭論或停留時間當唯一成功。記錄來源覆蓋、重複率、模型成本和每次快照延遲、無法核實比例、主持人審稿時間及誤判。媒體端不得反查投票者或顯示小樣本數。

待產品決策：Mesh／其他來源之授權與介面；社群熱門訊號可用來源及頻率；板主／編輯審核的角色責任；政策議題與一般熱門文化話題的試辦範圍；初始讀者預設顯示樣本維持既有規則；媒體嵌入初版合作與互動登入可行性；語料 AI 同意流程／供應商及保存期限；正式自動發布是否值得另開階段。暫無自動啟用定時來源或正式部署；先審定此 PRD。
