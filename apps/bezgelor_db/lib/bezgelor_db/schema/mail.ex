defmodule BezgelorDb.Schema.Mail do
  @moduledoc """
  A mail message (NexusForever `character_mail`).

  The recipient owns the row. Sender types (`SenderType`): 0 Player,
  1 Creature, 2 GM, 4 CommodityAuction, 5 ItemAuction, 6 AccountItem. `flags`
  (`MailFlag`): 0x02 read, 0x04 saved, 0x08 not returnable, 0x20 no expiry,
  0x40 gift. `delivery_time` is the DeliverySpeed (0 instant, 1 hour, 2 day).

  Beyond NexusForever: `sender_name` (system mail's display name, a snapshot
  for player mail), `deliver_at` (a timed delivery is invisible until then) and
  `expires_at` (nil: never; see `BezgelorWorld.Mail.Rules.expires_at/3`), and
  `held_mute_id` (set: sent by a shadow-muted character, held back from the recipient until an
  administrator releases or returns it).
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias BezgelorDb.Schema.{Character, MailAttachment}

  @type t :: %__MODULE__{}

  schema "character_mail" do
    belongs_to :recipient, Character

    field :sender_type, :integer, default: 0
    field :sender_id, :integer, default: 0
    field :sender_name, :string
    field :subject, :string, default: ""
    field :message, :string, default: ""
    field :text_entry_subject, :integer, default: 0
    field :text_entry_message, :integer, default: 0
    field :creature_id, :integer, default: 0
    field :currency_type, :integer, default: 1
    field :currency_amount, :integer, default: 0
    field :is_cash_on_delivery, :boolean, default: false
    field :has_paid_or_collected_currency, :boolean, default: false
    field :flags, :integer, default: 0
    field :delivery_time, :integer, default: 0
    field :create_time, :utc_datetime_usec
    field :deliver_at, :utc_datetime_usec
    field :expires_at, :utc_datetime_usec
    field :held_mute_id, :integer

    has_many :attachments, MailAttachment, foreign_key: :mail_id, preload_order: [asc: :index]
  end

  @fields [
    :recipient_id,
    :sender_type,
    :sender_id,
    :sender_name,
    :subject,
    :message,
    :text_entry_subject,
    :text_entry_message,
    :creature_id,
    :currency_type,
    :currency_amount,
    :is_cash_on_delivery,
    :has_paid_or_collected_currency,
    :flags,
    :delivery_time,
    :create_time,
    :deliver_at,
    :expires_at,
    :held_mute_id
  ]

  @doc false
  def changeset(mail, attrs) do
    mail
    |> cast(attrs, @fields)
    |> validate_required([:recipient_id, :create_time, :deliver_at])
    |> validate_number(:currency_amount, greater_than_or_equal_to: 0)
    |> foreign_key_constraint(:recipient_id)
  end
end
