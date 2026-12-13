defmodule BezgelorWorld.Appearance.StylistSweepTest do
  @moduledoc """
  Every option the stylist offers, for every race and sex of both factions, saved one after
  another on one character each (`BezgelorWorld.Appearance.Stylist.change/2`): each save is
  accepted, costs its CharacterCustomizationSelection price, stores the look and its visuals,
  and loses no body visual the starting look has; at the end the credits spent add up. Then
  every race change of every class, in service tokens: the races the class can be are taken,
  the others refused.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorDb.{Characters, Inventory}
  alias BezgelorProtocol.Customization
  alias BezgelorProtocol.Packets.World.ClientCharacterAppearanceChange
  alias BezgelorWorld.Appearance.Stylist

  @moduletag timeout: 300_000

  # {faction, race, sex}: every pair an enabled CharacterCreation row has.
  defp bodies do
    for row <- Store.get_all_character_creations(),
        Map.get(row, :enabled) in [true, 1],
        row.raceId != 0,
        uniq: true,
        do: {row.factionId, row.raceId, row.sex}
  end

  defp class_for(faction, race) do
    Enum.find_value(Store.get_all_character_creations(), fn row ->
      if Map.get(row, :enabled) in [true, 1] and row.factionId == faction and row.raceId == race,
        do: row.classId
    end)
  end

  # The options of a race and sex for a faction: labels of the faction (or of none), values
  # the stylist offers that have a price row.
  defp options(faction, race, sex) do
    Stylist.offered_values(race, sex)
    |> Enum.filter(fn {label, _} -> Store.customization_label_faction(label) in [0, faction] end)
    |> Enum.map(fn {label, values} ->
      {label, Enum.filter(values, &match?({:ok, _}, Store.customization_selection(label, &1)))}
    end)
    |> Enum.reject(fn {_, values} -> values == [] end)
    |> Enum.sort()
  end

  defp character({faction, race, sex}, look) do
    account = create_account("sweep")

    character =
      create_character!(account.id, %{
        race: race,
        sex: sex,
        faction_id: faction,
        class: class_for(faction, race)
      })

    {labels, values} = Enum.unzip(look)

    {:ok, _} =
      character.appearance
      |> BezgelorDb.Schema.CharacterAppearance.changeset(%{
        labels: labels,
        values: values,
        bones: [],
        visuals: Customization.visuals(race, sex, labels, values)
      })
      |> BezgelorDb.Repo.update()

    {account, Characters.get_character(account.id, character.id)}
  end

  defp ctx(account, character),
    do: %{
      account_id: account.id,
      character_id: character.id,
      character: character,
      at_stylist?: true
    }

  defp slots(visuals), do: MapSet.new(visuals, &(&1[:slot] || &1["slot"]))

  test "every option of every race and sex saves, costs its price and keeps the body whole" do
    results =
      for {faction, race, sex} = body <- bodies() do
        opts = options(faction, race, sex)
        base = Enum.map(opts, fn {label, [first | _]} -> {label, first} end)
        {account, character} = character(body, base)
        {:ok, _} = Inventory.modify_currency(character.id, :gold, 500_000_000)
        start_gold = Inventory.get_currency(character.id, :gold)
        labels = Enum.map(base, &elem(&1, 0))
        base_slots = slots(Customization.visuals(race, sex, labels, Enum.map(base, &elem(&1, 1))))

        {saves, spent, _look, failures} =
          Enum.reduce(opts, {0, 0, Map.new(base), []}, fn {label, values}, acc ->
            Enum.reduce(values, acc, fn value, {saves, spent, look, failures} ->
              if look[label] == value do
                {saves, spent, look, failures}
              else
                new_look = Map.put(look, label, value)
                new_values = Enum.map(labels, &new_look[&1])
                current = Characters.get_character(account.id, character.id)

                request = %ClientCharacterAppearanceChange{
                  race: race,
                  sex: sex,
                  labels: labels,
                  values: new_values,
                  bones: [],
                  use_service_tokens: false
                }

                {:ok, %{cost: price}} = Store.customization_selection(label, value)

                case Stylist.change(ctx(account, current), request) do
                  {_packets, [{:appearance_changed, stored}]} ->
                    lost = MapSet.difference(base_slots, slots(stored.appearance.visuals))

                    failures =
                      cond do
                        stored.appearance.values != new_values ->
                          [{body, label, value, :not_stored} | failures]

                        MapSet.size(lost) > 0 ->
                          [{body, label, value, {:lost_slots, MapSet.to_list(lost)}} | failures]

                        true ->
                          failures
                      end

                    {saves + 1, spent + price, new_look, failures}

                  {[], []} ->
                    # Refused: only a look the table gives no body part for may be.
                    worn = slots(Customization.visuals(race, sex, labels, new_values))

                    if Enum.all?([24, 25, 26, 28, 70], &MapSet.member?(worn, &1)),
                      do: {saves, spent, look, [{body, label, value, :refused} | failures]},
                      else: {saves, spent, look, failures}
                end
              end
            end)
          end)

        gold = Inventory.get_currency(character.id, :gold)

        failures =
          if start_gold - gold != spent,
            do: [{body, :gold, start_gold - gold, spent} | failures],
            else: failures

        {saves, failures}
      end

    saves = results |> Enum.map(&elem(&1, 0)) |> Enum.sum()
    failures = Enum.flat_map(results, &elem(&1, 1))

    assert failures == [],
           "#{length(failures)} of the saves failed: #{inspect(Enum.take(failures, 20), limit: :infinity)}"

    # 15 races and sexes, about a thousand options between them
    assert length(bodies()) == 15
    assert saves > 900
  end

  test "every race change of every class, in service tokens: allowed races taken, the others refused" do
    previous = Application.get_env(:bezgelor_world, :storefront_mode)
    Application.put_env(:bezgelor_world, :storefront_mode, :free)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_world, :storefront_mode, previous),
        else: Application.delete_env(:bezgelor_world, :storefront_mode)
    end)

    creations =
      Enum.filter(
        Store.get_all_character_creations(),
        &(Map.get(&1, :enabled) in [true, 1] and &1.raceId != 0)
      )

    allowed = MapSet.new(creations, &{&1.factionId, &1.raceId, &1.classId, &1.sex})

    failures =
      for {faction, class} <- Enum.uniq(Enum.map(creations, &{&1.factionId, &1.classId})),
          {f2, race, sex} <- bodies(),
          f2 == faction,
          # start from another race of the faction that the class can be
          from =
            Enum.find(bodies(), fn {f, r, s} ->
              f == faction and r != race and MapSet.member?(allowed, {f, r, class, s})
            end),
          from != nil,
          reduce: [] do
        failures ->
          {_, from_race, from_sex} = from
          base = Enum.map(options(faction, from_race, from_sex), fn {l, [v | _]} -> {l, v} end)
          {account, character} = character(from, base)
          # the class under test (the stylist reads it from the character it is given)
          character = %{character | class: class}
          target = Enum.map(options(faction, race, sex), fn {l, [v | _]} -> {l, v} end)
          {labels, values} = Enum.unzip(target)

          request = %ClientCharacterAppearanceChange{
            race: race,
            sex: sex,
            labels: labels,
            values: values,
            bones: [],
            use_service_tokens: true
          }

          expected? = MapSet.member?(allowed, {faction, race, class, sex})

          case {expected?, Stylist.change(ctx(account, character), request)} do
            {true,
             {_,
              [{:appearance_changed, %{race: ^race, sex: ^sex}}, {:return_to_character_select, _}]}} ->
              failures

            {false, {[], []}} ->
              failures

            {expected?, result} ->
              [{faction, class, race, sex, expected?, result} | failures]
          end
      end

    assert failures == [], inspect(Enum.take(failures, 10), limit: :infinity)
  end
end
