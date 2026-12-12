defmodule Mix.Tasks.Bezgelor.Items.Openable do
  @shortdoc "Audit which boxes (loot bags, containers, unlock items) the server can open, by mechanism"

  @moduledoc """
  Prints the table of `BezgelorWorld.Items.Openability`: every box in the item table grouped by the
  mechanism that opens it (loot bag, salvage container, item spell, quest start), how many open now,
  how many do not, and the usual cause. It reads the client tables (`BEZGELOR_DATA_DIR`).

      mix bezgelor.items.openable
  """
  use Mix.Task

  alias BezgelorWorld.Items.Openability

  @impl true
  def run(_args) do
    Mix.Task.run("app.config")
    {:ok, _} = Application.ensure_all_started(:bezgelor_data)
    Mix.shell().info(Openability.render(Openability.table()))
  end
end
