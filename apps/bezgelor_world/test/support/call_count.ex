defmodule BezgelorWorld.Test.CallCount do
  @moduledoc """
  How often a function (private ones too) is called while `fun` runs, over every process: for tests that
  hold a hot path to the work it needs. Such a test must be `async: false`.
  """

  @spec calls(mfa(), (-> result)) :: {result, non_neg_integer()} when result: var
  def calls({module, _name, _arity} = mfa, fun) do
    Code.ensure_loaded!(module)
    1 = :erlang.trace_pattern(mfa, true, [:local, :call_count])

    try do
      result = fun.()
      {:call_count, count} = :erlang.trace_info(mfa, :call_count)
      {result, count}
    after
      :erlang.trace_pattern(mfa, false, [:local, :call_count])
    end
  end
end
