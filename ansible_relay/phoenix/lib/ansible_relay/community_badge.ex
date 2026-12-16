defmodule AnsibleRelay.CommunityBadge do
  @moduledoc """
  Isolated synthetic verifier for the Issuer's consent projection.
  Holds only per-subject high-water marks. Never returns a cached positive.
  """
  use GenServer

  def start_link({key, source, clock}) when byte_size(key) == 32,
    do: GenServer.start_link(__MODULE__, {key, source, clock})

  def init({key, source, clock}), do: {:ok, {key, source, clock, %{}}}

  def read(pid, "did:example:" <> _ = did) do
    GenServer.call(pid, {:read, did}, 1500)
  catch
    :exit, _ -> %{}
  end

  def read(_, _), do: %{}

  def handle_call({:read, did}, _, {key, source, clock, versions} = state) do
    nonce = :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)

    with {:ok, raw, signature} <- source.(did, nonce),
         true <- is_binary(raw) and byte_size(raw) <= 1024,
         true <- :crypto.verify(:eddsa, :none, raw, signature, [key, :ed25519]),
         {:ok, ["elix:cv:status:v1", ^did, ^nonce, v, visible, until]} <- Jason.decode(raw),
         true <- is_integer(v) and v >= 0 and is_boolean(visible) and is_integer(until),
         now = clock.(),
         true <- until > now and until <= now + 15,
         {prev, old} = Map.get(versions, did, {-1, false}),
         true <- v > prev or (v == prev and (old or not visible)) do
      {:reply, if(visible, do: %{community_verified: true}, else: %{}),
       {key, source, clock, Map.put(versions, did, {v, visible})}}
    else
      _ -> {:reply, %{}, state}
    end
  rescue
    _ -> {:reply, %{}, state}
  catch
    _, _ -> {:reply, %{}, state}
  end
end
