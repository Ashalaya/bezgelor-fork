defmodule BezgelorWorld.PublicEvent.Commands do
  @moduledoc """
  GM commands for public events and challenges (in your zone instance):

    * `/c event list` - defined, running and recently finished events
    * `/c event start <id>` - start an event (the zone's own, or any of its world)
    * `/c event stop <id> [success|failure|reset]` - end it (default failure)
    * `/c event advance <id> <objective> [n]` - advance an objective (activates it)
    * `/c event activate <id> <objective>`
    * `/c challenge list` - your unlocked and active challenges
    * `/c challenge unlock|start|abandon|cooldown <id>` - unlock, start (no area,
      start-location or cooldown checks), abandon, clear the cooldown
    * `/c challenge advance <id> [n]`

  Each returns the reply text. Logged `[PublicEvent] GM ...` / `[Challenge] GM ...`.
  """

  require Logger

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.Zone.Instance

  @event_usage "Usage: /c event list | start <id> | stop <id> [success|failure|reset] | advance <id> <objective> [n] | activate <id> <objective>"
  @challenge_usage "Usage: /c challenge list | unlock <id> | start <id> | abandon <id> | cooldown <id> | advance <id> [n]"

  @doc "Run `/c event` args for player `guid` in `zone`."
  def event(_args, nil, _guid), do: "Not in a zone."

  def event(["list"], zone, _guid) do
    %{running: running, defined: defined, finished: finished} = Instance.activity(zone, :public_events)

    running_text =
      Enum.map_join(running, "; ", fn e ->
        objectives =
          e.objective_states
          |> Enum.filter(&(&1.status == :active))
          |> Enum.map_join(", ", &"#{&1.id} #{&1.count}/#{&1.required}")

        "#{e.id} #{e.name} (#{e.members} in it) [#{objectives}]"
      end)

    defined_text = Enum.map_join(defined, ", ", &"#{&1.id} (#{&1.start}#{if &1.active, do: ", running", else: ""})")
    finished_text = finished |> Enum.take(5) |> Enum.map_join(", ", &"#{&1.id} #{&1.status}")

    "Running: #{if running == [], do: "none", else: running_text}. Defined here: #{if defined == [], do: "none", else: defined_text}. Finished: #{if finished == [], do: "none", else: finished_text}."
  end

  def event(["start", id], zone, guid) do
    with {id, ""} <- Integer.parse(id) do
      Logger.info("[PublicEvent] GM #{guid} starts #{id}")

      case Instance.activity(zone, {:start, id, :gm}) do
        :ok -> "Started #{Data.name(id)} (#{id})."
        {:error, reason} -> "Can't start #{id}: #{inspect(reason)}."
      end
    else
      _ -> @event_usage
    end
  end

  def event(["stop", id | how], zone, guid) do
    how = case how do
      ["success"] -> :success
      ["reset"] -> :reset
      _ -> :failure
    end

    with {id, ""} <- Integer.parse(id) do
      Logger.info("[PublicEvent] GM #{guid} stops #{id} (#{how})")

      case Instance.activity(zone, {:stop, id, how}) do
        :ok -> "Stopped #{id} (#{how})."
        {:error, reason} -> "Can't stop #{id}: #{inspect(reason)}."
      end
    else
      _ -> @event_usage
    end
  end

  def event(["advance", id, objective | n], zone, guid) do
    with {id, ""} <- Integer.parse(id),
         {objective, ""} <- Integer.parse(objective),
         {n, ""} <- Integer.parse(List.first(n, "1")) do
      Logger.info("[PublicEvent] GM #{guid} advances #{id} objective #{objective} by #{n}")

      case Instance.activity(zone, {:advance, id, objective, n}) do
        :ok -> "Advanced #{id} objective #{objective} by #{n}."
        {:error, reason} -> "Can't advance: #{inspect(reason)}."
      end
    else
      _ -> @event_usage
    end
  end

  def event(["activate", id, objective], zone, guid) do
    with {id, ""} <- Integer.parse(id),
         {objective, ""} <- Integer.parse(objective) do
      Logger.info("[PublicEvent] GM #{guid} activates #{id} objective #{objective}")

      case Instance.activity(zone, {:activate, id, objective}) do
        :ok -> "Activated #{id} objective #{objective}."
        {:error, reason} -> "Can't activate: #{inspect(reason)}."
      end
    else
      _ -> @event_usage
    end
  end

  def event(_args, _zone, _guid), do: @event_usage

  @doc "Run `/c challenge` args for player `guid` in `zone`."
  def challenge(_args, nil, _guid), do: "Not in a zone."

  def challenge(["list"], zone, guid) do
    case Instance.activity(zone, {:player_challenges, guid}) do
      nil ->
        "No challenge state."

      %{challenges: s} ->
        unlocked = for({id, %{unlocked: true}} <- s.records, do: id) |> Enum.sort()

        active =
          Enum.map_join(s.active, ", ", fn {id, r} ->
            "#{id} #{count_text(r.count)} (tier #{r.tier})"
          end)

        "Unlocked: #{if unlocked == [], do: "none", else: Enum.join(unlocked, " ")}. Active: #{if active == "", do: "none", else: active}."
    end
  end

  def challenge([op, id | rest], zone, guid) when op in ~w(unlock start abandon cooldown advance) do
    atom = %{"unlock" => :unlock, "start" => :activate, "abandon" => :abandon, "cooldown" => :clear_cooldown, "advance" => :advance}[op]

    with {id, ""} <- Integer.parse(id),
         {n, ""} <- Integer.parse(List.first(rest, "1")) do
      Logger.info("[Challenge] GM #{guid} #{op} #{id}")

      case Instance.activity(zone, {:challenge, guid, atom, id, n}) do
        :ok -> "Challenge #{id}: #{op} done."
        {:error, reason} -> "Challenge #{id}: #{inspect(reason)}."
      end
    else
      _ -> @challenge_usage
    end
  end

  def challenge(_args, _zone, _guid), do: @challenge_usage

  # A Combat challenge's count is weighted (a Fodder kill 0.38 at the default scale): whole numbers without ".0".
  defp count_text(n) when is_float(n) and n == trunc(n), do: Integer.to_string(trunc(n))
  defp count_text(n) when is_float(n), do: :erlang.float_to_binary(n, decimals: 2)
  defp count_text(n), do: to_string(n)
end
