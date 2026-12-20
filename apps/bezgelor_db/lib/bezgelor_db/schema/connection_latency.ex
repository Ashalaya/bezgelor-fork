defmodule BezgelorDb.Schema.ConnectionLatency do
  @moduledoc """
  One character session's connection round trips (#2498), written when the connection leaves
  the world (`BezgelorProtocol.Latency.Flush`). The numbers are the exact nearest-rank p50
  and p95 of the RTTs the client reported, the sample count and the maximum, and the
  address only as the network it came from (`ip_prefix`, a /24 for IPv4 and a /48 for IPv6),
  never whole. Measurement only: nothing in the game reads it.
  """

  use Ecto.Schema
  import Ecto.Changeset

  schema "connection_latency" do
    belongs_to(:account, BezgelorDb.Schema.Account)
    belongs_to(:character, BezgelorDb.Schema.Character)

    field(:started_at, :utc_datetime)
    field(:ended_at, :utc_datetime)
    field(:samples, :integer)
    field(:p50, :integer)
    field(:p95, :integer)
    field(:max, :integer)
    field(:ip_prefix, :string)

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @type t :: %__MODULE__{}

  @required ~w(account_id started_at ended_at samples p50 p95 max)a
  @optional ~w(character_id ip_prefix)a

  @doc "A row's changeset: the session's numbers, who played it and where it came from."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(row, attrs) do
    row
    |> cast(attrs, @required ++ @optional)
    |> validate_required(@required)
    |> validate_number(:samples, greater_than: 0)
    |> validate_number(:p50, greater_than_or_equal_to: 0)
    |> validate_number(:p95, greater_than_or_equal_to: 0)
    |> validate_number(:max, greater_than_or_equal_to: 0)
  end
end
