# B6 正式資料庫唯讀查核 Runbook

本文件供 HC 親自執行。建立及刪除角色、兩個驗證查詢都不會在部署時自動執行。執行前請先讓 Jojo 確認指令與連線方式。等到查核結果確認後，再另行決定是否執行 `SeedCopyFix`；唯讀角色不能執行該修正。

| 項目 | 值 | 來源 |
| --- | --- | --- |
| GCP project / region | `elix-498805` / `asia-east1` | `scripts/gcp/v3-services.json` |
| Cloud SQL instance connection name | `elix-498805:asia-east1:elix-dev` | `scripts/gcp/v3-services.json` |
| Production database | `ansible_relay_prod` | `docs/deployment/legacy_account_data_mapping_20261211_prod.md` |
| 正式 Relay | `ansible-relay-prod` | `scripts/gcp/v3-services.json` |
| Relay 的 `DATABASE_URL` | Secret Manager `relay-prod-database-url:latest` | `scripts/gcp/v3-services.json`、`scripts/gcp/v3_deploy.py`、`ansible_relay/phoenix/cloudbuild.yaml` |
| 臨時唯讀角色 | `elix_readonly_b6` | `scripts/migrations/b6_readonly_role.sql` |

instance 名稱雖含 dev，但 dev 與 prod 共用這個 instance，使用不同的 database secret。請勿連到 dev 資料庫。舊版 `scripts/gcp/deploy.sh`、`scripts/gcp/provision.sh` 和 `scripts/gcp/common.sh` 使用舊 instance `ansible-relay-db`、database `ansible_relay` 與 secret `relay-database-url`，不適用於這次查核。

## 執行身分

`b6_readonly_role.sql` 必須由 HC 使用 `psql` 手動對正式資料庫執行。執行者必須具有 `CREATEROLE`，並擁有 `ansible_relay_prod`、`public` schema 及相關資料表，或是具有相應授權能力的 `cloudsqlsuperuser` 成員。建議使用 Cloud SQL 預設管理員 `postgres`（屬於 `cloudsqlsuperuser`，但不是 PostgreSQL superuser）。如果正式 database owner 也具備上述權限，可以使用該 owner。

舊版建置腳本記載 `relay` 是 `ansible_relay` 的 owner。Repo 沒有明確記載 V3 正式資料庫 `ansible_relay_prod` 或 `relay-prod-database-url` 使用的帳號，因此請用步驟 3 確認，不要直接假設是 `relay`。

請使用本 SQL 建立角色。透過 Google Cloud Console、`gcloud sql users create` 或 API 建立的內建使用者，預設會取得 `cloudsqlsuperuser`。

## 權限範圍

B6 已合併至 `prod`，目前的兩個查詢除了 `forum_host_boards`、`hosted_contents`，還會讀取 `forum_host_accepted_intents` 和 `hosted_accounts`。角色只取得這四張表中查詢實際使用的欄位的 `SELECT`，因此無法讀取 `hosted_accounts` 的 `encrypted_private_key` 等欄位。

角色設定：`NOINHERIT`、最多 2 個連線、預設交易唯讀、`statement_timeout` 30 秒、`idle_in_transaction_session_timeout` 30 秒、`lock_timeout` 5 秒。不設定 default privileges，也不加入任何其他角色。查詢本身另外設定唯讀交易及 10 秒 timeout。

建立與刪除各自在單一 transaction 內完成。建立後若發現權限不足，或 `PUBLIC` 授予的權限使新角色能讀取額外欄位或寫入資料，整個 transaction 會 rollback。遇到錯誤請停止並回報，不要自行擴大權限。

PostgreSQL 預設會把 database 的 `CONNECT`、`TEMPORARY` 授予 `PUBLIC`，並把 `public` schema 的 `USAGE` 授予 `PUBLIC`。因此這個角色仍可能連到同一 instance 上允許 `PUBLIC` 連線的其他資料庫，或在讀寫交易中建立連線結束後即消失的 temporary table。本腳本不收回 `PUBLIC` 的既有權限，以免影響 Relay；收回個別角色的 `CREATE` 也不會收回 `PUBLIC` 的同名權限，所以腳本會檢查實際權限。`default_transaction_read_only` 是預設值，真正防止寫入的是上述權限限制。

## 1. 安裝工具並登入 GCP

```bash
brew install cloud-sql-proxy libpq
export PATH="$(brew --prefix libpq)/bin:$PATH"   # 如果 psql 不在 PATH
cloud-sql-proxy --version   # 應為 v2
```

