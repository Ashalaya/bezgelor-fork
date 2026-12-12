defmodule Mix.Tasks.Bezgelor.DisposableGuard do
  @shortdoc "Refuses when a test world's database is not its own (runs before ecto tasks)"

  @moduledoc """
  The test world's guard rails (`BezgelorDb.DisposableGuard`) for the Mix database tasks: the
  `ecto.migrate`, `ecto.rollback` and `ecto.drop` aliases of this app (and so `ecto.reset`) run it
  first. A node that is neither disposable nor a test world (live, development) is never probed;
  in test it does nothing.

      mix bezgelor.disposable_guard
  """

  use Mix.Task

  @impl true
  def run(_args) do
    Mix.Task.run("app.config")
    check!()
  end

  @doc "Runs the check, opening the database only when the node is a disposable test world."
  @spec check!() :: :ok
  def check! do
    facts = BezgelorDb.DisposableGuard.facts()

    if facts.disposable or facts.handoff_client do
      {:ok, _, _} =
        Ecto.Migrator.with_repo(BezgelorDb.Repo, fn _repo ->
          BezgelorDb.DisposableGuard.enforce!(facts: facts)
        end)
    else
      BezgelorDb.DisposableGuard.enforce!(facts: facts)
    end

    :ok
  end
end
