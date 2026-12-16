defmodule AnsibleRelay.CommunitySession do
  @moduledoc """
  Internal hosted-session check for the isolated exchange. The action is
  intentionally generic. Do not forward QR, role, peer or device material.
  This check alone does not establish subject uniqueness or device occupancy.
  """
  alias AnsibleRelay.{HostedCustody, ClientIntegrity}

  @action "community_exchange"
  @platforms %{
    "ios" => {"ios_app_attest", "APP_ATTEST_VERIFIED"},
    "android" => {"android_play_integrity", "MEETS_DEVICE_INTEGRITY"},
    "web" => {"web_recaptcha", "RECAPTCHA_PASSED"}
  }

  def check(token, proof) do
    with {:ok, %{session: session, account: account}} <- HostedCustody.get_session(token),
         {platform, verdict} <- Map.get(@platforms, session.client_type),
         true <- session.integrity_platform == platform and session.did == account.did,
         true <- account.custody_class == "hosted_custody" and is_nil(account.exported_at),
         true <- is_map(proof) and proof["platform"] == platform,
         {:ok, %{platform: ^platform, action: @action, verdict: ^verdict}} <-
           ClientIntegrity.verify(proof, @action),
         {:ok, %{session: ^session, account: fresh}} <- HostedCustody.get_session(token),
         true <-
           fresh.did == account.did and is_nil(fresh.exported_at) and
             fresh.custody_class == "hosted_custody" do
      {:ok, %{did: fresh.did, platform: session.client_type}}
    else
      {:error, _, %{reason_code: code}} -> {:error, code}
      _ -> {:error, "verification_pending"}
    end
  end
end
