defmodule TftTracker.TransferTest do
  use ExUnit.Case
  @moduletag :redis

  alias TftTracker.{Store, TestStore}

  @guild TestStore.guild()
  @puuid "transfer-puuid-0123456789"

  setup do
    TestStore.start!()
    :ok
  end

  defp flush, do: Redix.command!(TftTracker.Redis, ["FLUSHDB"])

  test "export and import restore the database" do
    TestStore.track!(@puuid)
    Store.add_admin(999)
    Store.put_messages(@puuid, "EUW1_1", [{555, 1}])
    {:ok, json} = Store.export()

    flush()
    assert {:ok, %{summoners: 1, channels: 1, admins: 1}} = Store.import(json)

    assert Store.players() == [@puuid]
    assert Store.player(@puuid).name == "name"
    assert Store.channel(@guild) == 555
    assert Store.owner(@puuid, @guild) == "111"
    assert Store.admin?(999)
    refute json =~ "game:"
  end

  test "an imported owner replaces the existing one" do
    TestStore.track!(@puuid)
    {:ok, json} = Store.export()
    flush()
    Store.register(TestStore.player(@puuid), @guild, 222)

    assert {:ok, _} = Store.import(json)
    assert Store.user_players(222, @guild) == []
    assert Store.user_players(111, @guild) == [@puuid]
  end

  test "invalid files change nothing" do
    file = &~s({"format":"tft-tracker","version":1,"data":#{&1}})

    for json <- [
          "no json",
          "[]",
          ~s({"data":{}}),
          file.(~s({"bot:admins":["1"],"evil":"x"})),
          file.(~s({"summoners":["p1"],"summoner:p1:platform":"mars"})),
          file.(~s({"summoners":["p1"]})),
          file.(~s({"guild:1:channel":"general"}))
        ] do
      assert {:error, _} = Store.import(json), json
    end

    assert TestStore.keys("*") -- ["tft_tracker:write_test"] == []
  end
end