```bash
gcloud auth login
gcloud auth application-default login
```

兩個登入請使用同一個具有 `roles/cloudsql.client`（或更高權限）的 Google 帳號。Cloud SQL Auth Proxy 使用 Application Default Credentials。

```bash
gcloud sql instances describe elix-dev --project=elix-498805 \
  --format='yaml(connectionName,databaseVersion,ipAddresses)'
gcloud sql users list --instance=elix-dev --project=elix-498805 \
  --format='table(name,type)'
```

確認 `connectionName` 是 `elix-498805:asia-east1:elix-dev`，且 5433 port 沒有被其他程式使用：

```bash
lsof -nP -iTCP:5433 -sTCP:LISTEN
```

## 2. 啟動 Cloud SQL Auth Proxy（終端機 A）

```bash
cloud-sql-proxy --port 5433 elix-498805:asia-east1:elix-dev
```

保持此視窗開啟。Proxy 只監聽本機 `127.0.0.1`。

如果步驟 1 顯示 instance **只有 private IP**，而且 HC 的 Mac 已透過 VPN 等網路路徑連到該 VPC，才改用：

```bash
cloud-sql-proxy --private-ip --port 5433 elix-498805:asia-east1:elix-dev
```

若沒有可用的網路路徑，請停止並另行處理，不要為了這次查核變更 instance 的網路設定。

## 3. 以管理員確認資料庫與 owner（終端機 B）

```bash
cd /Users/hcchien/code/Ansible-b6-seed-copy
unset PGHOST PGHOSTADDR PGPORT PGUSER PGDATABASE PGPASSWORD PGSERVICE PGSERVICEFILE PGOPTIONS
export PGPASSFILE=/dev/null
set +x
B6_ADMIN_USER=postgres
```

如要確認正式 Relay 實際使用的帳號名稱，HC 可以自行讀取 secret，只輸出帳號與 database 名稱。此指令不會輸出密碼或完整的 `DATABASE_URL`，也不是必要步驟：

```bash
(
set -o pipefail
gcloud secrets versions access latest --secret=relay-prod-database-url --project=elix-498805 |
python3 -c '
import sys, urllib.parse
try:
    u = urllib.parse.urlsplit(sys.stdin.read().strip())
    print("user:", urllib.parse.unquote(u.username or ""))
    print("database:", urllib.parse.unquote(u.path.lstrip("/")))
except Exception:
    sys.exit("Unable to parse database connection metadata")
'
)
```

連線後會提示輸入管理員密碼：

```bash
psql -X -W -h 127.0.0.1 -p 5433 -d ansible_relay_prod -U "$B6_ADMIN_USER" -v ON_ERROR_STOP=1
```

在 psql 中執行：

```sql
SELECT current_database(), current_user,
       r.rolcreaterole,
       EXISTS (
         SELECT 1 FROM pg_auth_members m
         JOIN pg_roles g ON g.oid = m.roleid
         WHERE m.member = r.oid AND g.rolname = 'cloudsqlsuperuser'
       ) AS cloudsqlsuperuser_member
FROM pg_roles r WHERE r.rolname = current_user;

SELECT 'database' AS object_type, datname::text AS object_name,
       pg_get_userbyid(datdba)::text AS owner
FROM pg_database WHERE datname = current_database()
UNION ALL
SELECT 'schema', nspname::text, pg_get_userbyid(nspowner)::text
FROM pg_namespace WHERE nspname = 'public'
UNION ALL
SELECT 'table', c.relname::text, pg_get_userbyid(c.relowner)::text
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('forum_host_boards', 'hosted_contents',
                    'forum_host_accepted_intents', 'hosted_accounts');
\q
```

確認 database 為 `ansible_relay_prod`。若要改用 database owner，設定 `B6_ADMIN_USER` 為上面查到的 owner 名稱，且該帳號必須具備所需權限。

## 4. 建立唯讀角色

在同一個終端機 B 產生一次性密碼。不要開啟 shell tracing，也不要把實際密碼存入檔案或寫進 SQL：

```bash
RO_PASSWORD="$(openssl rand -hex 24)"
psql -X -W -h 127.0.0.1 -p 5433 -d ansible_relay_prod -U "$B6_ADMIN_USER" \
  -v ON_ERROR_STOP=1 -v ro_password="$RO_PASSWORD" \
  -f scripts/migrations/b6_readonly_role.sql
```

