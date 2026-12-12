defmodule Tft_tracker.TransferTest do
  use ExUnit.Case
  @moduletag :redis

  alias Tft_tracker.RedisWorker

  @guild 123_456_789_012_345_678
  @puuid "transfer-puuid-0123456789"

  setup do
    start_supervised!(RedisWorker)
    Redix.command!(:redix, ["FLUSHDB"])
    :ok
  end

  defp register(user_id) do
    GenServer.call(
      RedisWorker,
      {:register_summoner, @puuid, "euw1", @guild, "name", "tag", @puuid, 29, user_id, false}
    )
  end

  defp export(), do: GenServer.call(RedisWorker, :export_database)
  defp import_file(json), do: GenServer.call(RedisWorker, {:import_database, json})

  test "export and import restore the database" do
    register("111")
    GenServer.call(RedisWorker, {:set_guild_channel, @guild, 555})
    GenServer.call(RedisWorker, {:add_bot_admin, "999"})
    Redix.command!(:redix, ["SET", "game:#{@puuid}:EUW1_1:messages", "[]"])
    {:ok, json} = export()

    Redix.command!(:redix, ["FLUSHDB"])
    assert {:ok, %{summoners: 1, channels: 1}} = import_file(json)

    assert GenServer.call(RedisWorker, {:get_tracked_summoners}) == [@puuid]
    assert GenServer.call(RedisWorker, {:get_guild_channel, @guild}) == "555"
    assert GenServer.call(RedisWorker, {:get_summoner_owner, @puuid, @guild}) == "111"
    assert GenServer.call(RedisWorker, {:is_bot_admin, "999"})
    refute json =~ "game:"
  end

  test "an imported owner replaces the existing one" do
    register("111")
    {:ok, json} = export()
    Redix.command!(:redix, ["FLUSHDB"])
    register("222")

    assert {:ok, _} = import_file(json)
    assert GenServer.call(RedisWorker, {:get_user_tracked_summoners, "222", @guild}) == []
    assert GenServer.call(RedisWorker, {:get_user_tracked_summoners, "111", @guild}) == [@puuid]
  end

  test "invalid files change nothing" do
    bad_key = ~s({"format":"tft-tracker","version":1,"data":{"bot:admins":["1"],"evil":"x"}})

    bad_platform =
      ~s({"format":"tft-tracker","version":1,"data":{"summoners":["p1"],"summoner:p1:platform":"mars"}})

    no_platform = ~s({"format":"tft-tracker","version":1,"data":{"summoners":["p1"]}})

    for json <- ["no json", "[]", ~s({"data":{}}), bad_key, bad_platform, no_platform] do
      assert {:error, _} = import_file(json), json
    end

    assert Redix.command!(:redix, ["KEYS", "*"]) == []
  end
end
