defmodule BezgelorWorld.TestWorldGuard do
  @moduledoc """
  The test world's boot check as seen from the world server (docs/design/test-world.md, "Guard
  rails"). The rules and the check itself are `BezgelorDb.DisposableGuard`, which already ran
  before anything was written (first child after the Repo in `BezgelorDb.Application`, and in
  `BezgelorDb.Release.migrate/0` and `seed/0`). The world server runs it once more at its own
  start, after `BezgelorWorld.InstanceGuard`; it never changes the answer, it only says it again
  where the world's other boot checks are. A second check runs later, against live itself: the
  handoff `hello` carries live's database fingerprint, and a test world with the same one keeps
  its world port closed (`BezgelorWorld.Handoff.Gate`). In test it does nothing.
  """

  alias BezgelorDb.DisposableGuard

  @doc "Runs the check from the application config; raises when the server must not start."
  @spec enforce!() :: :ok
  def enforce!, do: DisposableGuard.enforce!()

  @doc false
  @spec facts() :: map()
  defdelegate facts, to: DisposableGuard

  @doc "Decides from the node's facts (`BezgelorDb.DisposableGuard.check/1`)."
  @spec check(map()) :: :ok | {:error, String.t()}
  defdelegate check(facts), to: DisposableGuard
end
