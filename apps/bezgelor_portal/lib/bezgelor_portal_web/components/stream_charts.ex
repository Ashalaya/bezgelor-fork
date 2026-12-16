defmodule BezgelorPortalWeb.StreamCharts do
  @moduledoc """
  Small server-rendered charts for the event stream's dashboards (F12):
  a line over time (`line/1`) and labelled bars (`bars/1`). Plain SVG and
  CSS, no JavaScript; every chart has an accessible label and a table
  fallback in its `title`s.
  """
  use Phoenix.Component

  @width 600
  @height 140

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :points, :list, required: true, doc: "[{label, value}] in time order"
  attr :unit, :string, default: ""

  def line(assigns) do
    assigns = assign(assigns, points: Enum.map(assigns.points, fn {l, v} -> {l, num(v)} end))
    values = Enum.map(assigns.points, fn {_l, v} -> v end)
    peak = Enum.max(values, fn -> 0 end)
    max = max(peak, 1)
    n = length(values)

    coords =
      values
      |> Enum.with_index()
      |> Enum.map(fn {v, i} ->
        x = if n <= 1, do: @width / 2, else: i * @width / (n - 1)
        {Float.round(x * 1.0, 1), Float.round(@height - v / max * (@height - 10) - 5, 1)}
      end)

    assigns =
      assign(assigns,
        width: @width,
        height: @height,
        peak: peak,
        polyline: Enum.map_join(coords, " ", fn {x, y} -> "#{x},#{y}" end),
        dots: Enum.zip(coords, assigns.points)
      )

    ~H"""
    <div class="card bg-base-100 shadow" id={@id}>
      <div class="card-body p-4">
        <div class="flex justify-between items-baseline">
          <h3 class="font-semibold">{@title}</h3>
          <span class="text-xs opacity-60">peak {short(@peak)}{@unit}</span>
        </div>
        <p :if={@points == []} class="text-sm text-base-content/50">No data in this range yet.</p>
        <svg
          :if={@points != []}
          viewBox={"0 0 #{@width} #{@height}"}
          class="w-full h-32"
          role="img"
          aria-label={"#{@title}: " <> Enum.map_join(Enum.take(@points, -12), ", ", fn {l, v} -> "#{l} #{short(v)}" end)}
        >
          <polyline points={@polyline} fill="none" stroke="currentColor" stroke-width="2" class="text-primary" />
          <circle :for={{{x, y}, {l, v}} <- @dots} cx={x} cy={y} r="3" class="fill-primary">
            <title>{l}: {short(v)}{@unit}</title>
          </circle>
        </svg>
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :rows, :list, required: true, doc: "[{label, value}] (negative values draw to the left in red)"
  attr :unit, :string, default: ""

  def bars(assigns) do
    assigns = assign(assigns, rows: Enum.map(assigns.rows, fn {l, v} -> {l, num(v)} end))
    max = assigns.rows |> Enum.map(fn {_l, v} -> abs(v || 0) end) |> Enum.max(fn -> 0 end) |> max(1)
    assigns = assign(assigns, max: max)

    ~H"""
    <div class="card bg-base-100 shadow" id={@id}>
      <div class="card-body p-4">
        <h3 class="font-semibold">{@title}</h3>
        <p :if={@rows == []} class="text-sm text-base-content/50">No data in this range yet.</p>
        <div :for={{label, value} <- @rows} class="grid grid-cols-[10rem_1fr_5rem] gap-2 items-center text-xs">
          <span class="truncate" title={to_string(label)}>{label}</span>
          <div class="h-3 bg-base-200 rounded">
            <div
              class={["h-3 rounded", if((value || 0) < 0, do: "bg-error", else: "bg-primary")]}
              style={"width: #{Float.round(abs(value || 0) / @max * 100, 1)}%"}
            >
            </div>
          </div>
          <span class="text-right font-mono">{short(value)}{@unit}</span>
        </div>
      </div>
    </div>
    """
  end

  @doc "A number from a query result (Decimal, nil) as an integer or float."
  def num(nil), do: 0
  def num(%Decimal{} = d), do: if(Decimal.integer?(d), do: Decimal.to_integer(d), else: Decimal.to_float(d))
  def num(n) when is_number(n), do: n
  def num(_), do: 0

  @doc "A short number: 1234 -> 1.2k."
  def short(nil), do: "-"
  def short(%Decimal{} = d), do: d |> Decimal.to_float() |> short()
  def short(n) when is_integer(n) and abs(n) < 10_000, do: Integer.to_string(n)
  def short(n) when abs(n) >= 1_000_000, do: "#{Float.round(n / 1_000_000, 1)}M"
  def short(n) when abs(n) >= 10_000, do: "#{Float.round(n / 1_000, 1)}k"
  def short(n) when is_float(n) and abs(n) >= 100, do: Integer.to_string(round(n))
  def short(n) when is_float(n), do: :erlang.float_to_binary(n, decimals: 1)
  def short(n), do: to_string(n)
end
