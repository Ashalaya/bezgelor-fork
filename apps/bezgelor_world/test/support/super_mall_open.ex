defmodule BezgelorWorld.SuperMallOpen do
  @moduledoc """
  Opens the SuperMall (live event `supermall`, off in 1.2.7) for a test file: a GM override on for the
  file's tests, given back to the schedule when each test exits. The mall's own tests call this in
  their setup, so the mall is open only where a test says so.
  """

  alias BezgelorWorld.LiveEvents

  @doc "Force `supermall` on now, and back to the schedule when the test exits."
  @spec open() :: :ok
  def open do
    :ok = LiveEvents.override("supermall", :on)
    ExUnit.Callbacks.on_exit(fn -> LiveEvents.override("supermall", :auto) end)
    :ok
  end
end
