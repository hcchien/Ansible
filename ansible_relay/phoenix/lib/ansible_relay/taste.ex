defmodule AnsibleRelay.Taste do
  @moduledoc "Board-scoped signed review attachments. No reader preferences."
  import Plug.Conn
  import Ecto.Query
  alias AnsibleRelay.{Repo, PublicBoardAccess, HostedCustody, HostedContentPolicy}
  alias AnsibleRelay.Db.HostedContent
  alias AnsibleRelay.ForumHost.Moderation
  @external_resource "priv/taste.json"
  @items File.read!("priv/taste.json") |> Jason.decode!()
  @external_resource "priv/taste_examples.json"
  @examples File.read!("priv/taste_examples.json") |> Jason.decode!()
  @base ~w(intent_id revision version)
  @fields ~w(domain item_id experienced sentiment disclosure confirmed_aspects matching_opt_in)
  defp check(ok, status \\ 422, code \\ "invalid_review"),
    do: unless(ok, do: Repo.rollback({status, code, %{}}))

  defp now, do: System.system_time(:millisecond)

  def call(conn, id, parts) do
    c =
      fetch_query_params(conn)
      |> put_resp_header("cache-control", "private, no-store")
      |> put_resp_content_type("application/json")

    result =
      Repo.transaction(fn ->
        b =
          PublicBoardAccess.board(
            id,
            String.split(System.get_env("TASTE_BOARDS", ""), ",", trim: true)
          )

        check(b, 404, "not_found")
        dispatch(c, b, id, parts, c.method, c.query_params, c.body_params)
      end)

    case result do
      {:ok, data} -> send_resp(c, 200, Jason.encode!(data))
      {:error, {status, code, _}} -> send_resp(c, status, Jason.encode!(%{code: code}))
    end
  end

  defp hidden(b),
    do:
      Moderation.moderation_state(b.hosted_board_id).removed_posts |> MapSet.new(& &1.target_ref)

  defp dispatch(_, b, id, [type], "GET", %{"domain" => domain} = q, _)
       when type in ~w(catalog candidates) do
    paused = System.get_env("TASTE_PAUSE_MATCHING") == "1"
    check(map_size(q) == 1 and domain in ~w(food film))
    items = Enum.filter(@items, &(&1["domain"] == domain))
    removed = hidden(b)

    rows =
      if type == "catalog" || paused,
        do: [],
        else:
          Repo.query!(
            """
            SELECT r.state,h.payload->>'title',h.author_handle,h.entity_id,
              (SELECT count(*) FROM hosted_contents v WHERE v.entity_type='reaction' AND NOT v.deleted AND v.payload->>'targetId'=h.entity_id AND v.visibility='public')
            FROM taste_reviews r JOIN hosted_contents h ON h.board_id=r.board AND h.entity_type='thread' AND h.entity_id=r.post
            WHERE r.board=$1 AND NOT h.deleted AND h.visibility='public' AND h.sig_verified
              AND r.state->>'domain'=$2 AND r.state->>'publication_id'=h.publication_id
              AND r.state->>'matching_opt_in'='true' AND r.state->>'superseded' IS NULL
            ORDER BY h.created_at DESC,h.entity_id LIMIT 501
            """,
            [id, domain],
            log: false
          ).rows

    check(length(rows) <= 500, 503, "incomplete")

    reviews =
      for [r, title, handle, p, likes] <- rows, not MapSet.member?(removed, p) do
        Map.take(
          r,
          @fields ++
            ~w(author post_id at version revision signed_document signature public_key until)
        )
        |> Map.merge(%{
          "handle" => handle,
          "title" => title,
          "likes" => likes,
          "pending" => (r["until"] || 0) > now()
        })
      end

    %{
      paused: paused,
      catalog_version: 1,
      complete: true,
      items: items,
      reviews: reviews,
      assist: if(System.get_env("TASTE_ASSIST") == "1", do: @examples[domain])
    }
  end

  defp dispatch(c, b, id, [kind, p], method, q, params)
       when kind in ~w(reviews moderation) and method in ~w(GET PUT DELETE POST) do
    check(q == %{} and is_map(params))
    write = method != "GET"
    if write, do: Repo.query!("SELECT pg_advisory_xact_lock(hashtext($1))", ["taste:" <> id])

    h =
      Repo.one(
        from(t in HostedContent,
          where:
            t.entity_type == "thread" and t.board_id == ^id and t.entity_id == ^p and
              not t.deleted and t.visibility == "public" and t.sig_verified,
          lock: "FOR SHARE"
        )
      )

    check(h && !MapSet.member?(hidden(b), p), 404, "not_found")

    old =
      case Repo.query!("SELECT state FROM taste_reviews WHERE board=$1 AND post=$2", [id, p],
             log: false
           ).rows do
        [[r]] -> r
        [] -> %{}
      end

    version = old["version"] || 0

    if !write do
      check(kind == "reviews")

      active =
        old["publication_id"] == h.publication_id && old["matching_opt_in"] && !old["superseded"]

      %{
        revision: h.revision,
        version: version,
        author: h.author_did,
        review: if(active, do: Map.take(old, @fields)),
        audit: old["audit"] || []
      }
    else
      {a, _} = PublicBoardAccess.auth(c, System.get_env("TASTE_WEB_ORIGIN", "https://elix.cool"))
      check(match?({:ok, _}, Ecto.UUID.cast(params["intent_id"])))

      hash =
        :crypto.hash(:sha256, :erlang.term_to_binary({method, a.did, params}, [:deterministic]))
        |> Base.encode16()

      if hash == old["hash"] do
        %{version: version}
      else
        check(
          params["revision"] == h.revision and params["version"] == version and
            is_integer(params["version"]) and is_integer(params["revision"]),
          409,
          "stale_version"
        )

        next =
          case {kind, method} do
            {"moderation", "POST"} ->
              check(
                Map.keys(params) -- (@base ++ ~w(action reason)) == [] and
                  old["matching_opt_in"] == true
              )

              moderate(old, a, b, params)

            {"reviews", m} when m in ["PUT", "DELETE"] ->
              check(a.did == h.author_did, 403, "author_required")
              review(c, b, h, a, old, params, m)

            _ ->
              Repo.rollback({405, "method", %{}})
          end

        state = Map.merge(next, %{"version" => version + 1, "hash" => hash})

        Repo.query!(
          "INSERT INTO taste_reviews(board,post,state) VALUES($1,$2,$3) ON CONFLICT(board,post) DO UPDATE SET state=excluded.state",
          [id, p, state],
          log: false
        )

        %{version: version + 1}
      end
    end
  end

  defp dispatch(_, _, _, _, _, _, _), do: Repo.rollback({422, "invalid_request", %{}})

  defp review(c, b, h, a, old, p, m) do
    fields =
      if m == "DELETE" do
        check(Map.keys(p) -- @base == [])
        %{"matching_opt_in" => false}
      else
        check(
          Map.keys(p) -- (@base ++ @fields) == [] and p["matching_opt_in"] == true and
            is_boolean(p["experienced"]) and p["sentiment"] in ~w(like dislike) and
            p["disclosure"] in ~w(self independent gift paid related unknown)
        )

        check(Enum.any?(@items, &(&1["domain"] == p["domain"] and &1["item_id"] == p["item_id"])))
        aspects = p["confirmed_aspects"]
        labels = if p["domain"] == "food", do: ~w(flavor service ambience), else: ~w(story acting)

        check(
          is_map(aspects) and
            Enum.all?(aspects, fn {k, v} -> k in labels and v in ~w(like dislike) end)
        )

        check(
          PublicBoardAccess.allowed?(a, b) &&
            HostedContentPolicy.authorize(c, a, "thread", h.entity_id, "update", h.payload) == :ok,
          403,
          "board_restricted"
        )

        Repo.query!(
          "UPDATE taste_reviews SET state=state||'{\"superseded\":true}'::jsonb WHERE board=$1 AND post<>$2 AND state->>'author'=$3 AND state->>'item_id'=$4",
          [h.board_id, h.entity_id, a.did, p["item_id"]],
          log: false
        )

        Map.take(p, @fields)
      end

    doc =
      Map.merge(fields, %{
        "type" => "elix.publication.v1",
        "entity_type" => "taste_review",
        "post_id" => h.entity_id,
        "board" => h.board_id,
        "publication_id" => h.publication_id,
        "revision" => h.revision,
        "author" => a.did,
        "at" => now(),
        "version" => p["version"] + 1
      })

    {:ok, sig} = HostedCustody.sign_publication(a, doc)

    Map.take(old, ~w(audit until moderator appealed))
    |> Map.merge(doc)
    |> Map.merge(%{
      "signed_document" => doc,
      "signature" => sig,
      "public_key" => a.public_key_hex
    })
  end

  defp moderate(r, a, b, p) do
    action = p["action"]
    check(p["reason"] in ~w(disclosure duplicate experience correction))
    active = (r["until"] || 0) > now()
    mod = Moderation.moderator?(a.did, b)

    next =
      case action do
        "report" ->
          check(!r["reported"], 409, "already_reported")
          Map.put(r, "reported", true)

        "hold" ->
          check(mod and not active and r["author"] != a.did, 403, "moderator_required")

          Map.merge(r, %{"until" => now() + 86_400_000, "moderator" => a.did, "appealed" => false})

        "appeal" ->
          check(active && a.did == r["author"] && !r["appealed"], 403, "author_required")
          Map.put(r, "appealed", true)

        "release" ->
          check(
            mod && active && (!r["appealed"] || a.did != r["moderator"]),
            403,
            "independent_review_required"
          )

          Map.put(r, "until", 0)

        _ ->
          Repo.rollback({422, "invalid_action", %{}})
      end

    entry = %{
      "action" => action,
      "at" => now(),
      "reason" => p["reason"],
      "until" => next["until"]
    }

    Map.put(next, "audit", [entry | r["audit"] || []])
  end
end
