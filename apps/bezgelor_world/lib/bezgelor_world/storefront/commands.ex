defmodule BezgelorWorld.Storefront.Commands do
  @moduledoc """
  The GM chat commands of the storefront, the reward tracks and the daily login
  (`ClientChatHandler` checks the permission and sends the reply):

      /c currency account add|remove|set <currency> <amount> [<character name>]
      /c store mode [paid|free]
      /c store list [<text>] | info <offerId> | on|off <offerId>
      /c store price <offerId> <premium> [<omnibits>] | reset <offerId>
      /c store buy <offerId> [premium|omnibits]
      /c store coins [<amount>]          (testers, testing server only)
      /c rewardtrack list | points <trackId> <n> | reset <trackId>
      /c dailylogin | set <days> | claim | reset

  In `:paid` mode (the default, `BezgelorWorld.Storefront.Mode`) the premium currencies exist
  only by these grants (and the portal's account page). `/c currency account ...` is **audited**:
  the currency trail (`account_currency_transactions`) names the GM character, and an entry
  goes into the admin audit log (`gm.currency_add|remove|set`) with the amount, the new balance
  and the storefront mode. The target defaults to the GM's own account; a character name
  targets that character's account, and its client is told at once.

  `<currency>` is an AccountCurrencyType id or a name: protobucks, ncoins, omnibits, servicetoken,
  loyalty (Cosmic Reward Points), ...

  `/c store coins [<amount>]` is a tester form (`tester.tools`, `BezgelorWorld.CommandPermissions`):
  it adds the store's first premium currency (Protobucks) to the typing player's **own** account,
  at most 10,000,000 per call (also the default), so a tester can try the paid store. It answers only on a node that is not production
  (`Storefront.TestingInstance.testing_instance?/0`). The chat handler writes it to the admin audit log like
  any tester command; the currency trail names the character.
  """

  alias BezgelorData.Store
  alias BezgelorDb.{Authorization, Characters, DailyLogins, RewardTracks, Storefront}
  alias BezgelorWorld.Account.{Currencies, Delivery}
  alias BezgelorWorld.Appearance.Commands, as: AppearanceCommands
  alias BezgelorWorld.Rewards.{DailyLogin, TrackRules, Tracks}
  alias BezgelorWorld.Storefront, as: Shop
  alias BezgelorWorld.Storefront.{Mode, TestingInstance}

  # Most premium coins one `/c store coins` adds.
  @max_tester_coins 10_000_000

  @spec run(String.t(), [String.t()], map()) :: {String.t(), [struct()], [atom()]}
  def run(category, args, ctx) do
    do_run(category, args, ctx)
  rescue
    error -> {"#{category} command failed: #{Exception.message(error)}", [], []}
  end

  # -- /c currency account ---------------------------------------------------------------------------

  defp do_run("currency", ["account", action, currency, amount | rest], ctx) when action in ["add", "remove", "set"] do
    with id when is_integer(id) <- AppearanceCommands.currency_id(currency),
         {n, ""} <- Integer.parse(amount),
         {:ok, target} <- target_account(ctx, rest) do
      actor = "gm character #{ctx.character_id}"

      result =
        case action do
          "add" -> Currencies.grant(target.account_id, id, n, "gm", actor: actor)
          "remove" -> Currencies.spend(target.account_id, id, n, "gm", actor: actor)
          "set" -> Currencies.set(target.account_id, id, n, "gm", actor: actor)
        end

      case result do
        {:ok, balance, packets} ->
          audit(ctx, "gm.currency_#{action}", target.account_id, %{
            currency_id: id,
            amount: n,
            balance: balance,
            storefront_mode: Mode.current(),
            character: target.name
          })

          if target.account_id == ctx.account_id do
            {"#{name_of(id)} (#{id}) of your account is now #{balance}.", packets, []}
          else
            Delivery.push_to_account(target.account_id, packets)
            {"#{name_of(id)} (#{id}) of #{target.name}'s account is now #{balance}.", [], []}
          end

        {:error, reason} ->
          {"Refused: #{reason}.", [], []}
      end
    else
      {:error, :no_such_character} -> {"No character with that name.", [], []}
      _ -> {"Usage: /c currency account add|remove|set <currency id or name> <amount> [<character name>]", [], []}
    end
  end

  defp do_run("currency", _args, _ctx),
    do: {"Usage: /c currency account add|remove|set <currency id or name> <amount> [<character name>] | /c currency character add credits <amount>", [], []}

  # -- /c store -----------------------------------------------------------------------------------------

  # A tester's own premium coins, on the testing server only.
  defp do_run("store", ["coins" | rest], ctx) do
    case coin_amount(rest) do
      {:ok, n} ->
        case tester_coins(ctx, n) do
          {:ok, text, packets} -> {text, packets, []}
          {:error, text} -> {text, [], []}
        end

      :error ->
        {"Usage: /c store coins [<amount>] (1 to #{@max_tester_coins}, the default)", [], []}
    end
  end

  defp do_run("store", ["mode"], _ctx), do: {"Storefront mode: #{Mode.current()} (#{Shop.active_count()} offers on sale).", [], []}

  defp do_run("store", ["mode", mode], ctx) when mode in ["paid", "free"] do
    Mode.put(String.to_existing_atom(mode))
    audit(ctx, "gm.store_mode", nil, %{mode: mode})
    {"Storefront mode is now #{mode} until the server restarts (set config :bezgelor_world, :storefront_mode to keep it).", [], []}
  end

  defp do_run("store", ["list" | text], _ctx) do
    query = text |> Enum.join(" ") |> String.downcase()

    offers =
      Shop.catalog().offers
      |> Enum.filter(&(query == "" or String.contains?(String.downcase(&1.name), query)))
      |> Enum.take(15)

    body =
      Enum.map_join(offers, "; ", fn o ->
        "#{o.id} #{o.name} (#{o.premium_price} / #{o.alternative_price}#{if o.active, do: "", else: ", off"})"
      end)

    {"Offers: " <> if(body == "", do: "none", else: body), [], []}
  end

  defp do_run("store", ["info", id], _ctx) do
    with {offer_id, ""} <- Integer.parse(id), %{} = o <- Shop.offer(offer_id) do
      {"Offer #{o.id} #{o.name}: #{o.kind}, category #{o.category_id}, premium #{o.premium_price}, Omnibits #{o.alternative_price}, " <>
         "#{if o.active, do: "on sale", else: "off sale"}, sold #{Storefront.sold(o.id)}.", [], []}
    else
      _ -> {"No such offer.", [], []}
    end
  end

  defp do_run("store", [switch, id], ctx) when switch in ["on", "off"] do
    with {offer_id, ""} <- Integer.parse(id), %{} <- Shop.offer(offer_id),
         {:ok, _} <- Storefront.put_setting(offer_id, %{active: switch == "on"}, "gm character #{ctx.character_id}") do
      audit(ctx, "gm.store_offer_#{switch}", nil, %{offer_id: offer_id})
      {"Offer #{offer_id} is #{if switch == "on", do: "on", else: "off"} sale.", [], []}
    else
      _ -> {"No such offer.", [], []}
    end
  end

  defp do_run("store", ["price", id, premium | rest], ctx) do
    with {offer_id, ""} <- Integer.parse(id),
         {p, ""} <- Integer.parse(premium),
         {a, ""} <- alt(rest),
         %{} <- Shop.offer(offer_id),
         attrs = %{premium_price: p, alternative_price: a},
         {:ok, _} <- Storefront.put_setting(offer_id, Map.reject(attrs, fn {_, v} -> is_nil(v) end), "gm character #{ctx.character_id}") do
      audit(ctx, "gm.store_offer_price", nil, %{offer_id: offer_id, premium: p, alternative: a})
      {"Offer #{offer_id} now costs #{p} premium.", [], []}
    else
      _ -> {"Usage: /c store price <offerId> <premium> [<omnibits>]", [], []}
    end
  end

  defp do_run("store", ["reset", id], ctx) do
    case Integer.parse(id) do
      {offer_id, ""} ->
        Storefront.reset_setting(offer_id)
        audit(ctx, "gm.store_offer_reset", nil, %{offer_id: offer_id})
        {"Offer #{offer_id} is back to the catalog defaults.", [], []}

      _ ->
        {"Usage: /c store reset <offerId>", [], []}
    end
  end

  defp do_run("store", ["buy", id | rest], ctx) do
    with {offer_id, ""} <- Integer.parse(id), %{} = offer <- Shop.offer(offer_id) do
      currency = if rest == ["omnibits"], do: Shop.alternative_currency(), else: hd(Shop.premium_currencies())
      {:ok, price} = Shop.price(offer, currency)

      request = %{
        offer_id: offer_id,
        currency_id: currency,
        price: price / 1,
        category_id: offer.category_id,
        quantity: 1,
        character_id: 0,
        friend_id: 0,
        gift_name: ""
      }

      {packets, effects} = Shop.purchase(ctx, request)
      {"Bought #{offer.name} with currency #{currency}.", packets, effects}
    else
      _ -> {"Usage: /c store buy <offerId> [premium|omnibits]", [], []}
    end
  end

  defp do_run("store", _args, _ctx),
    do: {"Usage: /c store mode [paid|free] | list [text] | info <id> | on|off <id> | price <id> <premium> [<omnibits>] | reset <id> | buy <id> | coins [amount]", [], []}

  # -- /c rewardtrack -------------------------------------------------------------------------------------

  defp do_run("rewardtrack", ["list"], ctx) do
    states = RewardTracks.list(ctx.account_id, ctx.character_id) |> Map.new(&{&1.track_id, &1})
    crp = BezgelorDb.AccountCurrencies.balance(ctx.account_id, Tracks.loyalty_currency())
    loyalty = TrackRules.loyalty_progress(crp)

    text =
      TrackRules.tracks()
      |> Map.values()
      |> Enum.sort_by(& &1.id)
      |> Enum.filter(&(&1.type in [2, 3] or Map.has_key?(states, &1.id)))
      |> Enum.map_join("; ", fn t ->
        points = if t.type == 2, do: Map.get(loyalty, t.id, 0), else: (states[t.id] && states[t.id].points) || 0
        "#{t.id} #{t.name} [type #{t.type}] #{points}/#{List.last(t.costs)}"
      end)

    {"Cosmic Reward Points: #{crp}. Tracks: " <> text, [], []}
  end

  defp do_run("rewardtrack", ["points", id, n], ctx) do
    with {track_id, ""} <- Integer.parse(id), {points, ""} <- Integer.parse(n), true <- points > 0 do
      case Tracks.add_points(ctx, track_id, points, :admin) do
        {:ok, packets} -> {"Added #{points} points to track #{track_id}.", packets, []}
        {:error, :loyalty_track} -> {"Cosmic Rewards follow the account currency: /c currency account add loyalty #{points}", [], []}
        {:error, :unknown_track} -> {"No such track.", [], []}
      end
    else
      _ -> {"Usage: /c rewardtrack points <trackId> <n>", [], []}
    end
  end

  defp do_run("rewardtrack", ["reset", id], ctx) do
    with {track_id, ""} <- Integer.parse(id), %{} = track <- TrackRules.get(track_id) do
      RewardTracks.reset(ctx.account_id, if(TrackRules.scope(track) == :account, do: nil, else: ctx.character_id), track_id)
      {"Track #{track_id} progress forgotten (log in again to see it).", [], []}
    else
      _ -> {"Usage: /c rewardtrack reset <trackId>", [], []}
    end
  end

  defp do_run("rewardtrack", _args, _ctx), do: {"Usage: /c rewardtrack list | points <trackId> <n> | reset <trackId>", [], []}

  # -- /c dailylogin ----------------------------------------------------------------------------------------

  defp do_run("dailylogin", [], ctx) do
    row = DailyLogins.get(ctx.account_id)

    text =
      if row,
        do: "login days #{row.total_days}, streak #{row.streak_days}, claimed through day #{row.claimed_through}, #{DailyLogin.available(row)} waiting.",
        else: "no login days counted yet."

    {"Daily login: " <> text, [], []}
  end

  defp do_run("dailylogin", ["set", days], ctx) do
    case Integer.parse(days) do
      {n, ""} when n >= 0 ->
        DailyLogins.set(ctx.account_id, %{total_days: n, streak_days: min(n, 1), claimed_through: 0, last_login_on: Date.utc_today()})
        {"Login days set to #{n}, none claimed.", [DailyLogin.packet(ctx.account_id)], []}

      _ ->
        {"Usage: /c dailylogin set <days>", [], []}
    end
  end

  defp do_run("dailylogin", ["claim"], ctx) do
    {packets, effects} = DailyLogin.claim(ctx)
    {"Claimed.", packets, effects}
  end

  defp do_run("dailylogin", ["reset"], ctx) do
    DailyLogins.set(ctx.account_id, %{total_days: 0, streak_days: 0, claimed_through: 0, last_login_on: nil})
    {"Daily login forgotten; the next world entry counts day 1.", [DailyLogin.packet(ctx.account_id)], []}
  end

  defp do_run("dailylogin", _args, _ctx), do: {"Usage: /c dailylogin [set <days> | claim | reset]", [], []}

  # -- helpers ----------------------------------------------------------------------------------------------

  @doc """
  `/c store coins` (and the Field Kit's `store.coins`): add `amount` premium coins (the store's
  first premium currency, Protobucks) to the caller's own account, capped at
  `max_tester_coins/0`, on a node that is not production. The caller's permission (`tester.tools`)
  is checked, and audited, by the chat handler. Returns `{:ok, text, packets}` or `{:error, text}`.
  """
  @spec tester_coins(map(), pos_integer()) :: {:ok, String.t(), [struct()]} | {:error, String.t()}
  def tester_coins(ctx, amount) when is_integer(amount) and amount > 0 do
    n = min(amount, @max_tester_coins)
    currency = hd(Shop.premium_currencies())

    with {:instance, true} <- {:instance, TestingInstance.testing_instance?()},
         {:ok, balance, packets} <-
           Currencies.grant(ctx.account_id, currency, n, "tester",
             actor: "tester character #{ctx[:character_id]}",
             details: %{command: "store coins"}
           ) do
      note = if n < amount, do: " (at most #{@max_tester_coins} at a time)", else: ""
      {:ok, "Added #{n} #{name_of(currency)} to your account#{note}; you have #{balance}. Testing server only.", packets}
    else
      {:instance, false} -> {:error, "/c store coins is only for the testing server."}
      {:error, reason} -> {:error, "Refused: #{reason}."}
    end
  end

  @doc "Most premium coins one `/c store coins` adds."
  def max_tester_coins, do: @max_tester_coins

  # The amount of `/c store coins`: the cap when left out.
  defp coin_amount([]), do: {:ok, @max_tester_coins}

  defp coin_amount([amount]) do
    case Integer.parse(String.replace(amount, ",", "")) do
      {n, ""} when n > 0 -> {:ok, n}
      _ -> :error
    end
  end

  defp coin_amount(_), do: :error

  defp alt([]), do: {nil, ""}
  defp alt([a]), do: Integer.parse(a)
  defp alt(_), do: :error

  defp target_account(ctx, []), do: {:ok, %{account_id: ctx.account_id, name: "you"}}

  defp target_account(_ctx, name_parts) do
    case Characters.get_character_by_name(Enum.join(name_parts, " ")) do
      %{account_id: account_id, name: name} -> {:ok, %{account_id: account_id, name: name}}
      _ -> {:error, :no_such_character}
    end
  end

  defp audit(ctx, action, target_account_id, details) do
    Authorization.log_action(
      %{id: ctx.account_id},
      action,
      if(target_account_id, do: "account"),
      target_account_id,
      Map.put(details, :gm_character_id, ctx.character_id)
    )
  rescue
    _ -> :ok
  end

  defp name_of(id) do
    with {:ok, type} <- Store.get_account_currency_type(id),
         {:ok, name} <- BezgelorData.get_text(Map.get(type, :localizedTextId, 0)) do
      name
    else
      _ -> "currency #{id}"
    end
  end
end
