defmodule AnsibleRelay.V3EmailAuth do
  @moduledoc """
  Cryptographically verified Email 6-digit OTP authentication for V3
  `hosted_custody` accounts.

  Security invariants:
    * Plaintext email addresses are NEVER persisted in PostgreSQL — only a keyed
      HMAC (`email_hmac`) is stored on the short-lived challenge row.
    * The 6-digit OTP is stored strictly as a keyed HMAC (`code_hash`) and
      compared in constant time.
    * Strict 5-attempt cap and 10-minute TTL with atomic row-lock consumption.
    * Fails closed (`{:error, :email_otp_unconfigured}`) when no real email
      delivery adapter is configured.
  """

  import Ecto.Query

  alias AnsibleRelay.{HostedCustody, Repo}
  alias AnsibleRelay.Db.HostedEmailChallenge

  @challenge_ttl_seconds 600
  @max_attempts 5
  @email_regex ~r/\A[^\s@]+@[^\s@]+\.[^\s@]+\z/

  @doc """
  Starts an Email OTP ownership challenge (`purpose: "register" | "login"`).
  Delivers the 6-digit code via the configured `:v3_email_otp_sender` callback
  and returns `{:ok, %{challenge_id: ..., expires_at: ...}}`.
  """
  def start(params) when is_map(params) do
    purpose = params["purpose"] || "login"

    with true <- purpose in ~w(register login),
         {:ok, email} <- normalize_email(params["email"]),
         {:ok, handle} <- validate_purpose_handle(purpose, params["handle"]),
         {:ok, sender} <- fetch_sender() do
      code = generate_6_digit_code()
      challenge_id = "v3em_" <> (:crypto.strong_rand_bytes(24) |> Base.url_encode64(padding: false))
      expires_at = DateTime.add(DateTime.utc_now(), @challenge_ttl_seconds, :second)

      attrs = %{
        challenge_id: challenge_id,
        purpose: purpose,
        handle: handle,
        email_hmac: hmac_hex("email", email),
        code_hash: hmac_hex("otp:" <> challenge_id, code),
        attempts: 0,
        expires_at: expires_at
      }

      case %HostedEmailChallenge{} |> HostedEmailChallenge.changeset(attrs) |> Repo.insert() do
        {:ok, row} ->
          case sender.(email, code, purpose) do
            :ok ->
              {:ok,
               %{
                 challenge_id: row.challenge_id,
                 purpose: row.purpose,
                 expires_at: DateTime.to_iso8601(row.expires_at)
               }}

            {:error, reason} ->
              _ = Repo.delete(row)
              {:error, {:email_delivery_failed, reason}}
          end

        {:error, _} ->
          {:error, :challenge_creation_failed}
      end
    else
      false -> {:error, :invalid_purpose}
      {:error, _} = err -> err
    end
  end

  def start(_), do: {:error, :invalid_request}

  @doc """
  Verifies a single-use Email OTP code and proves inbox ownership before
  registering or authenticating the `hosted_custody` account.
  """
  def verify(challenge_id, email, code)
      when is_binary(challenge_id) and is_binary(email) and is_binary(code) do
    with {:ok, normalized_email} <- normalize_email(email),
         trimmed_code <- String.trim(code),
         true <- Regex.match?(~r/\A\d{6}\z/, trimmed_code),
         {:ok, row} <- consume_challenge(challenge_id, normalized_email, trimmed_code) do
      case row.purpose do
        "register" ->
          HostedCustody.register(%{
            handle: row.handle,
            auth_method: "email",
            auth_subject: normalized_email
          })

        "login" ->
          HostedCustody.authenticate(%{
            auth_method: "email",
            auth_subject: normalized_email
          })
      end
    else
      false -> {:error, :invalid_code}
      {:error, _} = err -> err
    end
  end

  def verify(_, _, _), do: {:error, :invalid_code}

  # --- Internal Helpers ---

  defp consume_challenge(challenge_id, normalized_email, code) do
    expected_email_hmac = hmac_hex("email", normalized_email)
    expected_code_hash = hmac_hex("otp:" <> challenge_id, code)
    now = DateTime.utc_now()

    Repo.transaction(fn ->
      row =
        Repo.one(
          from(c in HostedEmailChallenge,
            where: c.challenge_id == ^challenge_id,
            lock: "FOR UPDATE"
          )
        )

      cond do
        is_nil(row) ->
          Repo.rollback(:invalid_challenge)

        not is_nil(row.consumed_at) ->
          Repo.rollback(:consumed_challenge)

        DateTime.compare(row.expires_at, now) != :gt ->
          Repo.rollback(:expired_challenge)

        row.attempts >= @max_attempts ->
          Repo.rollback(:too_many_attempts)

        not Plug.Crypto.secure_compare(row.email_hmac, expected_email_hmac) ->
          Repo.rollback(:invalid_challenge)

        not Plug.Crypto.secure_compare(row.code_hash, expected_code_hash) ->
          row
          |> Ecto.Changeset.change(attempts: row.attempts + 1)
          |> Repo.update!()

          {:mismatch, row.attempts + 1}

        true ->
          updated =
            row
            |> Ecto.Changeset.change(consumed_at: now)
            |> Repo.update!()

          {:verified, updated}
      end
    end)
    |> case do
      {:ok, {:verified, row}} -> {:ok, row}
      {:ok, {:mismatch, _}} -> {:error, :invalid_code}
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate_purpose_handle("register", handle), do: HostedCustody.validate_available_handle(handle)
  defp validate_purpose_handle("login", _handle), do: {:ok, nil}

  defp normalize_email(email) when is_binary(email) do
    normalized = email |> String.trim() |> String.downcase()

    if byte_size(normalized) >= 5 and byte_size(normalized) <= 254 and
         Regex.match?(@email_regex, normalized) do
      {:ok, normalized}
    else
      {:error, :invalid_email}
    end
  end

  defp normalize_email(_), do: {:error, :invalid_email}

  defp fetch_sender do
    case Application.get_env(:ansible_relay, :v3_email_otp_sender) do
      fun when is_function(fun, 3) -> {:ok, fun}
      _ -> {:error, :email_otp_unconfigured}
    end
  end

  defp generate_6_digit_code do
    <<num::unsigned-32>> = :crypto.strong_rand_bytes(4)
    num |> rem(1_000_000) |> Integer.to_string() |> String.pad_leading(6, "0")
  end

  defp hmac_hex(domain, value) do
    secret =
      Application.get_env(:ansible_relay, :hosted_custody_master_key) ||
        "dev-only-hosted-custody-master-key-change-in-production"

    :crypto.mac(:hmac, :sha256, secret, "elix:v3_email_otp:v1:" <> domain <> ":" <> value)
    |> Base.encode16(case: :lower)
  end
end