提示時輸入的是管理員密碼。Shell history 只會記錄變數名稱；不過程序執行期間，同一台電腦上的程序列表仍可能看到 `psql -v` 的參數，請勿在多人共用的電腦上執行。若資料庫設定會記錄 SQL 陳述，也請注意該日誌的存取權限。用完後刪除角色，此密碼即失效。

確認最後出現 `COMMIT` 且沒有 `ERROR`。若角色已存在，腳本會停止，不會覆寫既有角色或密碼。

## 5. 以唯讀角色連線並執行查詢

```bash
(
export PGPASSWORD="$RO_PASSWORD"
psql -X -w -h 127.0.0.1 -p 5433 -d ansible_relay_prod -U elix_readonly_b6 \
  -v ON_ERROR_STOP=1 \
  -c "SELECT current_user, current_database(), current_setting('default_transaction_read_only') AS read_only, current_setting('statement_timeout') AS statement_timeout;"
)
```

預期 `current_user` 為 `elix_readonly_b6`，`current_database` 為 `ansible_relay_prod`，`read_only` 為 `on`，`statement_timeout` 為 `30s`。

執行兩個驗證查詢：

```bash
(
set -e
export PGPASSWORD="$RO_PASSWORD"
psql -X -w -h 127.0.0.1 -p 5433 -d ansible_relay_prod -U elix_readonly_b6 \
  -v ON_ERROR_STOP=1 -f scripts/migrations/b6_verify_seed_copy_readonly.sql
psql -X -w -h 127.0.0.1 -p 5433 -d ansible_relay_prod -U elix_readonly_b6 \
  -v ON_ERROR_STOP=1 -f scripts/migrations/b6_verify_seed_threads_readonly.sql
)
```

如需互動連線：

```bash
PGPASSWORD="$RO_PASSWORD" psql -X -w -h 127.0.0.1 -p 5433 -d ansible_relay_prod -U elix_readonly_b6 -v ON_ERROR_STOP=1
```

寫入測試已在本機完成，不需要在正式資料庫執行寫入測試。

## 6. 預期輸出

兩個查詢都只會輸出計數和公開看板的 slug，不會輸出文章內容、DID、帳號或其他身分資料。以下僅為格式範例，實際數字以查詢結果為準：

```text
 result_type                 | matching_count | board_slug
-----------------------------+----------------+--------------------
 total                       |              2 |
 board                       |              1 | tw-current-affairs
 non_public_or_missing_board |              1 |
```

沒有符合資料時，只會有一列 `total | 0`，且 `board_slug` 為空。

- `b6_verify_seed_copy_readonly.sql`：計算仍完全符合舊 seed 描述的公開 V3 看板，列出公開 slug，不會列出非公開看板。
- `b6_verify_seed_threads_readonly.sql`：計算仍符合舊內容的 seed welcome threads，依公開看板彙總；非公開者只以 `non_public_or_missing_board` 計數，不顯示 slug。

現行查詢只涵蓋有對應 V3 建立紀錄的 seed 資料；計數為 0 不代表其他種類的舊看板一定沒有類似文字。`SeedCopyFix` 只修改看板描述，不會修改已簽名的 threads。請將兩個查詢的計數和公開 slug 交給 Jojo 和 Elix PM。

## 7. 刪除角色並結束連線

關閉所有以 `elix_readonly_b6` 開啟的 psql，再於終端機 B 使用建立角色的同一個管理員執行：

```bash
psql -X -W -h 127.0.0.1 -p 5433 -d ansible_relay_prod -U "$B6_ADMIN_USER" \
  -v ON_ERROR_STOP=1 -f scripts/migrations/b6_readonly_role_drop.sql

psql -X -W -h 127.0.0.1 -p 5433 -d ansible_relay_prod -U "$B6_ADMIN_USER" \
  -v ON_ERROR_STOP=1 \
  -c "SELECT count(*) AS remaining_roles FROM pg_roles WHERE rolname = 'elix_readonly_b6';"
```

`remaining_roles` 應為 `0`。若刪除時提示仍有連線，關閉那些連線後重試。刪除腳本只收回權限並刪除這個角色，不會刪除任何資料表或資料。

最後清除本機變數，並在終端機 A 按 Ctrl-C 停止 Cloud SQL Auth Proxy：

```bash
unset RO_PASSWORD B6_ADMIN_USER PGPASSFILE
```
