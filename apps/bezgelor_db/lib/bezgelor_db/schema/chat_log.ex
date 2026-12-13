defmodule BezgelorDb.Schema.ChatLog do
  @moduledoc """
  One logged chat line, for moderation (designed; NexusForever keeps none).
  Rows are deleted after `config :bezgelor_world, :chat_log_retention_days`
  (default 7). No foreign keys: a log outlives a deleted character until it
  expires. `recipient_*` is set for whispers.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  schema "chat_logs" do
    field :channel_type, :integer
    field :chat_id, :integer
    field :channel_name, :string
    field :sender_character_id, :integer
    field :sender_account_id, :integer
    field :sender_name, :string
    field :recipient_character_id, :integer
    field :recipient_name, :string
    field :text, :string
    field :gm, :boolean, default: false
    field :shadowed, :boolean, default: false

    field :inserted_at, :utc_datetime_usec
  end

  @fields ~w(channel_type chat_id channel_name sender_character_id sender_account_id sender_name
             recipient_character_id recipient_name text gm shadowed inserted_at)a

  @doc "The column names a row is built from."
  def fields, do: @fields
end
