defmodule BezgelorWorld.AdminActions do
  @moduledoc """
  The few game-master actions the admin API offers (`BezgelorApi.Admin.Router`, used by the
  Discord status bot's owner-only commands). Each one is a thin call to what the admin portal
  already does, plus one audit entry under the account the caller acts for:

    * `to_safety/3`: move a character to safety: its bind point, else its faction's capital
      terminal, else its faction's starting place (`BezgelorWorld.Housing.Exit.fallback/1`, the
      housing exit's rule). An online character is moved at once as the portal's Teleport
      button does (`BezgelorWorld.Portal.teleport_character/2`); an offline one has its saved
      place changed and appears there at the next login (`BezgelorDb.Characters.admin_teleport/2`).
    * `give_item/5`: system mail from the Game Master with an item, as the portal's system mail
      (`BezgelorWorld.Mail.Admin.send_system/3`), for an item a player lost.
    * `removed_mail/2` and `restore_mail/4`: the mails of a character that expired or an admin
      deleted while they still held items or credits, and sending one's contents again
      (`BezgelorWorld.Mail.Admin.restore/2`). A mail restored once is refused the second time
      unless `again` is set.

  Characters are named as players see them (case-insensitive, deleted characters excluded).
  The answers carry the character's name for the caller; the log lines carry ids only.
  """

  import Ecto.Query

  alias BezgelorData.Names
  alias BezgelorDb.{Authorization, Characters, Repo}
  alias BezgelorDb.Schema.{AdminAuditLog, MailLog}
  alias BezgelorWorld.Housing.Exit
  alias BezgelorWorld.Mail.Admin, as: MailAdmin
  alias BezgelorWorld.Portal

  require Logger

  @removed_events ["expired_deleted", "admin_deleted"]
  @max_count 1_000
  @max_reason 300
  @max_listed 10

  @type actor :: %{required(:id) => integer()}

  # -- to safety ---------------------------------------------------------------------------------

  @doc """
  Move the character named `name` to safety (see the module doc). `reason` goes in the audit
  entry. `{:ok, %{character, character_id, online, via, world_id, position}}`, `via` being
  `:bind_point`, `:capital` or `:start`; or `{:error, reason}`: `:no_such_character`, or an
  online character the game could not move (`:dead`, `:pending`, `:on_taxi`, `:not_in_world`,
  `:timeout`, ...; nothing moved except perhaps after `:timeout`).
  """
  @spec to_safety(String.t(), String.t(), actor()) :: {:ok, map()} | {:error, term()}
  def to_safety(name, reason, actor) do
    with {:ok, character} <- character(name) do
      destination = Exit.fallback(character)
      {x, y, z} = destination.position
      via = via(character, destination)
      target = %{world_id: destination.world_id, location_x: x, location_y: y, location_z: z}

      result =
        case Portal.teleport_character(character.id, target) do
          {:ok, _location} ->
            {:ok, true}

          {:error, :offline} ->
            attrs = Map.put(target, :world_zone_id, Map.get(destination, :zone_id) || 0)

            case Characters.admin_teleport(character, attrs) do
              {:ok, _} -> {:ok, false}
              {:error, _} -> {:error, :save_failed}
            end

          {:error, _} = error ->
            error
        end

      with {:ok, online} <- result do
        audit(actor, "character.teleport", character.id, %{
          via: "admin_api",
          to_safety: Atom.to_string(via),
          online: online,
          world_id: destination.world_id,
          reason: clip(reason)
        })

        Logger.info(
          "[AdminActions] moved to safety character #{character.id} (#{via}, online: #{online})"
        )

        {:ok,
         %{
           character: character.name,
           character_id: character.id,
           online: online,
           via: via,
           world_id: destination.world_id,
           position: [x, y, z]
         }}
      end
    end
  end

  defp via(character, destination) do
    bind = bind_world(character.bind_point_id)
    capital = bind_world(Exit.capital(character.faction_id))

    cond do
      bind != nil and bind == destination -> :bind_point
      capital != nil and capital == destination -> :capital
      true -> :start
    end
  end

  defp bind_world(id) when is_integer(id) and id > 0 do
    case BezgelorWorld.BindPoint.get(id) do
      nil -> nil
      bind_point -> BezgelorWorld.BindPoint.arrival(bind_point)
    end
  end

  defp bind_world(_), do: nil

  # -- give an item ---------------------------------------------------------------------------

  @doc """
  Mail `count` of item `item_id` to the character named `name`, from the Game Master.
  `{:ok, %{character, character_id, item_id, item, count}}` or `{:error, reason}`:
  `:no_such_character`, `:invalid_count`, `{:unknown_item, id}`, `:too_many_attachments`
  (more than ten stacks), or the mail's own reasons.
  """
  @spec give_item(String.t(), integer(), integer(), String.t(), actor()) ::
          {:ok, map()} | {:error, term()}
  def give_item(name, item_id, count, reason, actor) do
    with :ok <- check_count(count),
         {:ok, character} <- character(name),
         {:ok, %{sent: 1}} <-
           MailAdmin.send_system(
             {:characters, [character.id]},
             [
               sender: {:name, "Game Master"},
               subject: "Returned to you",
               message: "A Game Master returned this to you. Sorry for the trouble.",
               items: [{item_id, count}],
               expires: :default
             ],
             actor.id
           )
           |> sent() do
      audit(actor, "mail.give_item", character.id, %{
        via: "admin_api",
        item_id: item_id,
        count: count,
        reason: clip(reason)
      })

      Logger.info("[AdminActions] gave item #{item_id} x#{count} to character #{character.id}")

      {:ok,
       %{
         character: character.name,
         character_id: character.id,
         item_id: item_id,
         item: Names.name(:item, item_id),
         count: count
       }}
    end
  end

  defp check_count(count) when is_integer(count) and count >= 1 and count <= @max_count, do: :ok
  defp check_count(_), do: {:error, :invalid_count}

  defp sent({:ok, %{sent: 1}} = ok), do: ok
  defp sent({:ok, %{failed: [{_id, reason} | _]}}), do: {:error, reason}
  defp sent({:ok, _}), do: {:error, :not_sent}
  defp sent({:error, _} = error), do: error

  # -- removed mail ---------------------------------------------------------------------------

  @doc """
  The newest mails of the character named `name` that were removed (expired or deleted by an
  admin) while they still held items or credits: at most #{@max_listed}, newest first.
  `{:ok, %{character, character_id, mails: [%{log_id, event, at, subject, credits, items,
  restored}]}}`, each item `%{item_id, item, count}`; `restored` is true when it was sent again
  before.
  """
  @spec removed_mail(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def removed_mail(name, opts \\ []) do
    limit = opts |> Keyword.get(:limit, @max_listed) |> min(@max_listed) |> max(1)

    with {:ok, character} <- character(name) do
      rows =
        from(l in MailLog,
          where: l.recipient_id == ^character.id and l.event in ^@removed_events,
          where: l.credits > 0 or fragment("cardinality(?) > 0", l.attachments),
          order_by: [desc: l.at, desc: l.id],
          limit: ^limit
        )
        |> Repo.all()

      restored = restored_ids(Enum.map(rows, & &1.id))

      {:ok,
       %{
         character: character.name,
         character_id: character.id,
         mails: Enum.map(rows, &mail_row(&1, restored))
       }}
    end
  end

  defp mail_row(row, restored) do
    %{
      log_id: row.id,
      event: row.event,
      at: row.at,
      subject: row.subject || "",
      credits: row.credits,
      items:
        Enum.map(row.attachments, fn a ->
          %{item_id: a["item_id"], item: Names.name(:item, a["item_id"]), count: a["quantity"]}
        end),
      restored: MapSet.member?(restored, row.id)
    }
  end

  @doc """
  Send again what removed mail log row `log_id` held. Refused with `:already_restored` when it
  was restored before, unless `again` is true. `{:ok, %{log_id, character_id, mail_id}}` or
  `{:error, reason}` (`:not_found`, `:not_restorable`, `:nothing_to_restore`, ...).
  """
  @spec restore_mail(integer(), boolean(), String.t(), actor()) :: {:ok, map()} | {:error, term()}
  def restore_mail(log_id, again, reason, actor) when is_integer(log_id) do
    if not again and MapSet.member?(restored_ids([log_id]), log_id) do
      {:error, :already_restored}
    else
      with {:ok, mail} <- MailAdmin.restore(log_id, actor.id) do
        audit(actor, "mail.restore", mail.recipient_id, %{
          via: "admin_api",
          log_id: log_id,
          mail_id: mail.id,
          credits: mail.currency_amount,
          items: Enum.map(mail.attachments, &[&1.item_id, &1.quantity]),
          reason: clip(reason)
        })

        Logger.info(
          "[AdminActions] restored mail log #{log_id} to character #{mail.recipient_id}"
        )

        {:ok, %{log_id: log_id, character_id: mail.recipient_id, mail_id: mail.id}}
      end
    end
  end

  # The log rows already restored, by any way (the portal's Restore button writes the same entry).
  defp restored_ids([]), do: MapSet.new()

  defp restored_ids(ids) do
    keys = Enum.map(ids, &to_string/1)

    from(a in AdminAuditLog,
      where: a.action == "mail.restore",
      where: fragment("(?->>'log_id')", a.details) in ^keys,
      select: fragment("(?->>'log_id')::bigint", a.details)
    )
    |> Repo.all()
    |> MapSet.new()
  end

  # -- helpers --------------------------------------------------------------------------------

  defp character(name) when is_binary(name) do
    case String.trim(name) do
      "" ->
        {:error, :no_such_character}

      trimmed ->
        case Characters.get_character_by_name(trimmed) do
          nil -> {:error, :no_such_character}
          character -> {:ok, character}
        end
    end
  end

  defp character(_), do: {:error, :no_such_character}

  defp audit(actor, action, character_id, details) do
    {:ok, _} = Authorization.log_action(actor, action, "character", character_id, details)
    :ok
  end

  defp clip(reason) when is_binary(reason), do: String.slice(String.trim(reason), 0, @max_reason)
  defp clip(_), do: ""
end
