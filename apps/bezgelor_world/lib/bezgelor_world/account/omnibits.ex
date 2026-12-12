defmodule BezgelorWorld.Account.OmniBits do
  @moduledoc """
  OmniBits earned by playing: defeating a creature that gives experience can drop OmniBits on the account, up to
  a weekly limit.

    * **Per drop**: 1 OmniBit; a Signature account gets 2 more as its bonus (3 in all), sent apart on
      ServerAccountCurrencyGrant (`signature_bonus`) so the client's notice shows it. The Cosmic Reward "OmniBit
      Drop Rate" (entitlement 35, claimed from Cosmic tier 5; `cosmic?/1`) adds one more (2 / 4).
    * **One drop per minute** at most. Retail allowed one every 7 minutes; a minute suits a small server.
    * **Weekly limit**: 120 OmniBits, 360 for a Signature account. Nothing past it.
    * **The week** starts at the weekly reset (`BezgelorWorld.Instances.Rules.reset_at/2`). What was earned is
      the sum of this source's transactions since then (reason `"experience"`).
    * **The client's weekly tooltip** shows its own maximum (GameFormula 1251 x reward property 33) minus what
      ServerOmnibitsWeeklyBonus says was earned; the server sends the value that makes it show what is really
      left of the week.
    * **What the player sees**: the OmniBits burst out of the player as loot bits (ServerLootNotify, one
      AccountCurrency bit per OmniBit, exploding at once), between the credit and the week's total.

  Evidence (`retail/0`, `designed/0`, docs/design/designed-values.md "OmniBits from creature kills"):

    * **retail, client text**: 1 per drop and 120 a week, Signature 3 per drop and 360 a week (the Signature
      comparison lines of the client's text table); the Cosmic Reward "Increases the amount of OmniBits awarded
      on drop by 1". Reward properties agree: Signature tier has OmniBits (5) and OmnibitCap (33) at +2.0.
    * **retail, client binary**: the tooltip's maximum is trunc(GameFormula 1251 dataint0 x reward property 33,
      default 1.0) (WildStar64.exe 0x140006ac0, called by `GameLib.GetOmnibitsBonusInfo` at 0x1407087c0).
    * **designed**: a drop on every creature kill that gives experience, at most one a minute (retail: a chance,
      `OmnibitDropChance`, and one per 7 minutes by the wiki, not the client); the week is the server's weekly
      reset; with both Signature and the Cosmic drop rate a drop is 2 + 2 (how retail combined them is unknown).
  """

  alias BezgelorData.Store
  alias BezgelorDb.AccountCurrencies, as: Db
  alias BezgelorProtocol.Packets.World.{LootItem, ServerLootNotify, ServerOmnibitsWeeklyBonus}
  alias BezgelorWorld.Account.{Currencies, Rewards, Tier}
  alias BezgelorWorld.Instances.Rules

  require Logger

  @omnibits 6
  @reason "experience"
  @per_drop 1
  @signature_bonus 2
  # EntitlementType.CosmicRewardsOmnibitDropRate
  @cosmic_entitlement 35
  @weekly %{0 => 120, 1 => 360}
  # The highest weekly limit: past it no tier can drop, so no tier lookup.
  @most 360
  @cooldown_s 60
  @client_weekly_formula 1251
  @client_weekly_property 33
  @no_entitlements %{account: %{}, character: %{}}

  @doc "Values with retail evidence in the client (its text and tables): `%{per_drop, signature_bonus, weekly}`."
  def retail, do: %{per_drop: @per_drop, signature_bonus: @signature_bonus, weekly: @weekly}

  @doc "Values chosen by us, no retail source: `%{cooldown_s}` (retail: 7 minutes by the wiki)."
  def designed, do: %{cooldown_s: @cooldown_s}

  @doc """
  One drop as `{base, signature_bonus}`, with `earned` already this week out of `limit`: the base first (1, 2
  with the Cosmic drop rate), then the Signature bonus, each cut to what the week has left.
  """
  @spec split(non_neg_integer(), 0 | 1, boolean(), non_neg_integer()) :: {non_neg_integer(), non_neg_integer()}
  def split(earned, tier, cosmic, limit) do
    left = max(limit - earned, 0)
    base = min(@per_drop + if(cosmic, do: 1, else: 0), left)
    bonus = if tier == 1, do: min(@signature_bonus, left - base), else: 0
    {base, bonus}
  end

  @doc """
  The OmniBits of one creature kill: the packets for the player (empty when nothing drops: the minute since the
  last drop is not over, or the week's limit is reached). The credit, then the burst out of the player
  (`player_guid`), then the week's total.
  """
  @spec earn(integer() | nil, non_neg_integer() | nil, DateTime.t()) :: [struct()]
  def earn(account_id, player_guid \\ nil, now \\ DateTime.utc_now())

  def earn(account_id, player_guid, now) when is_integer(account_id) do
    # One query decides most kills: a drop inside the last minute, or a week used up for every tier.
    {earned, recent} =
      Db.gained_since_and_recent(account_id, @omnibits, @reason, week_start(now), DateTime.add(now, -@cooldown_s))

    cond do
      recent > 0 -> []
      earned >= @most -> []
      true -> drop(account_id, player_guid, earned)
    end
  rescue
    # This runs in the zone process on a kill: a database error (or an account that is gone) costs the
    # drop, never the zone.
    error ->
      Logger.error("[OmniBits] no drop for account #{account_id}: #{Exception.message(error)}")
      []
  end

  def earn(_account_id, _player_guid, _now), do: []

  defp drop(account_id, player_guid, earned) do
    tier = Tier.of(account_id)
    limit = weekly_limit(tier)

    with true <- earned < limit,
         {base, bonus} = split(earned, tier, cosmic?(account_id), limit),
         amount when amount > 0 <- base + bonus,
         {:ok, _balance, packets} <-
           Currencies.grant(account_id, @omnibits, amount, @reason, signature_bonus: bonus) do
      packets ++ pinata(player_guid, amount) ++ [weekly(tier, earned + amount)]
    else
      _ -> []
    end
  end

  @doc """
  The OmniBits bursting out of the player: ServerLootNotify owned by the player, exploding at once, one
  AccountCurrency bit (OmniBits, amount 1) per OmniBit credited. Already on the account: the bits are only
  the sight of it.
  """
  @spec pinata(non_neg_integer() | nil, non_neg_integer()) :: [ServerLootNotify.t()]
  def pinata(guid, amount) when is_integer(guid) and guid > 0 and amount > 0 do
    bit = %LootItem{type: :account_currency, item_id: @omnibits, amount: 1, can_loot: true, explosion: true}
    [%ServerLootNotify{owner_unit_id: guid, explosion: true, items: List.duplicate(bit, amount)}]
  end

  def pinata(_guid, _amount), do: []

  @doc """
  ServerOmnibitsWeeklyBonus for world entry, as a list: empty without an account or when the database
  can't say (the tooltip then shows the client's own maximum), so world entry never fails over it.
  """
  @spec weekly_packets(integer() | nil) :: [ServerOmnibitsWeeklyBonus.t()]
  def weekly_packets(account_id) when is_integer(account_id) do
    [weekly(Tier.of(account_id), earned_this_week(account_id))]
  rescue
    error ->
      Logger.error("[OmniBits] no weekly total for account #{account_id}: #{Exception.message(error)}")
      []
  end

  def weekly_packets(_account_id), do: []

  # The client shows (its maximum - earned) as what is left: send the earned value that leaves the real rest.
  defp weekly(tier, earned) do
    left = max(weekly_limit(tier) - earned, 0)
    %ServerOmnibitsWeeklyBonus{earned: max(client_weekly_max(tier) - left, 0)}
  end

  @doc "OmniBits the account earned from creature kills since this week's reset."
  @spec earned_this_week(integer(), DateTime.t()) :: non_neg_integer()
  def earned_this_week(account_id, now \\ DateTime.utc_now()),
    do: Db.gained_since(account_id, @omnibits, @reason, week_start(now))

  @doc "When the current week began: the coming weekly reset, a week back."
  @spec week_start(DateTime.t()) :: DateTime.t()
  def week_start(now), do: DateTime.add(Rules.reset_at(:weekly, now), -7 * 86_400)

  @doc "The weekly limit of a tier: 120, or 360 for Signature."
  @spec weekly_limit(0 | 1) :: non_neg_integer()
  def weekly_limit(tier), do: Map.get(@weekly, tier, @weekly[0])

  @doc "The client's own weekly maximum: GameFormula 1251 x reward property 33 of the tier."
  @spec client_weekly_max(0 | 1) :: non_neg_integer()
  def client_weekly_max(tier) do
    base =
      case Store.get_game_formula(@client_weekly_formula) do
        {:ok, row} -> Map.get(row, :dataint0) || 0
        :error -> 0
      end

    trunc(base * Rewards.value(tier, @no_entitlements, @client_weekly_property, 1))
  end

  @doc """
  Whether the account has the Cosmic Reward "OmniBit Drop Rate": entitlement 35
  (CosmicRewardsOmnibitDropRate), which the Cosmic track 13 reward (AccountItem 174, 56 000 points into that
  tier, 136 000 Cosmic Reward Points in all) gives when the player claims it.
  """
  @spec cosmic?(integer()) :: boolean()
  def cosmic?(account_id), do: Map.get(BezgelorDb.Entitlements.list_account(account_id), @cosmic_entitlement, 0) > 0
end
