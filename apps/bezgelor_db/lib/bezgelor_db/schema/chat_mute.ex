defmodule BezgelorDb.Schema.ChatMute do
  @moduledoc """
  A chat mute an administrator put on a character (designed). Active while not
  lifted and not past `expires_at` (nil: until lifted). `account_wide` also
  silences the account's other characters.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  # "normal": lines are refused and the player is told. "shadow": lines look sent and reach nobody.
  @modes ~w(normal shadow)

  @doc "The modes a mute can have."
  def modes, do: @modes

  @doc "Is this a shadow mute?"
  def shadow?(%__MODULE__{mode: mode}), do: mode == "shadow"

  schema "chat_mutes" do
    belongs_to :character, BezgelorDb.Schema.Character
    field :account_id, :integer
    field :account_wide, :boolean, default: false
    field :reason, :string
    field :mode, :string, default: "normal"
    belongs_to :muted_by_account, BezgelorDb.Schema.Account
    field :expires_at, :utc_datetime
    field :lifted_at, :utc_datetime
    belongs_to :lifted_by_account, BezgelorDb.Schema.Account

    timestamps(type: :utc_datetime)
  end

  def changeset(mute, attrs) do
    mute
    |> cast(attrs, [
      :character_id,
      :account_id,
      :account_wide,
      :reason,
      :mode,
      :muted_by_account_id,
      :expires_at,
      :lifted_at,
      :lifted_by_account_id
    ])
    |> validate_required([:character_id])
    |> validate_length(:reason, max: 255)
    |> validate_inclusion(:mode, @modes)
  end

  @doc "Is the mute in force at `now`?"
  def active?(%__MODULE__{lifted_at: nil, expires_at: nil}, _now), do: true

  def active?(%__MODULE__{lifted_at: nil, expires_at: at}, now),
    do: DateTime.compare(at, now) == :gt

  def active?(%__MODULE__{}, _now), do: false
end
