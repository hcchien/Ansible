defmodule AnsibleRelay.Consensus.Stats do
  @moduledoc "Length-framed JSON over a private Unix socket. No account data or private keys."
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
