defmodule BezgelorApi.HandoffDatabaseIdentityTest do
  @moduledoc """
  The database guard rails of the handoff (docs/design/test-world.md, "Guard rails"): the
  disposable marker a test world's database carries, live's database fingerprint in `hello`, and
  the test world's refusal to open its port when the fingerprints match (live's database).
  """
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  alias BezgelorDb.DatabaseIdentity

  # Review 2, R1: marking must never reach a database in use (an env copied from live would
  # otherwise mark live's and every guard would pass). Only a database with no tables is marked.
  test "the disposable marker: a database with tables (migrations or data) is never marked" do
    refute DatabaseIdentity.marked_disposable?()
    assert {:error, :not_new} = DatabaseIdentity.mark_disposable()
    refute DatabaseIdentity.marked_disposable?()
  end

  test "the disposable marker: a database just created is marked" do
    repo = Application.get_env(:bezgelor_db, BezgelorDb.Repo)
    name = "bezgelor_mark_check_#{System.unique_integer([:positive])}"
    conn_opts = Keyword.take(repo, [:hostname, :port, :username, :password])
    {:ok, admin} = Postgrex.start_link(Keyword.put(conn_opts, :database, "postgres"))
    Postgrex.query!(admin, ~s(CREATE DATABASE "#{name}"), [])

    try do
      {:ok, fresh} = Postgrex.start_link(Keyword.put(conn_opts, :database, name))
      query = fn sql -> Postgrex.query!(fresh, sql, []) end
      refute DatabaseIdentity.marked_disposable?(query)
      assert :ok = DatabaseIdentity.mark_disposable(query)
      assert DatabaseIdentity.marked_disposable?(query)

      # Once it has tables, marking again is refused (a wipe makes a new database instead).
      Postgrex.query!(fresh, "CREATE TABLE schema_migrations (version bigint)", [])
      assert {:error, :not_new} = DatabaseIdentity.mark_disposable(query)
      GenServer.stop(fresh)
    after
      Postgrex.query!(admin, ~s(DROP DATABASE IF EXISTS "#{name}" WITH \(FORCE\)), [])
    end
  end

  test "the fingerprint is stable, short and does not carry the database name" do
    fp = DatabaseIdentity.fingerprint()
    assert fp == DatabaseIdentity.fingerprint()
    assert fp =~ ~r/\A[0-9a-f]{32}\z/
    refute fp =~ DatabaseIdentity.name()
  end

  test "live's hello carries its database fingerprint (an additive v1 field)" do
    assert {200, %{database: fp, versions: [1], realm: _}} = BezgelorApi.Handoff.hello(%{}, 2)
    assert fp == DatabaseIdentity.fingerprint()
  end

  test "a test world on live's database: the gate refuses; another database or none (an older live) passes" do
    gate = BezgelorWorld.Handoff.Gate
    assert gate.same_database?(DatabaseIdentity.fingerprint())
    refute gate.same_database?(String.duplicate("0", 32))
    refute gate.same_database?(nil)
  end
end
