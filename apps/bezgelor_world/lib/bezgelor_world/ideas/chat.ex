defmodule BezgelorWorld.Ideas.Chat do
  @moduledoc """
  The `/c idea` chat command, for everyone. One line, no follow-up questions:

      /c idea <words>   send a suggestion
      /c idea list      your latest ideas (no status is shown to players)
      /c idea           how it works (also /c idea help)

  Filing and the limits are `BezgelorWorld.Ideas`. `run/3` returns the lines to show as system
  chat.
  """

  alias BezgelorDb.PlayerIdeas
  alias BezgelorDb.Schema.PlayerIdea
  alias BezgelorWorld.Ideas

  @listed 5

  @help [
    "Have a suggestion for the game? Type /c idea and your idea on one line, up to #{PlayerIdea.max_text()} characters.",
    "/c idea list shows your latest ideas. The developers read them. For something broken, use /c bug."
  ]

  @doc "Run `/c idea <text>` for the player with connection `session`. `opts`: `:now` (tests)."
  @spec run(String.t(), map(), keyword()) :: [String.t()]
  def run(text, session, opts \\ []) do
    text = String.trim(text)

    case String.downcase(text) do
      word when word in ["", "help", "?"] -> @help
      "list" -> list(session)
      _ -> file(text, session, opts)
    end
  end

  defp file(text, session, opts) do
    case Ideas.file(session, text, opts) do
      {:ok, _} -> ["Thank you, your idea was saved. /c idea list shows your ideas."]
      {:error, reason} -> [refusal(reason)]
    end
  end

  defp refusal(:empty), do: hd(@help)

  defp refusal({:too_long, length}) do
    "That idea is #{length} characters long; the limit is #{PlayerIdea.max_text()}. " <>
      "Nothing was saved. Please shorten it and send it again."
  end

  defp refusal({:too_soon, wait}),
    do: "Please wait #{wait} #{plural(wait, "second")} before the next idea. Nothing was saved."

  defp refusal({:rate_limited, wait}) do
    %{max_per_hour: per_hour} = Ideas.limits()
    minutes = div(wait + 59, 60)

    "You can send #{per_hour} #{plural(per_hour, "idea")} an hour. Nothing was saved; " <>
      "please try again in about #{minutes} #{plural(minutes, "minute")}."
  end

  defp refusal(_), do: "Sorry, your idea could not be saved. Please try again in a moment."

  defp plural(1, word), do: word
  defp plural(_, word), do: word <> "s"

  defp list(session) do
    with id when is_integer(id) <- session[:account_id],
         [_ | _] = ideas <- PlayerIdeas.list_for_account(id, @listed) do
      ["Your latest ideas:"] ++
        Enum.map(ideas, &"#{Date.to_iso8601(DateTime.to_date(&1.inserted_at))}: #{&1.text}")
    else
      _ -> ["You have not sent any ideas yet. Type /c idea and your idea to send one."]
    end
  end
end
