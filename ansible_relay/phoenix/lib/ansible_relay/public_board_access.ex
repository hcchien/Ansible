defmodule AnsibleRelay.PublicBoardAccess do
  import Plug.Conn
  import Ecto.Query

  alias AnsibleRelay.{
    Repo,
    HostedCustody,
    HostedQualifications,
    HostedContentPolicy,
    ReputationTier
  }

  alias AnsibleRelay.Db.HostedAccount
  alias AnsibleRelay.ForumHost.{PostingGate, BoardAccessPolicy}
  alias AnsibleRelay.Web.Plugs.VerifyHostedSession
  defp require!(ok, status, code), do: unless(ok, do: Repo.rollback({status, code, %{}}))

  def board(id, boards) do
    b = if id in boards, do: PostingGate.get_board(id)

    if b && b.hosted_board_id == id && Regex.match?(~r/^[a-zA-Z0-9_-]+$/, id) &&
         b.content_visibility == "public" &&
         BoardAccessPolicy.requirement_for(b.access_policy, :read) == {:ok, "public"} &&
         BoardAccessPolicy.requirement_for(b.access_policy, :post) in [
           {:ok, "posting_policy"},
           {:ok, "public"}
         ],
       do: b
  end

  def minimum(b), do: ReputationTier.to_trust_tier(PostingGate.min_post_tier(b))

  def allowed?(a, b) do
    a && a.custody_class == "hosted_custody" && a.trust_tier >= minimum(b) &&
      "suspended" not in HostedQualifications.failure_details(a).qualification_failures &&
      HostedContentPolicy.check_required_attributes(b, a) == :ok
  end

  def auth(conn) do
    case System.get_env("CONSENSUS_WEB_ORIGIN", "https://elix.cool") do
      "https://elix.cool" -> authenticate(conn, ["https://elix.cool", "https://www.elix.cool"])
      origin -> auth(conn, origin)
    end
  end

  def auth(conn, origin), do: authenticate(conn, [origin])

  defp authenticate(conn, origins) do
    with {:ok, token} <- VerifyHostedSession.extract_token(conn),
         {:ok, %{account: a, session: s}} <- HostedCustody.get_session(token),
         true <- a.custody_class == "hosted_custody" do
      a =
        Repo.one!(from(u in HostedAccount, where: u.id == ^a.id, lock: "FOR SHARE"))
        |> HostedQualifications.effective()

      require!("forum:post" in s.scopes, 403, "board_restricted")

      if get_req_header(conn, "authorization") == [] do
        case get_req_header(conn, "origin") do
          [origin] -> require!(origin in origins, 403, "board_restricted")
          _ -> Repo.rollback({403, "board_restricted", %{}})
        end
      end

      {a, s}
    else
      _ -> Repo.rollback({401, "login_required", %{}})
    end
  end
end
