defmodule AnsibleRelay.Consensus.NewsEvidence do
  @moduledoc "Revalidate the private news projection before publishing. Never fetch publisher URLs."
  alias AnsibleRelay.Repo

  def verify!(d) do
    fetch = Application.get_env(:ansible_relay, :editorial_articles, &articles/1)

    with {:ok, docs} <- fetch.(d),
         true <- length(Enum.uniq_by(docs, & &1["publisher_group"])) >= 4,
         refs when is_list(refs) <- d["evidence_refs"],
         true <- length(Enum.uniq(refs)) in 2..10,
         true <- Enum.all?(d["evidence"], fn {_, s} -> Enum.any?(docs, &same?(&1, s)) end),
         links <- Enum.map(refs, &get_in(d, ["evidence", &1, "url"])),
         true <- Enum.all?(links, &is_binary/1) and length(Enum.uniq(links)) == length(refs) do
      links
    else
      {:error, :unavailable} -> Repo.rollback({503, "news_unavailable", %{}})
      _ -> Repo.rollback({409, "draft_unavailable", %{}})
    end
  end

  defp same?(a, s),
    do:
      a["id"] == s["id"] and a["revision"] == s["revision"] and a["title"] == s["text"] and
        a["canonical_url"] == s["url"] and a["source_id"] == s["source_id"] and
        a["publisher_group"] == s["group"]

  defp articles(d) do
    base = System.fetch_env!("EDITORIAL_MESH_URL")
    token = System.fetch_env!("EDITORIAL_MESH_TOKEN")
    true = Regex.match?(~r|^https://[a-z0-9.-]+\.run\.app$|, base) and byte_size(token) >= 32

    meta =
      "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/identity?audience=" <>
        URI.encode_www_form(base)

    {:ok, %{status: 200, body: jwt}} = get(meta, [{"metadata-flavor", "Google"}])

    headers = [
      {"authorization", "Bearer " <> token},
      {"x-serverless-authorization", "Bearer " <> jwt}
    ]

    pages(base <> "/v1/events/" <> d["event"] <> "/articles", headers, d, "", [], 5)
  rescue
    _ -> {:error, :unavailable}
  end

  defp get(url, headers),
    do:
      Finch.build(:get, url, headers)
      |> Finch.request(AnsibleRelay.Finch, receive_timeout: 3500, pool_timeout: 1000)

  defp pages(_, _, _, _, _, 0), do: {:error, :unavailable}

  defp pages(url, h, d, cursor, acc, left) do
    with {:ok, %{status: 200, body: body}} <-
           get(url <> "?limit=100&cursor=" <> URI.encode_www_form(cursor), h),
         {:ok, p} <- Jason.decode(body),
         true <-
           p["state"] == "active" and p["event_id"] == d["event"] and
             p["revision"] == d["revision"] do
      docs =
        Enum.filter(p["items"], fn a ->
          with {:ok, expiry, _} <- DateTime.from_iso8601(a["valid_until"]) do
            a["event_id"] == d["event"] and is_binary(a["publisher_group"]) and
              a["publisher_group"] != "" and a["rights"] in ["link", "excerpt"] and
              DateTime.compare(expiry, DateTime.utc_now()) == :gt
          else
            _ -> false
          end
        end) ++ acc

      case p["has_more"] do
        false -> {:ok, docs}
        true -> pages(url, h, d, p["cursor"], docs, left - 1)
      end
    else
      false -> {:error, :stale}
      {:ok, %{status: status}} when status in [404, 410] -> {:error, :stale}
      _ -> {:error, :unavailable}
    end
  end
end
