defmodule AnsibleRelay.Consensus.Witness do
  @moduledoc """
  Queries the isolated Issuer for consented participants only. No response,
  topic, action, or participant key leaves Relay. No positive is cached.
  """

  @path "/trusted-chain/internal/v1/consensus-status"
  @header "x-elix-consensus-mac"
  @did ~r/^did:elix:z[a-z2-7]{51}[aq]$/

  def enabled?, do: config() != :error

  def check([]), do: {:ok, MapSet.new()}

  def check(subjects) do
    with {origin, secret} <- config() do
      subjects
      |> Enum.uniq()
      |> Enum.chunk_every(16)
      |> Task.async_stream(&request(origin, secret, &1),
        max_concurrency: 4,
        timeout: 5_000,
        on_timeout: :kill_task
      )
      |> Enum.reduce_while({:ok, MapSet.new()}, fn
        {:ok, {:ok, active}}, {:ok, acc} -> {:cont, {:ok, MapSet.union(active, acc)}}
        _, _ -> {:halt, :error}
      end)
    end
  end

  defp config do
    with origin when is_binary(origin) <- System.get_env("ELIX_CV_CONSENSUS_ISSUER"),
         %URI{scheme: "https", host: host, userinfo: nil, path: path, query: nil, fragment: nil} <-
           URI.parse(origin),
         true <- is_binary(host) and host != "" and path in [nil, "", "/"],
         key when is_binary(key) <- System.get_env("ELIX_CV_CONSENSUS_KEY"),
         {:ok, <<secret::binary-size(32)>>} <- Base.decode16(key, case: :mixed),
         true <- secret != <<0::256>> do
      {String.trim_trailing(origin, "/"), secret}
    else
      _ -> :error
    end
  end

  defp request(origin, secret, subjects) do
    nonce = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

    body =
      Jason.encode!(%{nonce: nonce, issued_at: System.system_time(:second), subjects: subjects})

    headers = [{"content-type", "application/json"}, {@header, mac(secret, "request", body)}]

    with {:ok, %Finch.Response{status: 200, headers: response_headers, body: raw}} <-
           Finch.build(:post, origin <> @path, headers, body)
           |> Finch.request(AnsibleRelay.Finch, receive_timeout: 3_500, pool_timeout: 1_000),
         [received] <- for({@header, value} <- response_headers, do: value) do
      verify_response(raw, received, secret, nonce, subjects, System.system_time(:second))
    else
      _ -> :error
    end
  rescue
    _ -> :error
  end

  @doc false
  def verify_response(raw, received, secret, nonce, subjects, now) do
    with true <- is_binary(raw) and byte_size(raw) <= 2048,
         expected = mac(secret, "response", raw),
         true <- Plug.Crypto.secure_compare(received, expected),
         {:ok, %{"nonce" => ^nonce, "issued_at" => ts, "active" => active} = response} <-
           Jason.decode(raw),
         true <- map_size(response) == 3 and is_integer(ts) and abs(now - ts) <= 15,
         true <- is_list(active) and length(active) <= length(subjects),
         true <- length(active) == length(Enum.uniq(active)),
         true <- Enum.all?(active, &(is_binary(&1) and Regex.match?(@did, &1) and &1 in subjects)) do
      {:ok, MapSet.new(active)}
    else
      _ -> :error
    end
  end

  defp mac(secret, kind, payload) do
    :crypto.mac(:hmac, :sha256, secret, "elix:cv:consensus-" <> kind <> ":v1:" <> payload)
    |> Base.url_encode64(padding: false)
  end
end
