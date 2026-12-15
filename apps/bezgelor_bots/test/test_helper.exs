# The tests that bring a bot into a world need the client's data (BezgelorData.DataDir); the others do not.
{client_exclude, client_include} = BezgelorData.DataDir.test_tags()

# As the world's own tests: what a character earns is kept in memory. Put back after the suite, for the apps whose
# tests run after these in the same VM.
stores = [
  quest_store: BezgelorWorld.Quest.MemoryStore,
  path_store: BezgelorWorld.Path.MemoryStore,
  progress_store: BezgelorWorld.Progress.MemoryStore,
  ability_store: :memory
]

before = for {key, _} <- stores, do: {key, Application.fetch_env(:bezgelor_world, key)}
for {key, store} <- stores, do: Application.put_env(:bezgelor_world, key, store)

ExUnit.after_suite(fn _ ->
  for {key, was} <- before do
    case was do
      {:ok, store} -> Application.put_env(:bezgelor_world, key, store)
      :error -> Application.delete_env(:bezgelor_world, key)
    end
  end
end)

BezgelorDb.DataCase.start_exunit(
  exclude: client_exclude,
  include: client_include,
  assert_receive_timeout: 1_000
)
