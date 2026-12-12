defmodule BezgelorDb.DatabaseIdentity do
  @moduledoc """
  Which database this node is connected to, for the test world's guard rails
  (docs/design/test-world.md, "Guard rails"). A test world (Arboria) owns a disposable database
  that is wiped at will; it must never run against live's.

    * `marked_disposable?/0`: the database carries the disposable marker, a PostgreSQL comment on
      the database (`COMMENT ON DATABASE ... IS 'bezgelor:disposable'`), set once right after the
      test world's database is created (`mark_disposable/0`, `BezgelorDb.Release.mark_disposable/0`).
      Only a database with no tables yet is marked: a database in use (migrations or data, such
      as live's when an env file was copied from live) is refused, so marking can never reach it.
      No table or column: live's schema is untouched, and live's database never carries it, so
      a test world whose `DATABASE_URL` names live's database refuses to start
      (`BezgelorWorld.TestWorldGuard`).
    * `fingerprint/0`: a short hash of the database name, the server's port and the server's
      start time. Live sends its own in the handoff `hello`; a test world whose fingerprint is
      the same is connected to live's database and keeps its world port closed
      (`BezgelorWorld.Handoff.Gate`). The name itself is not sent.
  """

  alias BezgelorDb.Repo

  @marker "bezgelor:disposable"

  @doc "The marker comment a disposable database carries."
  @spec marker() :: String.t()
  def marker, do: @marker

  @doc "The name of the database this node is connected to."
  @spec name() :: String.t()
  def name do
    %{rows: [[name]]} = Repo.query!("SELECT current_database()")
    name
  end

  @doc """
  Whether this node's database carries the disposable marker. `query` runs one SQL statement
  (default: through `BezgelorDb.Repo`).
  """
  @spec marked_disposable?((String.t() -> map())) :: boolean()
  def marked_disposable?(query \\ &repo_query/1) do
    %{rows: [[comment]]} =
      query.(
        "SELECT shobj_description(d.oid, 'pg_database') FROM pg_database d " <>
          "WHERE d.datname = current_database()"
      )

    comment == @marker
  end

  @doc """
  Marks this node's database disposable (a comment on the database; its owner may set it), only
  when the database is new: no table in any schema but PostgreSQL's own (so no migrations and no
  data). Otherwise `{:error, :not_new}` and nothing changes: a test world's database is marked
  right after `createdb`, before its first migration; a wipe drops and creates it, then marks the
  new one. `query` runs one SQL statement (default: through `BezgelorDb.Repo`).
  """
  @spec mark_disposable((String.t() -> map())) :: :ok | {:error, :not_new}
  def mark_disposable(query \\ &repo_query/1) do
    if tables(query) == 0 do
      %{rows: [[name]]} = query.("SELECT current_database()")
      # COMMENT takes no parameters; the database name is quoted as an identifier.
      quoted = ~s(") <> String.replace(name, ~s("), ~s("")) <> ~s(")
      query.("COMMENT ON DATABASE #{quoted} IS '#{@marker}'")
      :ok
    else
      {:error, :not_new}
    end
  end

  # Tables outside PostgreSQL's own schemas (schema_migrations included).
  defp tables(query) do
    %{rows: [[n]]} =
      query.(
        "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace " <>
          "WHERE c.relkind IN ('r', 'p') AND n.nspname NOT IN ('pg_catalog', 'information_schema') " <>
          "AND n.nspname NOT LIKE 'pg_toast%' AND n.nspname NOT LIKE 'pg_temp%'"
      )

    n
  end

  defp repo_query(sql), do: Repo.query!(sql)

  @doc "A short hash identifying the database this node is connected to (see the moduledoc)."
  @spec fingerprint() :: String.t()
  def fingerprint do
    %{rows: [[name, port, started]]} =
      Repo.query!(
        "SELECT current_database(), coalesce(inet_server_port(), 0), " <>
          "pg_postmaster_start_time()::text"
      )

    :crypto.hash(:sha256, "#{name}|#{port}|#{started}")
    |> Base.encode16(case: :lower)
    |> binary_part(0, 32)
  end
end
