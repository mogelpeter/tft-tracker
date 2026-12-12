defmodule Tft_tracker.RedisWorkerTest do
  use ExUnit.Case
  @moduletag :redis

  alias Tft_tracker.RedisWorker

  # Discord ids arrive as integers from Nostrum.
  @guild 123_456_789_012_345_678
  @puuid "test-puuid-0123456789"

  setup do
    start_supervised!(RedisWorker)
    Redix.command!(:redix, ["FLUSHDB"])
    :ok
  end

  defp register(user_id, allow_transfer \\ false) do
    GenServer.call(
      RedisWorker,
      {:register_summoner, @puuid, "euw1", @guild, "name", "tag", @puuid, 29, user_id,
       allow_transfer}
    )
  end

  defp user_summoners(user_id),
    do: GenServer.call(RedisWorker, {:get_user_tracked_summoners, user_id, @guild})

  test "register and unregister a summoner" do
    assert register("111") == :ok
    assert GenServer.call(RedisWorker, {:get_tracked_summoners}) == [@puuid]
    assert user_summoners("111") == [@puuid]

    assert GenServer.call(RedisWorker, {:unregister_summoner, @puuid, :euw1, @guild}) == :ok
    assert GenServer.call(RedisWorker, {:get_tracked_summoners}) == []
    assert user_summoners("111") == []
    assert Redix.command!(:redix, ["KEYS", "summoner:*"]) == []
  end

  test "another member cannot take over a tracked summoner" do
    assert register("111") == :ok
    assert {:error, _} = register("222")
    assert user_summoners("111") == [@puuid]
    assert user_summoners("222") == []
    assert GenServer.call(RedisWorker, {:get_summoner_owner, @puuid, @guild}) == "111"
  end

  test "linking a tracked summoner to another user moves it" do
    assert register("111") == :ok
    assert register("222", true) == :ok
    assert user_summoners("111") == []
    assert user_summoners("222") == [@puuid]
  end

  test "no guilds means no channels" do
    assert GenServer.call(RedisWorker, {:get_guild_ids_channels, []}) == []
  end
end
