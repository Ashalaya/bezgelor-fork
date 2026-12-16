defmodule BezgelorPortalWeb.Telemetry.Buckets do
  @moduledoc """
  The fixed histogram buckets of the exported duration metrics
  (`BezgelorPortalWeb.Telemetry.Export`, `docs/observability.md`). A sample goes
  into the first bucket whose bound is above it; the last bucket is `+Inf`.
  The bounds are in the unit of the metric: milliseconds or microseconds.
  """

  @doc "Bounds by name, for the docs and the tests."
  @spec all() :: %{atom() => [number()]}
  def all do
    %{
      zone_tick_ms: [5, 10, 25, 50, 100, 125, 175, 250, 500, 1000],
      creature_tick_ms: [0.5, 1, 2, 5, 10, 25, 50, 100, 250],
      http_ms: [5, 10, 25, 50, 100, 250, 500, 1000, 2500, 5000],
      query_ms: [1, 2, 5, 10, 25, 50, 100, 250, 500, 1000, 5000],
      queue_ms: [0.5, 1, 5, 10, 25, 50, 100, 250, 1000],
      packet_us: [10, 25, 50, 100, 250, 500, 1000, 2500, 5000, 10_000],
      hook_us: [10, 50, 100, 500, 1000, 5000, 10_000, 50_000, 250_000]
    }
  end

  defmodule ZoneTickMs do
    @moduledoc false
    use Peep.Buckets.Custom, buckets: [5, 10, 25, 50, 100, 125, 175, 250, 500, 1000]
  end

  defmodule CreatureTickMs do
    @moduledoc false
    use Peep.Buckets.Custom, buckets: [0.5, 1, 2, 5, 10, 25, 50, 100, 250]
  end

  defmodule HttpMs do
    @moduledoc false
    use Peep.Buckets.Custom, buckets: [5, 10, 25, 50, 100, 250, 500, 1000, 2500, 5000]
  end

  defmodule QueryMs do
    @moduledoc false
    use Peep.Buckets.Custom, buckets: [1, 2, 5, 10, 25, 50, 100, 250, 500, 1000, 5000]
  end

  defmodule QueueMs do
    @moduledoc false
    use Peep.Buckets.Custom, buckets: [0.5, 1, 5, 10, 25, 50, 100, 250, 1000]
  end

  defmodule PacketUs do
    @moduledoc false
    use Peep.Buckets.Custom, buckets: [10, 25, 50, 100, 250, 500, 1000, 2500, 5000, 10_000]
  end

  defmodule HookUs do
    @moduledoc false
    use Peep.Buckets.Custom, buckets: [10, 50, 100, 500, 1000, 5000, 10_000, 50_000, 250_000]
  end
end
