defmodule AnsibleRelay.ClientIntegrity.Verifier do
  @moduledoc """
  Unified behaviour for P0 hardware/client integrity verification gates.

  Each platform adapter (`AppAttestVerifier`, `PlayIntegrityVerifier`,
  `RecaptchaVerifier`) implements `verify/3` and returns either:

    * `{:ok, result_map}` with normalized verification metadata (`platform`,
      `action`, `verdict`, and platform-specific non-PII attributes), or
    * `{:error, reason_code, detail}` where `reason_code` is a stable,
      Constitution Base Rule 4 reason code returned to clients and metrics.
  """

  @type verification_result :: %{
          required(:platform) => String.t(),
          required(:action) => String.t(),
          required(:verdict) => String.t(),
          optional(:key_id) => String.t(),
          optional(:hostname) => String.t(),
          optional(:package_name) => String.t()
        }

  @callback verify(proof :: map(), context :: map(), opts :: keyword()) ::
              {:ok, verification_result()} | {:error, reason_code :: String.t(), detail :: String.t()}
end
