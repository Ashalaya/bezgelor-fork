defmodule BezgelorWorld.Social.Moderation do
  @moduledoc """
  Chat moderation: administrator mutes, the chat log and GM whispers
  (designed; NexusForever has none of this). The portal's chat console
  (`BezgelorPortalWeb.Admin.ChatLive`) is the front end.

  ## Mutes

  A mute silences a character (optionally its whole account) for a time or
  until lifted. It is checked on the server for every line a player sends
  (`check/2`, an ETS read, expiry included): the line is refused with
  ServerChatResult `GMMuted` (the client prints its own message) and a
  System-channel line says until when and why. Commands (`!...`) are not chat.
  Mutes survive restarts (database) and expire on their own; a sweep every
  30 s tells online players their silence ended.

  ## Shadow mutes

  A mute has a mode, `normal` or `shadow` (designed). A shadow mute is for an
  account that is abusing chat and should not learn that it was caught: the
  player is never told (not when it is set, lifted or ends), `check/2` returns
  `{:shadow, mute}` and the callers pretend the action worked while delivering
  it to nobody:

    * chat lines and whispers are accepted as usual, are not relayed, and are
      written to the chat log with `shadowed: true` (`shadow_line/4`,
      `shadow_log/1`); no throttle message is sent, the throttle only limits
      how much of the line stream is logged
    * mail is paid for and stored but held (`character_mail.held_mute_id`), for an
      administrator to release or return (`BezgelorWorld.Mail.Admin`)
    * group invites and join requests, trade requests, and friend, ignore and
      account friend requests are dropped (`shadowed?/2`)

  ## Chat log and privacy

  Lines are logged to `chat_logs` for the channel types in
  `config :bezgelor_world, :chat_log_channels` and deleted after
  `:chat_log_retention_days` (default 7; 0 stops logging and keeps nothing).
  Writes are batched (every second) off the chat path. Whispers are private
  messages: read access to the log in the portal is the `chat.moderate`
  permission and every search is audited. See `docs/research/2026-10-11-social.md`.

  ## GM whispers

  `gm_whisper/4` sends a whisper that the client shows as coming from a GM
  (the GM bit of ServerChat) under the name `"GM <label>"`. Players can't
  reply to it (there is no such character); it is logged like any whisper.
  """

  use GenServer

  alias BezgelorDb.ChatModeration
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.Chat.ServerPackets, as: P
  alias BezgelorWorld.Social
  alias BezgelorWorld.Social.{Config, Presence, RateLimit, Tables}

  require Logger

  @flush_ms 1_000
  @sweep_ms 30_000
  @prune_ms 3_600_000
  @gm_muted 21

  ## Mutes (ETS reads)

  @doc """
  Is the character muted? `:ok` or `{:muted, %{until: DateTime | nil, reason: String | nil}}`.
  """
  @spec check(non_neg_integer(), non_neg_integer() | nil) :: :ok | {:muted, map()} | {:shadow, map()}
  def check(character_id, account_id \\ nil) do
    now = DateTime.utc_now()

    [{:character, character_id}, {:account, account_id}]
    |> Enum.find_value(:ok, fn
      {_, nil} ->
        nil

      key ->
        case lookup(key) do
          %{until: nil} = mute -> {kind(mute), mute}
          %{until: until} = mute -> if DateTime.compare(until, now) == :gt, do: {kind(mute), mute}
          nil -> nil
        end
    end)
  end

  defp kind(%{mode: "shadow"}), do: :shadow
  defp kind(_), do: :muted

  @doc """
  The shadow mute in force on a character (or its account), `%{id, until, reason, mode}`, or nil.
  The account is looked up (Presence, then the database) when `account_id` is not given.
  """
  @spec shadow_mute(non_neg_integer(), non_neg_integer() | nil) :: map() | nil
  def shadow_mute(character_id, account_id \\ nil) do
    case check(character_id, account_id) do
      {:shadow, mute} ->
        mute

      :ok when account_id == nil ->
        case account_of(character_id) do
          nil -> nil
          account -> with {:shadow, mute} <- check(character_id, account), do: mute, else: (_ -> nil)
        end

      _ ->
        nil
    end
  end

  @doc "Is the character under a shadow mute? Its requests then go nowhere, silently."
  @spec shadowed?(non_neg_integer(), non_neg_integer() | nil) :: boolean()
  def shadowed?(character_id, account_id \\ nil), do: shadow_mute(character_id, account_id) != nil

  defp account_of(character_id) do
    case Presence.get(character_id) do
      %{account_id: id} when is_integer(id) ->
        id

      _ ->
        case BezgelorDb.Friendships.character(character_id) do
          %{account_id: id} -> id
          _ -> nil
        end
    end
  end

  @doc """
  A shadow-muted player's chat line: nobody gets it, the caller answers as for a delivered line.
  Written to the chat log as shadowed. A flood is not logged in full (the chat throttle applies,
  silently), so a muted spammer cannot fill the log.
  """
  @spec shadow_line(map(), non_neg_integer(), non_neg_integer(), String.t()) :: :ok
  def shadow_line(sender, channel_type, chat_id, text) do
    shadow_log(%{channel_type: channel_type, chat_id: chat_id, sender: sender, text: text})
  end

  @doc "Log a line a shadow mute swallowed (`log/1`'s map), subject to the silent throttle."
  @spec shadow_log(map()) :: :ok
  def shadow_log(%{sender: %{character_id: cid}} = line) do
    if RateLimit.allow?({:shadow_log, cid}, Config.get(:chat_throttle)),
      do: log(Map.put(line, :shadowed, true)),
      else: :ok
  end

  defp lookup(key) do
    case :ets.lookup(Tables.table(:mutes), key) do
      [{_, mute}] -> mute
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc """
  A player's chat line was refused because of a mute: the client's own
  GMMuted result for the line, and (at most every 30 s) a System line with
  the time and reason. Returns the packets for the player.
  """
  @spec refusal(non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer(), map()) :: [struct()]
  def refusal(character_id, channel_type, chat_id, chat_message_id, mute) do
    result = %P.Result{
      channel_id: channel_type,
      chat_id: chat_id,
      result: @gm_muted,
      chat_message_id: chat_message_id
    }

    if RateLimit.allow?({:mute_notice, character_id}, {1, 30}),
      do: [result, ServerChat.system(describe(mute))],
      else: [result]
  end

  @doc "The System line telling a player about its mute."
  @spec describe(map()) :: String.t()
  def describe(%{until: until, reason: reason}) do
    until_text =
      case until do
        nil -> "until an administrator lifts it"
        %DateTime{} -> "until " <> Calendar.strftime(until, "%Y-%m-%d %H:%M UTC")
      end

    "You have been silenced #{until_text}." <> if(reason in [nil, ""], do: "", else: " Reason: #{reason}")
  end

  ## Mutes (writes, from the portal)

  @doc """
  Mute a character. Attributes: `:character_id` (required), `:account_id`
  (needed for `:account_wide`), `:minutes` (none: until lifted), `:reason`,
  `:account_wide`, `:muted_by_account_id`. The player is told at once when
  online. Returns `{:ok, mute}` or `{:error, changeset}`.
  """
  @spec mute(map()) :: {:ok, struct()} | {:error, term()}
  def mute(attrs), do: GenServer.call(__MODULE__, {:mute, attrs})

  @doc "Lift a mute now."
  @spec lift(non_neg_integer(), non_neg_integer() | nil) :: {:ok, struct()} | {:error, term()}
  def lift(mute_id, admin_account_id), do: GenServer.call(__MODULE__, {:lift, mute_id, admin_account_id})

  ## Chat log

  @doc """
  Log a chat line: `%{channel_type, chat_id, channel_name, sender (a Presence
  record or `%{name:, character_id:, account_id:}`), recipient (record or nil),
  text, gm}`. Only the configured channel types are kept.
  """
  @spec log(map()) :: :ok
  def log(%{channel_type: type} = line) do
    if Config.chat_log_retention_days() > 0 and type in Config.chat_log_channels() do
      GenServer.cast(__MODULE__, {:log, row(line)})
    end

    :ok
  end

  defp row(line) do
    sender = line[:sender] || %{}
    recipient = line[:recipient] || %{}

    %{
      channel_type: line.channel_type,
      chat_id: line[:chat_id],
      channel_name: line[:channel_name],
      sender_character_id: sender[:character_id],
      sender_account_id: sender[:account_id],
      sender_name: sender[:name],
      recipient_character_id: recipient[:character_id],
      recipient_name: recipient[:name],
      text: line.text,
      gm: line[:gm] || false,
      shadowed: line[:shadowed] || false
    }
  end

  ## GM whisper

  @doc """
  Whisper `text` to an online character as a GM. `label` is what follows
  "GM " in the name the player sees. Returns `:ok`, or `{:error, :not_online}`.
  """
  @spec gm_whisper(String.t(), non_neg_integer(), String.t(), non_neg_integer() | nil) ::
          :ok | {:error, :not_online}
  def gm_whisper(label, character_id, text, admin_account_id \\ nil) do
    case Presence.get(character_id) do
      nil ->
        {:error, :not_online}

      recipient ->
        from = "GM " <> String.trim(label)

        Social.send_to(character_id, %ServerChat{
          channel_type: Social.channel_type(:whisper),
          gm: true,
          from_name: from,
          text: text
        })

        log(%{
          channel_type: Social.channel_type(:whisper),
          sender: %{name: from, account_id: admin_account_id},
          recipient: recipient,
          text: text,
          gm: true
        })

        Logger.info("[Moderation] #{from} whispered #{recipient.name}")
        Social.telemetry(:gm_whisper, %{count: 1}, %{character_id: character_id})
        :ok
    end
  end

  ## Process

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Wait until every earlier cast has been handled and the log is written (tests)."
  def flush, do: GenServer.call(__MODULE__, :flush)

  @impl true
  def init(_opts) do
    Logger.metadata(service: :moderation)
    load_mutes()
    Process.send_after(self(), :flush, @flush_ms)
    Process.send_after(self(), :sweep, @sweep_ms)
    Process.send_after(self(), :prune, 10_000)
    {:ok, %{buffer: []}}
  rescue
    error ->
      Logger.warning("[Moderation] Could not load mutes: #{Exception.message(error)}")
      {:ok, %{buffer: []}}
  catch
    :exit, reason ->
      Logger.warning("[Moderation] Could not load mutes: exit #{inspect(reason)}")
      {:ok, %{buffer: []}}
  end

  @impl true
  def handle_call({:mute, attrs}, _from, state) do
    case ChatModeration.mute(attrs) do
      {:ok, mute} ->
        put_mute(mute)
        unless shadow?(mute), do: notify(mute, describe(view(mute)))

        Logger.info(
          "[Moderation] Muted character #{mute.character_id} until #{inspect(mute.expires_at)}: #{mute.reason}"
        )

        Bezgelor.Events.emit(:social_mute, %{
          character_id: mute.character_id,
          account_id: Map.get(mute, :account_id),
          by_account_id: Map.get(mute, :muted_by_account_id),
          expires_at: mute.expires_at,
          mode: mute.mode
        })
        {:reply, {:ok, mute}, state}

      error ->
        {:reply, error, state}
    end
  end

  def handle_call({:lift, id, admin}, _from, state) do
    case ChatModeration.lift(id, admin) do
      {:ok, mute} ->
        delete_mute(mute)
        unless shadow?(mute), do: notify(mute, "You are no longer silenced.")
        Logger.info("[Moderation] Lifted mute #{id} on character #{mute.character_id}")
        Bezgelor.Events.emit(:social_unmute, %{character_id: mute.character_id, account_id: Map.get(mute, :account_id)})
        {:reply, {:ok, mute}, state}

      error ->
        {:reply, error, state}
    end
  end

  def handle_call(:flush, _from, state), do: {:reply, :ok, write(state)}

  @impl true
  def handle_cast({:log, row}, state) do
    state = %{state | buffer: [row | state.buffer]}
    {:noreply, if(length(state.buffer) >= 200, do: write(state), else: state)}
  end

  @impl true
  def handle_info(:flush, state) do
    Process.send_after(self(), :flush, @flush_ms)
    {:noreply, write(state)}
  end

  def handle_info(:sweep, state) do
    Process.send_after(self(), :sweep, @sweep_ms)
    sweep_mutes()
    RateLimit.sweep()
    {:noreply, state}
  end

  def handle_info(:prune, state) do
    Process.send_after(self(), :prune, @prune_ms)

    try do
      case ChatModeration.prune_logs(Config.chat_log_retention_days()) do
        0 -> :ok
        n -> Logger.info("[Moderation] Pruned #{n} chat log rows older than #{Config.chat_log_retention_days()} days")
      end
    rescue
      error -> Logger.warning("[Moderation] Pruning the chat log failed: #{Exception.message(error)}")
    catch
      :exit, reason -> Logger.warning("[Moderation] Pruning the chat log failed: exit #{inspect(reason)}")
    end

    {:noreply, state}
  end

  def handle_info(_msg, state), do: {:noreply, state}

  defp write(%{buffer: []} = state), do: state

  defp write(%{buffer: buffer} = state) do
    ChatModeration.insert_logs(Enum.reverse(buffer))
    %{state | buffer: []}
  rescue
    error ->
      Logger.warning("[Moderation] Writing #{length(buffer)} chat log rows failed: #{Exception.message(error)}")
      # Keep a bounded backlog rather than lose everything or grow forever.
      %{state | buffer: Enum.take(buffer, 1000)}
  catch
    :exit, reason ->
      Logger.warning("[Moderation] Writing chat log rows failed: exit #{inspect(reason)}")
      %{state | buffer: Enum.take(buffer, 1000)}
  end

  ## Mute table

  defp load_mutes do
    for mute <- ChatModeration.active_mutes(), do: put_mute(mute)
  end

  defp put_mute(mute) do
    view = view(mute)
    :ets.insert(Tables.table(:mutes), {{:character, mute.character_id}, view})

    if mute.account_wide and mute.account_id,
      do: :ets.insert(Tables.table(:mutes), {{:account, mute.account_id}, view})
  end

  defp delete_mute(mute) do
    :ets.delete(Tables.table(:mutes), {:character, mute.character_id})
    if mute.account_id, do: :ets.delete(Tables.table(:mutes), {:account, mute.account_id})
  end

  defp view(mute), do: %{id: mute.id, until: mute.expires_at, reason: mute.reason, mode: mute.mode}

  defp shadow?(mute), do: mute.mode == "shadow"

  # Expired mutes leave the table; their players are told.
  defp sweep_mutes do
    now = DateTime.utc_now()

    for {key, %{until: until} = mute} <- :ets.tab2list(Tables.table(:mutes)),
        until != nil,
        DateTime.compare(until, now) != :gt do
      :ets.delete(Tables.table(:mutes), key)

      # A shadow mute ends as quietly as it began.
      if kind(mute) != :shadow, do: tell_silence_ended(key)
    end

    :ok
  end

  defp tell_silence_ended({:character, cid}), do: Social.system_message(cid, "Your silence has ended.")

  defp tell_silence_ended({:account, aid}),
    do: for(p <- Presence.by_account(aid), do: Social.system_message(p.character_id, "Your silence has ended."))

  defp notify(mute, text) do
    targets =
      if mute.account_wide and mute.account_id,
        do: Presence.by_account(mute.account_id),
        else: List.wrap(Presence.get(mute.character_id))

    for p <- targets, do: Social.system_message(p.character_id, text)
  end
end
