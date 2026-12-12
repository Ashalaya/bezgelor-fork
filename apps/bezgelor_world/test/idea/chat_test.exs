defmodule BezgelorWorld.Ideas.ChatTest do
  @moduledoc """
  `/c idea`: a player's suggestion filed in one line, the player's own list, the limits, and what
  is stored (docs/design/player-commands.md).
  """
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.BugReportFixtures, only: [session: 2, session: 3]

  alias BezgelorDb.{BugReports, PlayerIdeas}
  alias BezgelorWorld.{CommandPermissions, PlayerCommands}
  alias BezgelorWorld.Handler.ClientChatHandler
  alias BezgelorWorld.Ideas
  alias BezgelorWorld.Ideas.Chat

  @t0 ~U[2026-12-08 12:00:00.000000Z]

  setup do
    {account, character} = account_with_character()
    {:ok, account: account, character: character, session: session(account, character)}
  end

  defp at(seconds), do: DateTime.add(@t0, seconds, :second)

  defp say(session, text, seconds \\ 0), do: Chat.run(text, session, now: at(seconds))

  test "it is a command for everyone" do
    assert "idea" in PlayerCommands.verbs()

    for words <- [["idea"], ["idea", "list"], ["idea", "more", "hoverboards"]] do
      assert CommandPermissions.required(words) == :public
    end
  end

  test "one line files an idea and answers with a thank-you, with no question", ctx do
    lines = say(ctx.session, "  More hoverboards, please  ")

    assert [thanks] = lines
    assert thanks =~ "Thank you"
    refute thanks =~ "?"

    [idea] = PlayerIdeas.list_for_account(ctx.account.id)
    assert idea.text == "More hoverboards, please"
    assert idea.account_id == ctx.account.id
    assert idea.character_id == ctx.character.id
    assert idea.character_name == ctx.character.name
    assert idea.world_id == 426
    assert idea.zone_id == 647
    assert idea.realm_id == BezgelorCore.Realm.id()
    assert is_binary(idea.server_build) and idea.server_build != ""
    assert idea.status == "new"
    assert %DateTime{} = idea.inserted_at
    # Separate from bug reports.
    assert BugReports.list_for_account(ctx.account.id) == []
  end

  test "an unknown zone is stored as not known", ctx do
    say(session(ctx.account, ctx.character, %{zone_id: 0}), "a bigger bag")
    [idea] = PlayerIdeas.list_for_account(ctx.account.id)
    assert idea.zone_id == nil
  end

  test "through the chat handler (/c idea and !idea)", ctx do
    state = %{session_data: ctx.session}

    {packets, _} = ClientChatHandler.run_command("idea ride the taxi twice", :slash, state)
    assert [{:server_chat, _}] = packets
    assert [%{text: "ride the taxi twice"}] = PlayerIdeas.list_for_account(ctx.account.id)
  end

  test "/c idea alone, or help, explains and files nothing", ctx do
    for text <- ["", "   ", "help", "?"] do
      lines = say(ctx.session, text)
      assert Enum.join(lines, " ") =~ "/c idea list"
    end

    assert PlayerIdeas.list_for_account(ctx.account.id) == []
  end

  test "500 characters are kept whole; 501 are refused with the count, nothing is cut", ctx do
    over = String.duplicate("x", 501)
    [refusal] = say(ctx.session, over)
    assert refusal =~ "501"
    assert refusal =~ "500"
    assert refusal =~ "Nothing was saved"
    assert PlayerIdeas.list_for_account(ctx.account.id) == []

    full = String.duplicate("é", 500)
    say(ctx.session, full)
    assert [%{text: ^full}] = PlayerIdeas.list_for_account(ctx.account.id)
  end

  test "control characters are not stored", ctx do
    say(ctx.session, "a\0b\u0007c")
    assert [%{text: "a b c"}] = PlayerIdeas.list_for_account(ctx.account.id)
  end

  test "at least 10 seconds between two ideas", ctx do
    say(ctx.session, "first", 0)
    [refusal] = say(ctx.session, "second", 4)
    assert refusal =~ "6 seconds"
    assert refusal =~ "Nothing was saved"
    assert PlayerIdeas.count_for_account(ctx.account.id) == 1

    say(ctx.session, "second", 10)
    assert PlayerIdeas.count_for_account(ctx.account.id) == 2
  end

  test "at most 5 an hour, per account whichever character", ctx do
    for i <- 0..4, do: say(ctx.session, "idea #{i}", i * 60)
    other = create_character!(ctx.account.id)

    [refusal] = say(session(ctx.account, other), "one more", 600)
    assert refusal =~ "5 ideas an hour"
    assert refusal =~ "50 minutes"
    assert PlayerIdeas.count_for_account(ctx.account.id) == 5

    say(session(ctx.account, other), "one more", 3601)
    assert PlayerIdeas.count_for_account(ctx.account.id) == 6
  end

  test "the limits are configurable", ctx do
    before = Application.get_env(:bezgelor_world, :ideas)
    Application.put_env(:bezgelor_world, :ideas, min_gap_s: 0, max_per_hour: 1)

    on_exit(fn ->
      if before,
        do: Application.put_env(:bezgelor_world, :ideas, before),
        else: Application.delete_env(:bezgelor_world, :ideas)
    end)

    assert Ideas.limits() == %{min_gap_s: 0, max_per_hour: 1}
    say(ctx.session, "first", 0)
    [refusal] = say(ctx.session, "second", 1)
    assert refusal =~ "1 idea an hour"
  end

  test "/c idea list shows the player's own five newest, newest first, with no status", ctx do
    for i <- 1..6, do: store(ctx.account.id, "mine #{i}")
    {someone, _} = account_with_character()
    store(someone.id, "not mine")

    [idea | _] = PlayerIdeas.list_for_account(ctx.account.id)
    {:ok, _} = PlayerIdeas.set_status(idea, "declined")

    lines = say(ctx.session, "list")
    text = Enum.join(lines, "\n")

    assert ["Your latest ideas:" | rows] = lines
    assert length(rows) == 5
    assert Enum.map(rows, &Regex.run(~r/mine \d/, &1)) == for(i <- 6..2//-1, do: ["mine #{i}"])
    refute text =~ "not mine"
    refute text =~ "declined"
    refute text =~ ~r/\bnew\b/
  end

  test "an empty list says how to send one", ctx do
    assert [line] = say(ctx.session, "list")
    assert line =~ "/c idea"
  end

  test "without an account nothing is saved" do
    assert [line] = say(%{}, "hello")
    assert line =~ "could not be saved"
  end

  defp store(account_id, text) do
    {:ok, idea} = PlayerIdeas.create(%{account_id: account_id, text: text})
    idea
  end
end
