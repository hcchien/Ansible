defmodule AnsibleRelay.Companions do
  @moduledoc "Consent to one public activity, bound to the current signed thread revision."
  import Plug.Conn
  import Ecto.Query
  alias AnsibleRelay.{Repo, PublicBoardAccess, HostedCustody, HostedContentPolicy}
  alias AnsibleRelay.Db.HostedContent
  alias AnsibleRelay.ForumHost.Moderation

  def boards, do: String.split(System.get_env("COMPANION_BOARDS", ""), ",", trim: true)
  def paused?, do: System.get_env("COMPANION_PAUSED") == "1"

  defp require!(condition, status \\ 422), do: unless(condition, do: Repo.rollback(status))
  defp now, do: System.system_time(:second)

  def call(c, id, post) do
    c =
      c
      |> fetch_query_params()
      |> put_resp_header("cache-control", "private, no-store")
      |> put_resp_content_type("application/json")

    result =
      Repo.transaction(fn ->
        require!(c.method in ~w(GET POST) and c.query_params == %{})
        board = PublicBoardAccess.board(id, boards())
        require!(board, 404)
        # Serialize changes with edits and deletions of the underlying post.
        query =
          from(h in HostedContent,
            where:
              h.board_id == ^id and h.entity_type == "thread" and h.entity_id == ^post and
                h.visibility == "public" and not h.deleted and h.sig_verified
          )

        h = Repo.one(if c.method == "POST", do: from(x in query, lock: "FOR UPDATE"), else: query)

        require!(
          h &&
            not Enum.any?(Moderation.moderation_state(id).removed_posts, &(&1.target_ref == post)),
          404
        )

        state =
          case Repo.query!(
                 "SELECT state FROM companion_events WHERE board=$1 AND post=$2",
                 [id, post],
                 log: false
               ).rows do
            [[s]] -> s
            [] -> %{}
          end

        version = state["version"] || 0

        event =
          if state["publication"] == h.publication_id and state["revision"] == h.revision and
               (state["until"] || 0) > now(),
             do: state["event"]

        if c.method == "GET" do
          %{
            version: version,
            revision: h.revision,
            author: h.author_did,
            paused: paused?(),
            event: event,
            now: now()
          }
        else
          {a, _} =
            PublicBoardAccess.auth(c, System.get_env("COMPANION_WEB_ORIGIN", "https://elix.cool"))

          p = c.body_params
          require!(is_map(p) and p["version"] === version and p["revision"] === h.revision, 409)
          action = p["action"]

          fields =
            case action do
              "invite" -> ~w(domain area day period)
              x when x in ~w(confirm remove) -> ~w(target)
              x when x in ~w(join leave cancel report) -> []
              _ -> Repo.rollback(422)
            end

          require!(
            Enum.sort(Map.keys(p)) == Enum.sort(~w(action revision version consent) ++ fields) and
              p["consent"] === true
          )

          # Reject stale decisions before a posting check consumes a rate-limit slot.
          if action == "invite", do: require!(is_nil(event), 409), else: require!(event, 409)

          if action == "report" do
            require!(
              match?(
                {:ok, _, _},
                Moderation.create_report(%{
                  board_id: id,
                  target_kind: "thread",
                  target_ref: post,
                  reporter_did: a.did,
                  reason_code: "harassment",
                  note: "公開找伴活動"
                })
              ),
              429
            )

            %{reported: true}
          else
            if action in ~w(invite join confirm) do
              require!(
                !paused?() and PublicBoardAccess.allowed?(a, board) and
                  HostedContentPolicy.authorize(c, a, "post", post, "insert", %{
                    "boardId" => id,
                    "threadId" => post
                  }) == :ok,
                403
              )
            end

            # Per-event exclusion is never sent to readers, nor reused on a new invitation.
            excluded = if event, do: state["excluded"] || [], else: []
            require!(action != "join" or a.did not in excluded, 403)
            next = transition(event, h.author_did, a, p)

            excluded =
              case action do
                "remove" -> [p["target"] | excluded]
                "cancel" -> []
                _ -> excluded
              end

            doc =
              Map.merge(p, %{
                "type" => "elix.publication.v1",
                "entity_type" => "companion",
                "author" => a.did,
                "board" => id,
                "post" => post,
                "publication_id" => h.publication_id,
                "at" => now()
              })

            case HostedCustody.sign_publication(a, doc) do
              {:ok, sig} ->
                saved = %{
                  version: version + 1,
                  publication: h.publication_id,
                  revision: h.revision,
                  event: next,
                  excluded: excluded,
                  until: next["until"] || 0,
                  document: doc,
                  signature: sig
                }

                Repo.query!(
                  "INSERT INTO companion_events(board,post,state) VALUES($1,$2,$3) ON CONFLICT(board,post) DO UPDATE SET state=EXCLUDED.state",
                  [id, post, saved],
                  log: false
                )

                %{version: version + 1}

              _ ->
                Repo.rollback(403)
            end
          end
        end
      end)

    case result do
      {:ok, data} -> send_resp(c, 200, Jason.encode!(data))
      {:error, status} when is_integer(status) -> send_resp(c, status, "{}")
      {:error, {status, code, _}} -> send_resp(c, status, Jason.encode!(%{code: code}))
    end
  end

  defp transition(nil, host, a, %{"action" => "invite"} = p) do
    require!(host == a.did, 403)

    require!(
      p["domain"] in ~w(food film) and p["area"] in ~w(北部 中部 南部 東部 離島) and
        p["period"] in ~w(上午 下午 晚上)
    )

    require!(is_binary(p["day"]) and Regex.match?(~r/\A\d{4}-\d\d-\d\d\z/, p["day"]))
    hour = %{"上午" => 12, "下午" => 18, "晚上" => 24}[p["period"]]

    case Date.from_iso8601(p["day"]) do
      {:ok, date} ->
        expiry =
          DateTime.new!(date, ~T[00:00:00]) |> DateTime.to_unix() |> Kernel.+((hour - 8) * 3600)

        require!(expiry > now() and expiry <= now() + 90 * 86400)
        Map.merge(Map.take(p, ~w(domain area day period)), %{"until" => expiry, "members" => %{}})

      _ ->
        Repo.rollback(422)
    end
  end

  defp transition(nil, _, _, _), do: Repo.rollback(409)

  defp transition(event, host, a, p) do
    members = event["members"]
    target = p["target"]

    case p["action"] do
      "cancel" when a.did == host ->
        nil

      "join" when a.did != host ->
        require!(!Map.has_key?(members, a.did) and map_size(members) < 50, 409)
        put_in(event, ["members", a.did], %{"handle" => a.handle, "confirmed" => false})

      "leave" when is_map_key(members, a.did) ->
        update_in(event["members"], &Map.delete(&1, a.did))

      "remove" when a.did == host and is_map_key(members, target) ->
        update_in(event["members"], &Map.delete(&1, target))

      "confirm" when a.did == host and is_map_key(members, target) ->
        require!(members[target]["confirmed"] == false, 409)
        put_in(event, ["members", target, "confirmed"], true)

      _ ->
        Repo.rollback(403)
    end
  end
end
