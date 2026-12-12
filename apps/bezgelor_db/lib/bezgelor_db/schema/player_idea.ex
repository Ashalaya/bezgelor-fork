defmodule BezgelorDb.Schema.PlayerIdea do
  @moduledoc """
  A suggestion a player sent with `/c idea` (`BezgelorDb.PlayerIdeas`,
  docs/design/player-commands.md). Not a bug report: it holds the player's words, who sent them,
  where (world and zone), the server instance (`realm_id`) and the server build, and nothing else.

  `status` is what staff decided: `new`, `considering`, `planned`, `done` or `declined`. Players
  are not shown it.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(new considering planned done declined)
  @max_text 500

  schema "player_ideas" do
    field :realm_id, :integer
    field :account_id, :integer
    field :character_id, :integer
    field :character_name, :string
    field :text, :string
    field :world_id, :integer
    field :zone_id, :integer
    field :server_build, :string
    field :status, :string, default: "new"

    timestamps(type: :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}

  @create ~w(realm_id account_id character_id character_name text world_id zone_id server_build inserted_at)a

  def statuses, do: @statuses
  def max_text, do: @max_text

  def changeset(idea, attrs) do
    idea
    |> cast(attrs, @create)
    |> put_realm()
    |> validate_required([:realm_id, :account_id, :text])
    |> validate_length(:text, max: @max_text, count: :codepoints)
  end

  def status_changeset(idea, status) do
    idea
    |> cast(%{status: status}, [:status])
    |> validate_required([:status])
    |> validate_inclusion(:status, @statuses)
  end

  defp put_realm(changeset) do
    if get_field(changeset, :realm_id),
      do: changeset,
      else: put_change(changeset, :realm_id, BezgelorCore.Realm.id())
  end
end
