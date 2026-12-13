defmodule BezgelorProtocol.TrustChecks do
  @moduledoc """
  Every limit and tolerance of the server's checks on what a client tells it,
  in one place (bez-6kch, bez-rsud, bez-49xy; docs/design/designed-values.md,
  "Trust checks"). The client is open (its messages are published, bots speak
  them), so the server checks what a client claims instead of taking it:

    * **movement** (`BezgelorProtocol.MovementCheck`): each position the client
      sends against how far the player could have moved;
    * **zone** (`BezgelorProtocol.WorldZone`): the WorldZone worked out from the
      position and the map, not the client's ClientZoneChange;
    * **rate limit** (`BezgelorProtocol.RateLimit`): messages per connection and
      family.

  Modes for movement and the rate limit: `:off` (no check), `:log` (check and
  log violations, change nothing: the default while the limits are tuned against
  real clients, and what the day-one bot needs) and `:reject` (refuse what fails:
  a position is snapped back, a message dropped, a sustained flood disconnected).
  A production release sets the rate limit to `:reject` (config/runtime.exs,
  `RATE_LIMIT_MODE`); the movement check stays `:log`.
  The zone's `source` is `:server` (the map decides, the client's report is only
  compared) or `:client` (the client's report, as before).

  Override any key in config, per check (a keyword list or a map, merged over
  the defaults):

      config :bezgelor_protocol, :trust_checks,
        movement: [mode: :reject, tolerance: 1.5],
        rate_limit: [mode: :log, families: %{chat: {5, 20}}],
        zone: [source: :server]

  Values are read on each use, so tests and a running server can change them.
  """

  # Movement (m/s, m, ms). Every value is our choice; the bases are in
  # designed-values.md "Trust checks".
  @movement %{
    mode: :log,
    # A player on foot at MoveSpeedMultiplier 1. Creature2ModelInfo's common
    # runLand (4,082 of 4,328 models) is 10; a running player is about 7.
    run_speed: 10.0,
    # Mounted: run_speed * this * MountSpeedMultiplier (property 191).
    mount_factor: 2.0,
    # A dead player's ghost.
    ghost_factor: 2.0,
    # Speed multipliers below this count as this: slows are not enforced.
    min_speed_multiplier: 1.0,
    # The allowed speed times this.
    tolerance: 1.25,
    # The distance budget holds this many seconds of movement (lag stalls) ...
    burst_s: 2.0,
    # ... plus this many metres (a jump, rounding).
    slack_m: 5.0,
    # A dash (ClientDash) may move this far beyond the budget.
    dash_m: 15.0,
    # After the server changes what the player controls (death, resurrection,
    # mount) the next position the client sends within this time is taken as is.
    reanchor_ms: 5_000,
    # Violations after the first are logged as one summary per period.
    summary_every_ms: 10_000
  }

  # Messages per connection: per family {rate per second, burst}. Measured on a
  # real client (logs/dev.log, 2026-10-17 and 2026-10-22; designed-values.md): the
  # busiest second and ten seconds were movement 29 and 79, casts 11 and 84,
  # interactions 11 and 12, everything else 16 and 26, chat 1 (only emotes seen).
  @rate_limit %{
    mode: :log,
    families: %{
      movement: {40, 80},
      cast: {30, 60},
      chat: {5, 20},
      interaction: {15, 40},
      other: {30, 100}
    },
    # A pickup of the same loot repeated within this is dropped before the zone and not
    # counted, whatever the mode (the client sends one a frame until its grant arrives). 0: off.
    loot_repeat_ms: 1_000,
    # :reject: this many messages dropped within the window disconnect.
    flood_drops: 200,
    flood_window_ms: 10_000,
    summary_every_ms: 10_000
  }

  @zone %{source: :server}

  @defaults %{movement: @movement, rate_limit: @rate_limit, zone: @zone}

  @type mode :: :off | :log | :reject

  @doc "The movement check's settings."
  @spec movement() :: map()
  def movement, do: get(:movement)

  @doc "The rate limit's settings."
  @spec rate_limit() :: map()
  def rate_limit, do: get(:rate_limit)

  @doc "The zone's settings."
  @spec zone() :: map()
  def zone, do: get(:zone)

  @doc "The defaults, before config (for the designed-values register and tests)."
  @spec defaults() :: map()
  def defaults, do: @defaults

  defp get(check) do
    overrides = Application.get_env(:bezgelor_protocol, :trust_checks, []) |> fetch(check)

    Map.merge(Map.fetch!(@defaults, check), Map.new(overrides || []), fn
      _key, default, override when is_map(default) and is_map(override) ->
        Map.merge(default, override)

      _key, _default, override ->
        override
    end)
  end

  defp fetch(config, key) when is_list(config), do: Keyword.get(config, key)
  defp fetch(config, key) when is_map(config), do: Map.get(config, key)
  defp fetch(_config, _key), do: nil
end
