defmodule BezgelorWorld.Spell.LinearProxy do
  @moduledoc """
  ProxyLinearAE (Spell4Effects type 19): the spell dataBits00 cast at points along a line, one
  after another (521 rows in 141 spells: Strafing Run, Earthen Wave, Head Rush, Root Eruption,
  Shadow Spines, Spew Iron Ore).

  Designed reading of the columns (the client only names the type and NexusForever has no
  handler; see `docs/design/designed-values.md`, "ProxyLinearAE places its casts on a line"):

    * dataBits00: the Spell4 to cast (512 of the 521 values name one).
    * dataBits01: the line's direction, in degrees from the caster's facing (a float; left
      positive, as TelegraphDamage.rotationDegrees): 0 ahead, 180 behind, 90 to the side.
    * dataBits02: how far along that direction the first point is, in metres (a float).
    * dataBits03: how many points (an integer, 1 to 12).
    * dataBits04: milliseconds between one point and the next.
    * dataBits05: a turn of each step's direction from the line's, in degrees (12 rows).
    * dataBits06: metres between one point and the next (a float; negative comes back).

  The parent spells' own telegraphs fit this reading: Strafing Run 33980 (180, 6 m, 10 points
  6 m apart) draws a 57.5 m rectangle from 5 m to 62.5 m behind the caster; 56376 (0, 12 m, 10
  points 6 m apart) one from 12 m to 69.5 m ahead; the Boulderback test spell 36540 (0, 13 m, 2
  points 10 m apart) circles at 13 m and 23 m; Earthen Wave 77707 (0, 0 m, 6 points 8 m apart)
  a 48 m strip from 4 m behind.
  """

  alias BezgelorCore.Telegraph

  @type point :: %{
          position: {float(), float(), float()},
          yaw: float(),
          at_ms: non_neg_integer()
        }

  @pi :math.pi()

  @doc """
  The points of a ProxyLinearAE row from `origin` facing `yaw` (radians): each point's
  position, the line's facing there, and how long after the first it is cast.
  """
  @spec points(map(), {number(), number(), number()}, number()) :: [point()]
  def points(effect, {_, _, _} = origin, yaw) do
    line = yaw + radians(float(effect, :dataBits01))
    step_yaw = line + radians(float(effect, :dataBits05))
    start = Telegraph.point_for_telegraph(origin, line + @pi / 2, float(effect, :dataBits02))
    spacing = float(effect, :dataBits06)
    interval = int(effect, :dataBits04)

    for k <- 0..(max(int(effect, :dataBits03), 1) - 1) do
      %{
        position: Telegraph.point_for_telegraph(start, step_yaw + @pi / 2, k * spacing),
        yaw: line,
        at_ms: k * interval
      }
    end
  end

  @doc "The Spell4 a ProxyLinearAE row casts."
  @spec spell4_id(map()) :: non_neg_integer()
  def spell4_id(effect), do: int(effect, :dataBits00)

  defp radians(degrees), do: degrees * @pi / 180

  defp int(effect, key) do
    case Map.get(effect, key) do
      n when is_integer(n) and n >= 0 and n < 0xFFFF_FFFF -> n
      _ -> 0
    end
  end

  defp float(effect, key) do
    case Map.get(effect, key) do
      n when is_integer(n) ->
        case <<n::unsigned-little-32>> do
          <<f::float-little-32>> -> f
          _ -> 0.0
        end

      f when is_float(f) ->
        f

      _ ->
        0.0
    end
  end
end
