defmodule BezgelorBots.CastResult do
  @moduledoc """
  Why the server refused a cast, in words a program can act on (docs/design/bot-link.md). The codes are the client's
  CastResult enum, as `BezgelorWorld.Spell.Caster` and `BezgelorWorld.Spell.Vital` send them.
  """

  @names %{
    0x04 => "unknown_spell",
    0x06 => "cancelled",
    0x0D => "already_casting",
    0x0E => "cooldown",
    0x0F => "cooldown",
    0x11 => "prerequisite",
    0x22 => "moving",
    0x39 => "dead",
    0x5A => "no_target",
    0xA6 => "no_line_of_sight",
    0xB6 => "no_charges"
  }

  # A class resource or any other vital the caster has too little of
  @resources [0xA7, 0xAF, 0xB1] ++ Enum.to_list(0x32..0x38)

  # A stun, a root, a fear ... on the caster
  @controlled [
                73,
                75,
                77,
                79,
                81,
                85,
                158,
                159,
                200,
                204,
                208,
                212,
                216,
                220,
                224,
                228,
                232,
                236,
                240,
                244,
                248
              ] ++
                [260, 266, 271, 292, 297, 302]

  @doc "The word for a code; `other` for one without its own."
  @spec name(non_neg_integer()) :: String.t()
  def name(code) when code in @resources, do: "no_resource"
  def name(code) when code in @controlled, do: "controlled"
  def name(code), do: Map.get(@names, code, "other")
end
