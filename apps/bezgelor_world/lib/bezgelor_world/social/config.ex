defmodule BezgelorWorld.Social.Config do
  @moduledoc """
  The tunables of the social systems, read from
  `config :bezgelor_world, :social, [...]` (keys below) with these defaults.
  The limits and the invite lifetime are NexusForever's
  (`FriendshipServer.example.json`, `CharacterServer.example.json`); the rest
  is designed and listed in `docs/design/designed-values.md`.

  | Key | Default | Meaning |
  |---|---|---|
  | `:max_friends`, `:max_rivals`, `:max_ignored` | 100 | list sizes (NexusForever) |
  | `:max_account_friends` | 100 | NexusForever |
  | `:max_friend_requests`, `:max_account_friend_requests` | 10 | invites a player can have waiting (NexusForever) |
  | `:invite_lifetime_minutes`, `:account_invite_lifetime_minutes` | 10080 (7 days) | NexusForever |
  | `:who_max_results` | 50 | NexusForever |
  | `:who_permit_limit`, `:who_window_seconds` | 10 per 60 s | NexusForever |
  | `:max_custom_channels` | 20 | per player (NexusForever hard-codes 20) |
  | `:max_text_length` | 500 | longest chat line (designed) |
  | `:whisper_throttle` | `{10, 5}` | at most 10 whispers per 5 seconds per player (designed) |
  | `:chat_throttle` | `{15, 5}` | at most 15 channel lines per 5 seconds per player (designed) |
  | `:max_note_length` | 255 | friend and invite notes (the database column) |
  """

  @defaults [
    max_friends: 100,
    max_rivals: 100,
    max_ignored: 100,
    max_account_friends: 100,
    max_friend_requests: 10,
    max_account_friend_requests: 10,
    invite_lifetime_minutes: 10_080,
    account_invite_lifetime_minutes: 10_080,
    who_max_results: 50,
    who_permit_limit: 10,
    who_window_seconds: 60,
    max_custom_channels: 20,
    max_text_length: 500,
    whisper_throttle: {10, 5},
    chat_throttle: {15, 5},
    max_note_length: 255
  ]

  @doc "A setting."
  @spec get(atom()) :: term()
  def get(key) do
    :bezgelor_world
    |> Application.get_env(:social, [])
    |> Keyword.get_lazy(key, fn -> Keyword.fetch!(@defaults, key) end)
  end

  @doc "How many days chat log rows are kept (`config :bezgelor_world, :chat_log_retention_days`, default 7)."
  @spec chat_log_retention_days() :: non_neg_integer()
  def chat_log_retention_days, do: Application.get_env(:bezgelor_world, :chat_log_retention_days, 7)

  @doc """
  The chat channel types whose lines are logged
  (`config :bezgelor_world, :chat_log_channels`; default: everything players
  write to each other: say, yell, whisper, party, zone, trade, custom, nexus,
  account whisper).
  """
  @spec chat_log_channels() :: [non_neg_integer()]
  def chat_log_channels,
    do: Application.get_env(:bezgelor_world, :chat_log_channels, [4, 5, 6, 7, 9, 11, 18, 33, 34])
end
