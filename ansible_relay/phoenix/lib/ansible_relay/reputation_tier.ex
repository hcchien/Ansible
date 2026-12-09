defmodule AnsibleRelay.ReputationTier do
  @moduledoc """
  Single source of truth for reputation tier ordering and V3 `trust_tier`
  (`0` / `1` / `2`) interoperability.

  Human assurance orders:
    `basic` (Lv.0) < `sms_verified` / `humanity_limited` (Lv.1) <
    `verified_human` (Lv.2) < `unique_human` (Lv.2).

  `dns_verified` remains a legacy non-human reputation signal.
  Unknown tiers rank below `basic` so they never satisfy a gate.
  """

  @ranks %{
    "basic" => 1,
    "dns_verified" => 2,
    "sms_verified" => 3,
    "humanity_limited" => 3,
    "verified_human" => 4,
    "unique_human" => 5
  }
  @allowed_min_post_tiers ~w(basic sms_verified humanity_limited verified_human unique_human)

  @doc "Tier values a board posting policy may require."
  def allowed_min_post_tiers, do: @allowed_min_post_tiers

  @doc "Returns true when the value is a valid `min_post_tier` gate (string or V3 integer 0/1/2)."
  def valid_min_post_tier?(tier) when is_binary(tier), do: tier in @allowed_min_post_tiers
  def valid_min_post_tier?(tier) when tier in [0, 1, 2], do: true
  def valid_min_post_tier?(_), do: false

  @doc "Maps V3 integer `trust_tier` (0/1/2) to canonical reputation tier string."
  def from_trust_tier(0), do: "basic"
  def from_trust_tier(1), do: "sms_verified"
  def from_trust_tier(2), do: "verified_human"
  def from_trust_tier(_), do: "basic"

  @doc "Maps a reputation tier string to the V3 integer `trust_tier` (0/1/2)."
  def to_trust_tier("verified_human"), do: 2
  def to_trust_tier("unique_human"), do: 2
  def to_trust_tier("sms_verified"), do: 1
  def to_trust_tier("humanity_limited"), do: 1
  def to_trust_tier(_), do: 0

  @doc "Normalizes a V3 integer tier (0/1/2) or tier string into a canonical tier string."
  def normalize(tier) when tier in [0, 1, 2], do: from_trust_tier(tier)
  def normalize(tier) when is_binary(tier), do: tier
  def normalize(_), do: nil

  @doc "Higher rank = higher trust. Unknown tiers rank 0 (prevents downgrade attacks)."
  def rank(tier) when tier in [0, 1, 2], do: rank(from_trust_tier(tier))
  def rank(tier) when is_binary(tier), do: Map.get(@ranks, tier, 0)
  def rank(_tier), do: 0

  @doc "Returns true when `current_tier` satisfies `required_tier`."
  def meets?(current_tier, required_tier), do: rank(current_tier) >= rank(required_tier)

  @doc "Derives a tier from an issuer-verified credential and its signed claims."
  def for_credential(credential_type, credential) do
    credential_type
    |> AnsibleRelay.HumanAssurance.from_credential(credential)
    |> AnsibleRelay.HumanAssurance.compatibility_tier()
  end
end
