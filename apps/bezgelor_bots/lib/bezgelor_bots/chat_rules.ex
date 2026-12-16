defmodule BezgelorBots.ChatRules do
  @moduledoc """
  How much a bot may say (docs/plans/2026-12-14-player-bots-spec.md, section 10): a line near it every 5 minutes, one
  in its group every 30 seconds, and a whisper only to somebody who whispered to it. Pure.

  Somebody who whispers to a bot learns that it is one: when its program does not answer within 2 seconds, the
  server does, once an hour per person (`BezgelorBots.Body`).
  """

  # Milliseconds; chosen, docs/design/designed-values.md, "Bots".
  @every %{say: 300_000, party: 30_000}
  @conversation 600_000
  @label_every 3_600_000

  defstruct last: %{}, heard: %{}, labelled: %{}

  @type t :: %__MODULE__{}

  @spec reply() :: String.t()
  def reply, do: "I'm a bot: a program plays this character."

  @doc "A whisper from `name` arrived."
  @spec heard(t(), String.t(), integer()) :: t()
  def heard(rules, name, now), do: put_in(rules.heard[key(name)], now)

  @doc "Whether a line may go out now."
  @spec allow(t(), atom(), term(), integer()) :: {:ok, t()} | {:wait, non_neg_integer()} | :no
  def allow(rules, :whisper, {to, _text}, now) do
    case rules.heard[key(to)] do
      at when is_integer(at) and now - at <= @conversation ->
        {:ok, put_in(rules.labelled[key(to)], now)}

      _ ->
        :no
    end
  end

  def allow(rules, channel, _text, now) do
    case rules.last[channel] do
      at when is_integer(at) ->
        if now - at >= @every[channel],
          do: said(rules, channel, now),
          else: {:wait, @every[channel] - (now - at)}

      nil ->
        said(rules, channel, now)
    end
  end

  defp said(rules, channel, now), do: {:ok, put_in(rules.last[channel], now)}

  @doc "Whether the server tells `name` now that this is a bot: not when they were answered within the hour."
  @spec label(t(), String.t(), integer()) :: {boolean(), t()}
  def label(rules, name, now) do
    case rules.labelled[key(name)] do
      at when is_integer(at) and now - at < @label_every -> {false, rules}
      _ -> {true, put_in(rules.labelled[key(name)], now)}
    end
  end

  defp key(name), do: name |> BezgelorDb.BotNames.bare() |> String.downcase()
end
