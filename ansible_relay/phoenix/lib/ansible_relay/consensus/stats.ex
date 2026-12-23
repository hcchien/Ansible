defmodule AnsibleRelay.Consensus.Stats do
  @moduledoc "IAM-authenticated Cloud Run or a local Unix socket. No account data or private keys."
  alias AnsibleRelay.Repo

  def run(t, op, data \\ %{}) do
    case request(t, op, data) do
      {:ok, result} -> result
      :error when op == "queue" -> %{"queue" => [], "unavailable" => true}
      :error -> Repo.rollback({503, "analysis_key_unavailable", %{}})
    end
  end

  def publish(t, data), do: request(t, "publish", data)

  defp request(t, op, data) do
    msg = Map.merge(%{op: op, topic: t["id"], peer: t["peer"]}, data)

    case System.get_env("CONSENSUS_STATS_URL") do
      nil -> socket(msg, op)
      base -> remote(base, msg, op)
    end
  end

  defp remote(base, msg, op) do
    metadata =
      "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/identity?audience=" <>
        URI.encode_www_form(base)

    with true <- Regex.match?(~r|^https://elix-topic-stats-[a-z0-9.-]+\.run\.app$|, base),
         {:ok, %{status: 200, body: jwt}} <-
           Finch.build(:get, metadata, [{"metadata-flavor", "Google"}])
           |> Finch.request(AnsibleRelay.Finch, receive_timeout: 3000),
         {:ok, %{status: 200, body: raw}} <-
           Finch.build(
             :post,
             base <> "/stats",
             [{"authorization", "Bearer " <> jwt}, {"content-type", "application/json"}],
             Jason.encode!(msg)
           )
           |> Finch.request(AnsibleRelay.Finch,
             receive_timeout: if(op == "publish", do: 290_000, else: 20000)
           ),
         {:ok, %{} = res} <- Jason.decode(raw),
         false <- Map.has_key?(res, "error") do
      {:ok, res}
    else
      _ -> :error
    end
  rescue
    _ -> :error
  end

  defp socket(msg, op) do
    with path when is_binary(path) <- System.get_env("CONSENSUS_SOCKET"),
         {:ok, s} <-
           :gen_tcp.connect(
             {:local, String.to_charlist(path)},
             0,
             [:binary, active: false, packet: 4, send_timeout: 5000],
             3000
           ) do
      try do
        with :ok <- :gen_tcp.send(s, Jason.encode!(msg)),
             {:ok, raw} <- :gen_tcp.recv(s, 0, if(op == "publish", do: 290_000, else: 20_000)),
             {:ok, %{} = result} <- Jason.decode(raw),
             false <- Map.has_key?(result, "error") do
          {:ok, result}
        else
          _ -> :error
        end
      after
        :gen_tcp.close(s)
      end
    else
      _ -> :error
    end
  end
end
