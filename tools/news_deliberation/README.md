# ND10 審議題草稿契約

[PRD §5](../../docs/superpowers/specs/2026-12-23-elix-news-deliberation-prd.md#5-llm-自動產生公共審議題) 的離線原型。[example.json](example.json) 全為合成資料，沒有發送 LLM 請求。使用 Node 22.12+ 及 Ajv 8，可沿用 consensus_p0 的測試環境。

```sh
deps=$(mktemp -d)
npm install --prefix "$deps" --ignore-scripts --no-audit --no-fund ajv@8
NODE_PATH="$deps/node_modules" node --test tools/news_deliberation/draft.test.mjs
```

1. Elix 先確認有效期限、AI 處理授權、來源獨立性和重複議題。為每筆允許使用的文章欄位分配任務內的代號。後端保留代號和事件、文章版本、欄位、有效期限及原網址的對照。範例只列出測試需要的欄位。
2. `draftSchema(evidenceKeys, existingIssues)` 回傳封閉的 JSON Schema draft-07。模型只可從這次提供的代號及既有題目中選取。欄位長度依 [consensus_v1 Create](../consensus_p0/contract.mjs)，試行至多 10 句種子和 10 筆引用。模型無權指定作者、版本、網址、核准狀態或發布時間。
3. 後端須另外驗證每句事實是否有證據支持、論點是否中立、引用是否仍有效。在儲存前重新查核來源修訂，並由執行端附加 model_version 和 prompt_version。只有通過檢查的輸出可進入主持人待審佇列。

此測試僅涵蓋輸出格式和代號範圍。兩個代號可能來自同一出版集團，文字不同的陳述也可能實質重複。來源審查、語意驗證、排程、推論與寫入仍由 [ND10 工作清單](../../docs/superpowers/todos/2026-12-23-elix-news-deliberation.md#nd10-pipeline) 追蹤。

## Constitution Review

只使用合成新聞，無帳戶、票、憑證、私人內容或個人識別碼。草稿不具發布權限。與既有審議共用格式上限，不更動既有簽署、授權、統計或排名。
