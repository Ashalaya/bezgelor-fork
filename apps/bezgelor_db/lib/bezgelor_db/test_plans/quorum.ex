defmodule BezgelorDb.TestPlans.Quorum do
  @moduledoc """
  When a test case is settled, from its results alone (docs/design/field-kit-testing.md). Pure
  functions: the results are maps with `account_id`, `verdict` (`"pass"`, `"fail"` or
  `"comment"`) and `owner` (the reporter holds `testing.decide`), in the order they were reported.

  The owner's decisions (2026-12-06):

    * P1, P2 and P3 need two agreeing verdicts from two different testers; P4 (text and other
      harmless changes) needs one.
    * Two testers who disagree escalate the case to the owner, also after it was settled.
    * The owner's own verdict counts alone, and settles an escalated case.
    * A case a tester reported is hidden from that tester's list; a settled case is hidden from
      every tester's list, an escalated one from every list but the owner's.

  A tester's later verdict replaces their earlier one, so one tester counts once. A comment is
  not a verdict: it neither counts nor hides the case.
  """

  @verdicts ~w(pass fail)

  @type result :: %{
          required(:account_id) => integer(),
          required(:verdict) => String.t(),
          optional(:owner) => boolean()
        }
  @type state ::
          :open
          | {:waiting, pos_integer(), pos_integer()}
          | {:done, String.t()}
          | :escalated
          | {:decided, String.t()}

  @doc "The verdicts a case of `priority` (1 to 4) needs from different testers."
  @spec needed(1..4) :: 1 | 2
  def needed(4), do: 1
  def needed(priority) when priority in 1..3, do: 2

  @doc """
  The state of a case of `priority` with `results`: `:open` (no verdict), `{:waiting, have,
  needed}`, `{:done, verdict}`, `:escalated` (testers disagree) or `{:decided, verdict}` (the
  owner's).
  """
  @spec state(1..4, [result()]) :: state()
  def state(priority, results) do
    {owner, testers} =
      results |> Enum.filter(&(&1.verdict in @verdicts)) |> Enum.split_with(&owner?/1)

    case List.last(owner) do
      %{verdict: verdict} -> {:decided, verdict}
      nil -> testers_state(priority, latest_per_account(testers))
    end
  end

  defp testers_state(_priority, []), do: :open

  defp testers_state(priority, latest) do
    case latest |> Enum.map(& &1.verdict) |> Enum.uniq() do
      [verdict] ->
        have = length(latest)
        need = needed(priority)
        if have >= need, do: {:done, verdict}, else: {:waiting, have, need}

      _disagree ->
        :escalated
    end
  end

  # Each account's latest verdict, in the order the accounts first reported.
  defp latest_per_account(results) do
    order = results |> Enum.map(& &1.account_id) |> Enum.uniq()
    last = Map.new(results, &{&1.account_id, &1})
    Enum.map(order, &Map.fetch!(last, &1))
  end

  @doc "Whether the case is settled (done or decided) and needs no one."
  @spec settled?(state()) :: boolean()
  def settled?({:done, _}), do: true
  def settled?({:decided, _}), do: true
  def settled?(_), do: false

  @doc """
  Whether the case shows on the list of `account_id`. `owner: true` for the owner, who also sees
  escalated cases.
  """
  @spec visible?(1..4, [result()], integer(), keyword()) :: boolean()
  def visible?(priority, results, account_id, opts \\ []) do
    owner = Keyword.get(opts, :owner, false)

    case state(priority, results) do
      :escalated ->
        owner

      state ->
        not settled?(state) and
          not Enum.any?(results, &(&1.account_id == account_id and &1.verdict in @verdicts))
    end
  end

  defp owner?(result), do: Map.get(result, :owner, false) == true
end
