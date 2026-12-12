defmodule BezgelorWorld.Spell.Illusion do
  @moduledoc """
  How the Esper's Illusion stacks leave (Illusionary Blades). Tooltip text 735664: "If
  Illusionary Blades is not cast for 8 s, remove 1 Illusion every 1 s."

  The client data does it with a chain: each new stack (83072 or 83137, Spell4Base 58438)
  casts 83557, whose Proxy casts the Removal 83558 after 8 s; the Removal force-removes
  the stack's base and casts 83556, whose Proxy casts the Removal again after 1 s. The
  data does not say how an earlier cast's 8 s ends, nor how the force removal takes one
  stack. Ours (designed): a Removal due while the newest stack is younger than the 8 s is
  dropped, which also ends that chain, and a Removal takes one stack. `config
  :bezgelor_world, :illusion_stack_decay, false` runs the rows as before.
  """

  @removal 83_558
  @removal_base 58_827
  @stack_base 58_438
  @stacks [83_072, 83_137]
  # The 8 s of the Proxy row 220879, less room for a timer that runs early.
  @idle_ms 7_500

  @doc "When the newest Illusion stack of `auras` (aura maps) was given, or nil."
  @spec stacked_at([map()]) :: integer() | nil
  def stacked_at(auras) do
    auras
    |> Enum.filter(&(Map.get(&1, :spell4_id) in @stacks))
    |> Enum.map(& &1.applied_at)
    |> Enum.max(fn -> nil end)
  end

  @doc "Is a Proxy of `spell4_id` a Removal that comes too early for `unit` (its `:illusion_at`)?"
  @spec early_removal?(non_neg_integer() | nil, map(), integer()) :: boolean()
  def early_removal?(@removal, %{illusion_at: at}, now) when is_integer(at),
    do: on?() and now - at < @idle_ms

  def early_removal?(_spell4_id, _unit, _now), do: false

  @doc "The options of a force removal by `spell4` of the Spell4Base `selected`."
  @spec removal_opts(map(), {atom(), non_neg_integer()}) :: keyword()
  def removal_opts(%{base_spell_id: @removal_base}, {:spell4_base, @stack_base}) do
    if on?(), do: [one_stack: true], else: []
  end

  def removal_opts(_spell4, _selector), do: []

  defp on?, do: Application.get_env(:bezgelor_world, :illusion_stack_decay, true)
end
