defmodule AnsibleRelay.V3Seeder do
  @moduledoc """
  Idempotent V3 Phase 3 cold-start seeder: creates 6 launch topic boards with
  appropriate `min_post_tier` levels (`Lv.0`, `Lv.1`, `Lv.2`) and publishes
  initial welcome threads via a dedicated `hosted_custody` seed author so
  visitors never encounter an empty plaza.
  """

  alias AnsibleRelay.{HostedCustody, IdentityCache, OpStore, Repo}
  alias AnsibleRelay.Db.HostedAccount
  alias AnsibleRelay.ForumHost.{PostingGate, Store}
  alias AnsibleRelay.ReadModel.Projector

  @seed_handle "elix_plaza_host"
  @seed_auth_subject "system:elix_plaza_host:v3"

  @launch_boards [
    %{
      slug_key: "open-square",
      title: "開放新手廣場",
      description: "零門檻交流區，歡迎剛加入 Elix 的朋友打招呼、測試發文與認識社群。",
      tags: ["新手", "廣場", "開放"],
      min_post_tier: "basic",
      welcome_title: "歡迎來到 Elix！沒有機器人、內容永遠屬於你的討論區",
      welcome_body:
        "這裡是完全開放看板（Lv.0），免驗證即可留言互動。準備好參與一般真人版或敏感議題專區時，再按需完成 20 秒門號或 60 秒護照 NFC 匿名認證即可。"
    },
    %{
      slug_key: "tw-current-affairs",
      title: "台灣時事",
      description: "公共政策、社會新聞與在地時事深度討論（Lv.2 強驗證真人專區，防網軍帶風向）。",
      tags: ["台灣", "時事", "公共議題"],
      min_post_tier: "verified_human",
      welcome_title: "【置頂】台灣時事版開版說明：一證一號，理性對談",
      welcome_body:
        "本版採 Lv.2 強驗證真人門檻（晶片護照 NFC 去重，不存真實姓名與證件號碼），讓所有公共議題討論回到真實台灣公民的對話。"
    },
    %{
      slug_key: "tech-engineering",
      title: "科技工程",
      description: "軟體開發、AI、資安、系統架構與開源專案交流（Lv.1 一般真人版）。",
      tags: ["科技", "工程", "AI", "開源"],
      min_post_tier: "sms_verified",
      welcome_title: "大家最近在生產環境導入 AI 工具遇到哪些真實踩坑經驗？",
      welcome_body:
        "歡迎分享實際工程案例、效能調校、架構取捨或開源工具推薦。本版為 Lv.1 實體門號去重真人版，拒絕 AI 洗版農場。"
    },
    %{
      slug_key: "finance-investing",
      title: "投資理財",
      description: "台股、美股、ETF、總體經濟與資產配置交流（Lv.2 強驗證真人專區，防詐騙群組）。",
      tags: ["投資", "理財", "台股", "美股"],
      min_post_tier: "verified_human",
      welcome_title: "投資理財專區規範：禁止報明牌與導流私訊群組",
      welcome_body:
        "本版採 Lv.2 一證一號門檻，大幅提高詐騙免洗帳號成本。歡迎分享財報拆解、資產配置邏輯與風險管理心得。"
    },
    %{
      slug_key: "digital-life",
      title: "數位生活",
      description: "手機、電腦硬體、生產力工具、電信資費與日常消費情報（Lv.1 一般真人版）。",
      tags: ["數位", "3C", "生活"],
      min_post_tier: "sms_verified",
      welcome_title: "今年最讓你覺得物超所值的數位工具或 3C 配件是什麼？",
      welcome_body:
        "分享真實使用心得，拒絕業配水軍洗評分！點擊上方「只看真人」即可過濾未驗證訪客留言。"
    },
    %{
      slug_key: "elix-feedback",
      title: "Elix 站務與建議",
      description: "產品功能建議、Bug 回報、看板治理透明討論與版本更新公告（Lv.0 完全開放）。",
      tags: ["站務", "回饋", "治理"],
      min_post_tier: "basic",
      welcome_title: "Elix V3 公測啟動：功能建議與問題回報集中串",
      welcome_body:
        "所有看板皆公開版主操作日誌（Audit Log），演算法提供純時間序與真人熱度切換。歡迎在此留下任何使用回饋！"
    }
  ]

  @doc "Returns the static launch board definitions."
  def launch_boards, do: @launch_boards

  @doc "Idempotently seeds the 6 V3 launch boards and their welcome threads."
  def seed! do
    account = ensure_seed_account!()

    results =
      Enum.map(@launch_boards, fn spec ->
        board = ensure_board!(account, spec)
        thread_status = ensure_welcome_thread!(account, board, spec)
        %{board_id: board.hosted_board_id, title: board.title, thread: thread_status}
      end)

    {:ok, %{seed_did: account.did, boards: results}}
  end

  defp ensure_seed_account! do
    case Repo.get_by(HostedAccount, handle: @seed_handle) do
      %HostedAccount{} = existing ->
        {:ok, upgraded} = HostedCustody.set_trust_tier(existing.did, 2)
        upgraded

      nil ->
        {:ok, created} =
          HostedCustody.register(%{
            handle: @seed_handle,
            auth_method: "passkey",
            auth_subject: @seed_auth_subject
          })

        {:ok, upgraded} = HostedCustody.set_trust_tier(created.did, 2)
        upgraded
    end
  end

  defp ensure_board!(%HostedAccount{} = account, spec) do
    intent_id = "v3_seed_board_" <> spec.slug_key

    case Store.create_board(%{
           intent_id: intent_id,
           author_did: account.did,
           title: spec.title,
           description: spec.description,
           tags: spec.tags,
           posting_policy: %{"min_post_tier" => spec.min_post_tier}
         }) do
      {:ok, board} ->
        board

      {:error, _reason} ->
        # Fallback lookup if board title already existed from a prior run.
        Store.list_public_boards()
        |> Enum.find(&(&1.title == spec.title))
        |> case do
          nil -> PostingGate.get_board("general")
          found -> found
        end
    end
  end

  defp ensure_welcome_thread!(%HostedAccount{} = account, board, spec) do
    op_id = "op_v3_seed_" <> spec.slug_key
    entity_id = "thr_v3_seed_" <> spec.slug_key

    case OpStore.create_op("thread", entity_id) do
      nil ->
        payload_map = %{
          "boardId" => board.hosted_board_id,
          "title" => spec.welcome_title,
          "content" => spec.welcome_body,
          "createdAt" => DateTime.utc_now() |> DateTime.to_iso8601()
        }

        payload_json = Jason.encode!(payload_map)

        unsigned = %{
          "op_id" => op_id,
          "author_did" => account.did,
          "entity_type" => "thread",
          "entity_id" => entity_id,
          "op_type" => "insert",
          "payload" => payload_json
        }

        {:ok, signature} = HostedCustody.sign_op(account, unsigned)

        true =
          IdentityCache.verify_signature(
            account.did,
            HostedCustody.canonical_op_signing_payload(unsigned),
            signature
          )

        op = %{
          op_id: op_id,
          author_did: account.did,
          entity_type: "thread",
          entity_id: entity_id,
          op_type: "insert",
          payload: payload_json,
          signature: signature,
          schema_version: AnsibleRelay.Protocol.current_version(),
          received_at: DateTime.utc_now() |> DateTime.to_iso8601()
        }

        case OpStore.append(op) do
          {:ok, log_id} ->
            Projector.project_op(op, log_id)
            :created

          {:error, :duplicate} ->
            :existing
        end

      _existing ->
        :existing
    end
  end
end
