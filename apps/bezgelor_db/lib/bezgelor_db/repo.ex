defmodule BezgelorDb.Repo do
  @moduledoc """
  Main database repository for Bezgelor.

  ## Overview

  This is the primary Ecto Repo for all database operations. It connects
  to PostgreSQL and handles:

  - Account data (users, permissions, roles)
  - Character data (characters, items, quests)
  - World data (guilds, chat channels)

  ## Configuration

  Configure in `config/config.exs`:

      config :bezgelor_db, BezgelorDb.Repo,
        database: "bezgelor_dev",
        username: "postgres",
        password: "postgres",
        hostname: "localhost",
        pool_size: 10
  """

  use Ecto.Repo,
    otp_app: :bezgelor_db,
    adapter: Ecto.Adapters.Postgres

  # Work to run once the calling process's outermost transaction has ended
  # (`after_transaction/1`), and how deep that process's transactions are.
  @depth :bezgelor_repo_transaction_depth
  @callbacks :bezgelor_repo_after_transaction

  @doc """
  Run `fun` once the calling process's outermost transaction has ended: at once
  when it is in none. A context function that writes inside a caller's
  transaction (a mail, a trade, a crafting commit) uses it for work that must
  see the committed rows, such as dropping the session cache of the characters it
  changed (`BezgelorDb.WriteBehind.invalidate/2`).

  `fun` runs after a rollback or a raise too: it is for work that is harmless
  when nothing was committed. It runs in the process that registered it.
  """
  @spec after_transaction((-> term())) :: :ok
  def after_transaction(fun) when is_function(fun, 0) do
    if Process.get(@depth, 0) > 0 do
      Process.put(@callbacks, [fun | Process.get(@callbacks, [])])
    else
      fun.()
    end

    :ok
  end

  @doc """
  Is the calling process inside a `transaction`/`transact` of this Repo? Counts
  the transactions this module opened, so it is also true inside a test's
  sandbox only once the code under test opens one (`in_transaction?/0` of Ecto
  answers for the connection).
  """
  @spec transacting?() :: boolean()
  def transacting?, do: Process.get(@depth, 0) > 0

  # `transaction/2` and `Repo.transaction(multi)` end up here: count the depth, and
  # when the outermost one has ended (committed, rolled back or raised) run what
  # `after_transaction/1` collected.
  defoverridable transact: 1, transact: 2

  def transact(fun_or_multi, opts \\ []) do
    depth = Process.get(@depth, 0)
    Process.put(@depth, depth + 1)

    try do
      super(fun_or_multi, opts)
    after
      if depth == 0, do: Process.delete(@depth), else: Process.put(@depth, depth)
      if depth == 0, do: run_after_transaction()
    end
  end

  defp run_after_transaction do
    case Process.delete(@callbacks) do
      nil -> :ok
      funs -> funs |> Enum.reverse() |> Enum.each(&run_one/1)
    end
  end

  # One failing callback must not hide the transaction's result or stop the others.
  defp run_one(fun) do
    fun.()
  rescue
    error ->
      require Logger
      Logger.error("[Repo] an after_transaction callback failed: #{Exception.message(error)}")
  end
end
