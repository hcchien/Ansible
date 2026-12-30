defmodule AnsibleRelay.V3Seeder do
  @moduledoc """
  Opt-in development/test fixture seeder: creates 6 launch topic boards with
  appropriate `min_post_tier` levels (`Lv.0`, `Lv.1`, `Lv.2`) and publishes
  initial welcome threads via a dedicated `hosted_custody` seed author so
  development demos can exercise populated views. Disabled by default outside tests.
  """

  alias AnsibleRelay.{HostedCustody, HostedContentStore, Repo}
  alias AnsibleRelay.Db.HostedAccount
  alias AnsibleRelay.ForumHost.{PostingGate, Store}

  @seed_handle "elix_plaza_host"
  @seed_auth_subject "system:elix_plaza_host:v3"

  @launch_boards [
    %{
      slug_key: "open-square",
      title: "開放新手廣場",
      description: "零門檻交流區，歡迎剛加入 Elix 的朋友打招呼、測試發文與認識社群。",
      tags: ["新手", "廣場", "開放"],
      min_post_tier: "basic",
      welcome_title: "歡迎來到 Elix 社群討論平台！",
      welcome_body: "Elix 社群討論平台，歡迎閱讀與參與討論。你可以在這裡打招呼、分享日常，或到其他看板尋找感興趣的話題。"
    },
    %{
      slug_key: "tw-current-affairs",
      title: "台灣時事",
      description: "公共政策、社會新聞與在地時事討論，歡迎閱讀與參與討論。",
      tags: ["台灣", "時事", "公共議題"],
      min_post_tier: "verified_human",
      welcome_title: "台灣時事版開版說明：歡迎分享觀點與資料",
      welcome_body: "歡迎在此分享公共議題的相關資料與不同觀點，並尊重他人的意見。"
    },
    %{
      slug_key: "tech-engineering",
      title: "科技工程",
      description: "軟體開發、AI、資安、系統架構與開源專案交流，歡迎閱讀與參與討論。",
      tags: ["科技", "工程", "AI", "開源"],
      min_post_tier: "sms_verified",
      welcome_title: "大家最近在生產環境導入 AI 工具遇到哪些真實踩坑經驗？",
      welcome_body: "歡迎分享實際工程案例、效能調校、架構取捨或開源工具推薦。"
    },
    %{
      slug_key: "finance-investing",
      title: "投資理財",
      description: "台股、美股、ETF、總體經濟與資產配置交流，歡迎閱讀與參與討論。",
      tags: ["投資", "理財", "台股", "美股"],
      min_post_tier: "verified_human",
      welcome_title: "投資理財專區規範：禁止報明牌與導流私訊群組",
      welcome_body: "請勿在本版推薦明牌或導流至私訊群組。歡迎分享財報拆解、資產配置邏輯與風險管理心得。"
    },
    %{
      slug_key: "digital-life",
      title: "數位生活",
      description: "手機、電腦硬體、生產力工具、電信資費與日常消費情報，歡迎閱讀與參與討論。",
      tags: ["數位", "3C", "生活"],
      min_post_tier: "sms_verified",
      welcome_title: "今年最讓你覺得物超所值的數位工具或 3C 配件是什麼？",
      welcome_body: "歡迎分享數位工具與 3C 配件的使用心得、評測或選購建議。"
    },
    %{
      slug_key: "elix-feedback",
      title: "Elix 站務與建議",
      description: "產品功能建議、Bug 回報、看板治理透明討論與版本更新公告（Lv.0 完全開放）。",
      tags: ["站務", "回饋", "治理"],
      min_post_tier: "basic",
      welcome_title: "Elix V3 公測啟動：功能建議與問題回報集中串",
      welcome_body: "歡迎在此提出產品功能建議、回報問題，或討論看板治理與版本更新。"
    }
  ]

  @doc "Returns the static launch board definitions."
  def launch_boards, do: @launch_boards

  @doc "Idempotently seeds the 6 V3 launch boards and their welcome threads."
  def seed! do
    unless Application.get_env(:ansible_relay, :demo_seed_enabled, false) do
      raise "Demo seeding is disabled. Use ELIX_DEMO_SEED_ENABLED=true only for explicit demo environments."
    end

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

      {:error, :duplicate_intent} ->
        # The seed copy may have changed since this board was created. Keep the
        # existing board, including any subsequent edits, without duplicating it.
        existing_seed_board(account, intent_id) || fallback_board(spec)

      {:error, _reason} ->
        fallback_board(spec)
    end
  end

  defp existing_seed_board(account, intent_id) do
    case Repo.get_by(AnsibleRelay.Db.ForumHostAcceptedIntent,
           intent_id: intent_id,
           author_did: account.did,
           action: "create_board",
           result_kind: "forum_host_board"
         ) do
      nil -> nil
      intent -> Repo.get(AnsibleRelay.Db.ForumHostBoard, intent.result_id)
    end
  end

  # Fallback lookup if board title already existed from a prior run.
  defp fallback_board(spec) do
    Store.list_public_boards()
    |> Enum.find(&(&1.title == spec.title))
    |> case do
      nil -> PostingGate.get_board("general")
      found -> found
    end
  end

  defp ensure_welcome_thread!(%HostedAccount{} = account, board, spec) do
    entity_id = "thr_v3_seed_" <> spec.slug_key

    case HostedContentStore.get("thread", entity_id) do
      nil ->
        {:ok, _} =
          HostedContentStore.write(nil, account, %{
            "entity_type" => "thread",
            "entity_id" => entity_id,
            "action" => "insert",
            "payload" => %{
              "boardId" => board.hosted_board_id,
              "title" => spec.welcome_title,
              "content" => spec.welcome_body
            }
          })

        :created

      _ ->
        :existing
    end
  end
end
