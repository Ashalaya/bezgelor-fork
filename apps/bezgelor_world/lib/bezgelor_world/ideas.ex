defmodule BezgelorWorld.Ideas do
  @moduledoc """
  Filing a suggestion (`/c idea`, docs/design/player-commands.md). It stores the player's words,
  account, character, world, zone, server instance and server build. It captures no logs or other
  context, files nothing in a tracker and sends no mail.

  ## Rate limit (designed values)

  Per account, counted from the stored ideas so it holds across restarts and characters:

  * at least `min_gap_s` seconds between two ideas (default 10);
  * at most `max_per_hour` ideas in any hour (default 5).

  Both are `config :bezgelor_world, :ideas, min_gap_s: .., max_per_hour: ..`.
  """

  alias BezgelorDb.PlayerIdeas
  alias BezgelorDb.Schema.PlayerIdea
  alias BezgelorWorld.BugReport.Context
  alias BezgelorWorld.ReleaseInfo

  require Logger

  @default_min_gap_s 10
  @default_max_per_hour 5

  @doc "The rate limit in force."
  @spec limits() :: %{min_gap_s: non_neg_integer(), max_per_hour: pos_integer()}
  def limits do
    config = Application.get_env(:bezgelor_world, :ideas, [])

    %{
      min_gap_s: Keyword.get(config, :min_gap_s, @default_min_gap_s),
      max_per_hour: Keyword.get(config, :max_per_hour, @default_max_per_hour)
    }
  end

  @doc """
  File `text` for the player whose connection session is `session`. `opts`: `:now` (tests).

  `{:error, :empty | :no_account | :failed}`, `{:error, {:too_long, length}}`, or
  `{:error, {:too_soon | :rate_limited, seconds to wait}}`. Nothing is ever cut short.
  """
  @spec file(map(), String.t(), keyword()) :: {:ok, PlayerIdea.t()} | {:error, term()}
  def file(session, text, opts \\ []) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
    account_id = session[:account_id]
    text = clean(text)

    with :ok <- check_account(account_id),
         :ok <- check_text(text),
         :ok <- check_rate(account_id, now) do
      store(session, text, now)
    end
  end

  # Control characters become spaces (PostgreSQL refuses a NUL).
  defp clean(text), do: text |> String.replace(~r/[\x00-\x1F\x7F]+/u, " ") |> String.trim()

  defp check_account(id) when is_integer(id), do: :ok
  defp check_account(_), do: {:error, :no_account}

  defp check_text(""), do: {:error, :empty}

  defp check_text(text) do
    length = text |> String.codepoints() |> length()

    if length > PlayerIdea.max_text(), do: {:error, {:too_long, length}}, else: :ok
  end

  defp check_rate(account_id, now) do
    %{min_gap_s: gap, max_per_hour: per_hour} = limits()
    hour_ago = DateTime.add(now, -3600, :second)

    cond do
      PlayerIdeas.count_since(account_id, hour_ago) >= per_hour ->
        first = PlayerIdeas.first_since(account_id, hour_ago) || now
        {:error, {:rate_limited, max(3600 - DateTime.diff(now, first, :second), 1)}}

      (wait = gap_left(PlayerIdeas.last_filed_at(account_id), now, gap)) > 0 ->
        {:error, {:too_soon, wait}}

      true ->
        :ok
    end
  end

  defp gap_left(nil, _now, _gap), do: 0
  defp gap_left(last, now, gap), do: max(gap - DateTime.diff(now, last, :second), 0)

  defp store(session, text, now) do
    attrs = %{
      account_id: session[:account_id],
      character_id: session[:character_id],
      character_name: session[:character_name],
      text: text,
      world_id: session[:world_id],
      zone_id: zone_id(session),
      server_build: server_build(),
      inserted_at: now
    }

    case PlayerIdeas.create(attrs) do
      {:ok, idea} ->
        Logger.info("[Ideas] idea #{idea.id} stored", character_id: session[:character_id])
        {:ok, idea}

      {:error, changeset} ->
        Logger.warning("[Ideas] not stored: #{inspect(changeset.errors)}")
        {:error, :failed}
    end
  end

  # 0 is "not known", never a zone.
  defp zone_id(session) do
    entity_zone =
      case session[:entity] do
        %{zone_id: id} -> id
        _ -> nil
      end

    Enum.find([session[:zone_id], entity_zone], &(is_integer(&1) and &1 > 0))
  end

  # The release's tag or version and the commit it runs, as far as each is known.
  defp server_build do
    release =
      case ReleaseInfo.get() do
        %{tag: tag, version: version} -> tag || version
        nil -> nil
      end

    version = release || to_string(Application.spec(:bezgelor_world, :vsn) || "unknown")

    case Context.server_commit() do
      nil -> version
      commit -> "#{version} (#{commit})"
    end
  end
end
