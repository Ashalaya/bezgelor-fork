defmodule BezgelorBots.Test.LinkCase do
  @moduledoc "Bot Link on a free port, and people who may run bots."

  use ExUnit.CaseTemplate

  alias BezgelorBots.Test.Program
  alias BezgelorDb.{Accounts, Authorization, BotTokens, Characters}
  alias BezgelorWorld.Social.{Chat, Friends, Presence}
  alias BezgelorWorld.Zone.InstanceSupervisor

  using do
    quote do
      use BezgelorDb.DataCase
      import BezgelorBots.Test.LinkCase
      alias BezgelorBots.Test.Program
    end
  end

  # The other apps' tests run in the same VM, and some count the zones (BezgelorApi.HealthTest).
  setup_all do
    before = zones()
    on_exit(fn -> for {world, id} <- zones() -- before, do: InstanceSupervisor.stop_instance(world, id) end)
  end

  defp zones, do: for({world, id, _pid} <- InstanceSupervisor.list_instances(), do: {world, id})

  @doc "Setup callback: the server's half of bots, with `settings` from the test's tag `bots:`."
  def start_link_server(tags) do
    settings = Map.merge(%{limits: %{logins_per_s: 20}}, Map.new(tags[:bots] || []))
    for {key, value} <- settings, do: Application.put_env(:bezgelor_bots, key, value)
    for child <- BezgelorBots.Application.core(), do: ExUnit.Callbacks.start_supervised!(child)
    bandit = ExUnit.Callbacks.start_supervised!(BezgelorBots.Application.listener(0))
    {:ok, {_ip, port}} = ThousandIsland.listener_info(bandit)
    Authorization.Sync.run()

    ExUnit.Callbacks.on_exit(fn ->
      # The bots have logged out by now; the social services still write it down, and need the test's database.
      for service <- [Presence, Friends, Chat, Presence], do: service.sync()
      for {key, _} <- settings, do: Application.delete_env(:bezgelor_bots, key)
    end)

    {:ok, port: port}
  end

  @doc "An account with a role that may run bots and a token: `%{account, token, token_row}`."
  def person(role \\ "Bot User") do
    {:ok, account} =
      Accounts.create_account("bots#{System.unique_integer([:positive])}@test.com", "password123")

    if role,
      do: {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name(role))

    {:ok, row, token} = BotTokens.issue(account.id, BezgelorCore.Realm.id(), "test")
    %{account: account, token: token, token_row: row}
  end

  def character!(account, level) do
    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: BezgelorCore.Realm.id(),
        name: "Owner#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: level,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647
      })

    character
  end

  @doc "A signed-in program of this person, and its welcome."
  def sign_in(port, token, more \\ %{}) do
    {:ok, program} = Program.connect(port)

    Program.tell(
      program,
      Map.merge(%{op: "hello", protocol: "botlink.v1", token: token, client: "test/1"}, more)
    )

    Program.hear(program, "welcome")
  end

  @doc "Make bots: the names of those made."
  def create(program, specs, ref \\ 1) do
    Program.tell(program, %{op: "create", ref: ref, bots: specs})

    {program, %{"results" => results}} =
      Program.hear(program, "created", &(&1["ref"] == ref), 30_000)

    {program, results}
  end

  @doc "Bring bots in by name: their ids."
  def attach(program, names, ref \\ 2) do
    Program.tell(program, %{op: "attach", ref: ref, bots: Enum.map(names, &%{character: &1})})
    {program, queued} = Program.hear(program, "queued", &(&1["ref"] == ref))

    Enum.reduce(1..queued["count"]//1, {program, []}, fn _, {program, ids} ->
      {program, m} = Program.hear(program, "attached", &(&1["ref"] == ref), 60_000)
      {program, ids ++ [m["bot"]]}
    end)
  end

  @doc "Ask a bot for something and give the result."
  def ask(program, bot, intent, ms \\ 10_000) do
    id = System.unique_integer([:positive])
    Program.tell(program, Map.merge(intent, %{op: "do", bot: bot, id: id}))
    Program.hear(program, "result", &(&1["id"] == id), ms)
  end
end
