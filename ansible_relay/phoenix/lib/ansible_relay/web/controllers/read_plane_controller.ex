defmodule AnsibleRelay.Web.Controllers.ReadPlaneController do
  @moduledoc """
  Unified Read Plane HTTP controller mounted directly on the single V3 Elix
  Core API (Phoenix Modular Monolith).

  Reads authoritative current content directly, without an Op projector or
  HTTP Delta Poller. Keeps legacy feed field aliases for Thin Client compatibility.
  """

  import Plug.Conn

  alias AnsibleRelay.HostedCustody
  alias AnsibleRelay.ReadModel.Queries
  alias AnsibleRelay.Web.Plugs.VerifyHostedSession

  # GET /api/v1/explore?cursor=&limit=&sort=chronological|human_weighted&min_trust_tier=0|1|2
  def explore(conn, %{"scope" => "boards"} = params) do
    read_json(conn, fn -> Queries.guest_home(query_opts(params)) end)
  end

  def explore(conn, params) do
    read_json(conn, fn -> Queries.explore(query_opts(params)) end)
  end

  # GET /api/v1/home?reader=did:...&cursor=&limit=&sort=&min_trust_tier=
  def home(conn, params) do
    reader = resolve_reader_did(conn, params)

    if is_binary(reader) and reader != "" do
      read_json(conn, fn -> Queries.home(reader, query_opts(params)) end)
    else
      read_json(conn, fn -> Queries.guest_home(query_opts(params)) end)
    end
  end

  def private_home(conn, params) do
    conn =
      conn
      |> put_resp_header("cache-control", "private, no-store")
      |> VerifyHostedSession.call(["forum:read"])

    if conn.halted do
      conn
    else
      account = conn.assigns.hosted_account

      opts =
        query_opts(params)
        |> Keyword.put(:viewer_did, account.did)
        |> Keyword.put(:personal_home, true)
        |> Keyword.put(:private_authors, AnsibleRelay.PrivateAuthors.list(account.id))
        |> Keyword.put(:subscribed_boards, AnsibleRelay.BoardSubscriptions.list(account.id))

      read_json(conn, fn -> Queries.home(account.did, opts) end)
    end
  end

  # POST /api/v1/timeline  body: {dids: [...], cursor?, limit?, sort?, min_trust_tier?}
  def timeline(conn, params) do
    dids = params["dids"]

    if is_list(dids) do
      clean_dids = Enum.filter(dids, &is_binary/1)
      read_json(conn, fn -> Queries.for_authors(clean_dids, query_opts(params)) end)
    else
      send_json(conn, 422, %{error: "dids_required"})
    end
  end

  # GET /api/v1/board-feed?board_id=&cursor=&limit=&sort=&min_trust_tier=
  def board_feed(conn, params) do
    board_id = params["board_id"]

    if is_binary(board_id) and board_id != "" do
      read_json(conn, fn -> Queries.board_feed(board_id, query_opts(params)) end)
    else
      send_json(conn, 422, %{error: "board_id_required"})
    end
  end

  # GET /api/v1/thread/:thread_id?cursor=&limit=&min_trust_tier=
  def thread_feed(conn, %{"thread_id" => thread_id} = params) do
    if is_binary(thread_id) and thread_id != "" do
      read_json(conn, fn -> Queries.thread_feed(thread_id, query_opts(params)) end)
    else
      send_json(conn, 422, %{error: "thread_id_required"})
    end
  end

  # GET /api/v1/search?q=&limit=
  def search(conn, params) do
    q = params["q"] || ""
    limit = parse_int(params["limit"]) || 20
    read_json(conn, fn -> Queries.search(q, limit, query_opts(params)) end)
  end

  def engagement(conn, %{"targets" => targets} = params) when is_list(targets) do
    valid =
      length(targets) in 1..100 and
        Enum.all?(targets, fn
          %{"entity_type" => type, "entity_id" => id} ->
            type in ~w(thread post comment murmur note) and is_binary(id) and
              byte_size(id) in 1..250

          _ ->
            false
        end)

    if valid do
      conn
      |> put_resp_header("cache-control", "private, no-store")
      |> read_json(fn -> Queries.engagement(targets, query_opts(params)) end)
    else
      send_json(conn, 422, %{error: "invalid_engagement_targets"})
    end
  end

  def engagement(conn, _), do: send_json(conn, 422, %{error: "invalid_engagement_targets"})

  # GET /api/v1/boards/:board_id/audit-log?limit=
  def board_audit_log(conn, %{"board_id" => board_id} = params) do
    limit = parse_int(params["limit"]) || 50
    read_json(conn, fn -> Queries.board_audit_log(board_id, limit) end)
  end

  defp resolve_reader_did(conn, params) do
    case VerifyHostedSession.extract_token(conn) do
      {:ok, token} ->
        case HostedCustody.get_session(token) do
          {:ok, %{account: account}} -> account.did
          _ -> params["reader"]
        end

      _ ->
        params["reader"]
    end
  end

  defp query_opts(params) do
    sort =
      case params["sort"] do
        "human_weighted" -> "human_weighted"
        _ -> "chronological"
      end

    min_tier =
      case parse_int(params["min_trust_tier"]) do
        t when t in [0, 1, 2] -> t
        _ -> 0
      end

    [
      cursor: parse_int(params["cursor"]),
      limit: parse_int(params["limit"]) || 50,
      sort: sort,
      min_trust_tier: min_tier,
      include_engagement: params["include_engagement"] not in [false, "false"],
      content_only: params["content_only"] in [true, "true"],
      roots_only: params["roots_only"] in [true, "true"],
      viewer_did: public_viewer(params["viewer"] || params["reader"])
    ]
  end

  # Presentation hint for an already-public reaction; never an authorization.
  defp public_viewer("did:" <> rest = did) when byte_size(rest) in 1..250, do: did
  defp public_viewer(_), do: nil

  defp parse_int(nil), do: nil
  defp parse_int(v) when is_integer(v), do: v

  defp parse_int(v) when is_binary(v) do
    case Integer.parse(v) do
      {n, _} -> n
      :error -> nil
    end
  end

  defp parse_int(_), do: nil

  defp read_json(conn, query) do
    {microseconds, body} = :timer.tc(query)

    conn
    |> put_resp_header("server-timing", "read;dur=#{Float.round(microseconds / 1000, 2)}")
    |> send_json(200, body)
  end

  defp send_json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end
