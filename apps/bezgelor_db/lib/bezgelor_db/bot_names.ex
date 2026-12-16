defmodule BezgelorDb.BotNames do
  @moduledoc """
  The names bots have or had, and how they are shown (docs/plans/2026-12-14-player-bots-spec.md, sections
  7.4 and 10.3).

  A bot's character row holds the bare name, as a player's does. Wherever the server writes a character's name
  to a client it goes through `shown/1`, which adds ` [bot]` to a bot's; wherever a client names a character it
  goes through `bare/1`, so both forms find it. A name reserved here is never a person's: creating, renaming
  and restoring a person's character refuse it (`BezgelorDb.Characters`), also after the bot is deleted. That is
  why a name alone says whether it is a bot's.

  `shown/1` runs for every name in every packet, so the names are in an ETS table, filled when the server
  starts and at each reservation.
  """

  use GenServer

  import Ecto.Query

  alias BezgelorDb.Repo

  @table __MODULE__
  @suffix " [bot]"

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :set, :public, read_concurrency: true])
    load_or_retry()
    {:ok, nil}
  end

  @impl true
  def handle_info(:load, state) do
    load_or_retry()
    {:noreply, state}
  end

  def handle_info(_msg, state), do: {:noreply, state}

  # Read before the start goes on, so the labels are right from the first player; a failed read is tried again.
  defp load_or_retry do
    load()
  rescue
    _ -> Process.send_after(self(), :load, 5_000)
  end

  @doc "Read the reserved names again (a server started before its table existed)."
  @spec load() :: :ok
  def load do
    origins =
      Repo.all(
        from(n in "bot_names",
          left_join: p in "bot_profiles",
          on: p.character_id == n.character_id,
          select: {n.name, p.origin}
        )
      )

    :ets.insert(@table, Enum.map(origins, fn {name, origin} -> {name, label_of(origin)} end))
    :ok
  end

  @doc "The text added to a bot's name."
  @spec suffix() :: String.t()
  def suffix, do: @suffix

  @doc "The name as clients are shown it: a bot's with ` [bot]`, any other unchanged."
  @spec shown(String.t()) :: String.t()
  def shown(name) when is_binary(name), do: if(bot?(name), do: name <> @suffix, else: name)
  def shown(name), do: name

  @doc "The name without the ` [bot]` a client may send back."
  @spec bare(String.t()) :: String.t()
  def bare(name) when is_binary(name) do
    size = byte_size(name) - byte_size(@suffix)

    if size > 0 and String.downcase(binary_part(name, size, byte_size(@suffix))) == @suffix,
      do: binary_part(name, 0, size),
      else: name
  end

  @doc "Whether this is (or was) a bot's name."
  @spec bot?(String.t()) :: boolean()
  def bot?(name) when is_binary(name) do
    :ets.member(@table, String.downcase(name))
  rescue
    # No table: the application is not running (a unit test of a packet).
    ArgumentError -> false
  end

  @doc "The line under a bot's name on its nameplate: `Companion` or `Bot`; nil for a person."
  @spec label(String.t()) :: String.t() | nil
  def label(name) when is_binary(name) do
    case :ets.lookup(@table, String.downcase(name)) do
      [{_key, label}] -> label
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  defp label_of("companion"), do: "Companion"
  defp label_of(_origin), do: "Bot"

  @doc "Whether the name is reserved, asked of the database (creating a character, where it must be exact)."
  @spec reserved?(String.t()) :: boolean()
  def reserved?(name),
    do: Repo.exists?(from(n in "bot_names", where: n.name == ^String.downcase(name)))

  @doc "Reserve a name for a bot. `{:error, :name_taken}` when a character or another bot has it."
  @spec reserve(String.t(), integer() | nil) :: :ok | {:error, :name_taken}
  def reserve(name, race \\ nil) do
    key = String.downcase(name)

    if BezgelorDb.Characters.name_taken?(name) do
      {:error, :name_taken}
    else
      row = %{name: key, shown: name, race: race, reserved_at: DateTime.utc_now(:second)}

      case Repo.insert_all("bot_names", [row], on_conflict: :nothing) do
        {1, _} ->
          :ets.insert(@table, {key, label_of(nil)})
          :ok

        {0, _} ->
          {:error, :name_taken}
      end
    end
  end

  @doc "Note which character a reserved name went to, and where that bot comes from (`BotProfile.origin`)."
  @spec given(String.t(), integer(), String.t() | nil) :: :ok
  def given(name, character_id, origin \\ nil) do
    key = String.downcase(name)

    Repo.update_all(from(n in "bot_names", where: n.name == ^key),
      set: [character_id: character_id]
    )

    :ets.insert(@table, {key, label_of(origin)})
    :ok
  end

  @doc "Give back a name whose bot was never created."
  @spec release(String.t()) :: :ok
  def release(name) do
    key = String.downcase(name)

    {count, _} =
      Repo.delete_all(from(n in "bot_names", where: n.name == ^key and is_nil(n.character_id)))

    if count == 1, do: :ets.delete(@table, key)
    :ok
  end
end
