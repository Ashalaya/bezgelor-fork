# The tests that bring a bot into a world need the client's data (BezgelorData.DataDir); the others do not.
{client_exclude, client_include} = BezgelorData.DataDir.test_tags()

# As the world's own tests: what a character earns is kept in memory.
Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.MemoryStore)
Application.put_env(:bezgelor_world, :path_store, BezgelorWorld.Path.MemoryStore)
Application.put_env(:bezgelor_world, :progress_store, BezgelorWorld.Progress.MemoryStore)
Application.put_env(:bezgelor_world, :ability_store, :memory)

BezgelorDb.DataCase.start_exunit(
  exclude: client_exclude,
  include: client_include,
  assert_receive_timeout: 1_000
)
