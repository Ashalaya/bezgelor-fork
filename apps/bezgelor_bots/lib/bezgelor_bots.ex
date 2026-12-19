defmodule BezgelorBots do
  @moduledoc """
  Player bots, the server's half: what the rest of the server may ask of it (the admin page, chat commands). Each works,
  and says so, also on a server without bots.
  """

  alias BezgelorBots.{Body, Manager}

  @spec running?() :: boolean()
  def running?, do: Process.whereis(Manager) != nil

  @doc "The switch, the limits and the bots in the world; nil on a server without bots."
  @spec status() :: map() | nil
  def status, do: if(running?(), do: Manager.status())

  @doc "The connected programs: whose each is, what it calls itself, its token and since when."
  @spec programs() :: [
          %{owner: integer(), token: integer(), client: String.t() | nil, since: DateTime.t()}
        ]
  def programs do
    if running?(),
      do: Registry.select(BezgelorBots.Sessions, [{{{:token, :_}, :_, :"$1"}, [], [:"$1"]}]),
      else: []
  end

  @doc "How it has run (`BezgelorBots.Meter.read/0`); nil on a server without bots."
  @spec runtime() :: map() | nil
  def runtime, do: if(running?(), do: BezgelorBots.Meter.read())

  @doc "One bot in the world in detail, by character id."
  @spec bot(integer()) :: map() | nil
  def bot(character_id),
    do: if(pid = running?() && Body.whereis(character_id), do: Body.info(pid))

  @doc "Send every bot home, or let them in again."
  @spec switch(boolean()) :: :ok | {:error, :not_running}
  def switch(on?), do: if(running?(), do: Manager.switch(on?), else: {:error, :not_running})

  @doc "Log one bot out."
  @spec kick(integer()) :: :ok | {:error, :not_running}
  def kick(character_id),
    do: if(running?(), do: Manager.detach([character_id], :kicked), else: {:error, :not_running})
end
