defmodule BezgelorWorld.Latency.Commands do
  @moduledoc """
  `/c latency` (#2498): the round trips every connection has reported so far, one system line
  per connection that has samples, worst p95 first. Reads the live table
  (`BezgelorProtocol.Latency.Table`) and nothing else, so it never calls into another
  connection's process; staff only (`server.view_metrics`), and names only, never addresses.
  """

  alias BezgelorProtocol.Latency
  alias BezgelorProtocol.Latency.Table

  # How many lines one answer holds; the rest are counted.
  @max_lines 40

  @doc "The answer's system lines."
  @spec lines() :: [String.t()]
  def lines do
    case Table.rows() |> Enum.map(&summarise/1) |> Enum.reject(&is_nil/1) do
      [] ->
        ["No samples yet."]

      summaries ->
        summaries = Enum.sort_by(summaries, & &1.p95, :desc)
        {shown, rest} = Enum.split(summaries, @max_lines)

        Enum.map(shown, &line/1) ++
          case rest do
            [] -> []
            more -> ["and #{length(more)} more"]
          end
    end
  end

  defp summarise(%{latency: %Latency{} = latency} = row) do
    case Latency.summary(latency) do
      nil ->
        nil

      summary ->
        Map.put(summary, :name, row[:character_name] || "unknown")
    end
  end

  defp summarise(_row), do: nil

  defp line(summary) do
    "#{summary.name}: #{summary.samples} samples, p50 #{summary.p50} ms, " <>
      "p95 #{summary.p95} ms, max #{summary.max} ms"
  end
end
