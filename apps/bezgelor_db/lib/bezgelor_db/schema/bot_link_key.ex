defmodule BezgelorDb.Schema.BotLinkKey do
  @moduledoc """
  A key a bot program signs in to Bot Link with (`BezgelorDb.BotKeys`). The key itself is shown once and
  never stored: `key_hash` is its SHA-256.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  schema "bot_link_keys" do
    belongs_to(:account, BezgelorDb.Schema.Account)
    field(:realm_id, :integer)
    field(:name, :string)
    field(:key_hash, :binary, redact: true)
    field(:last_used_at, :utc_datetime)
    field(:expires_at, :utc_datetime)
    field(:revoked_at, :utc_datetime)

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
