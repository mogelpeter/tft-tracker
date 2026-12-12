defmodule TftTracker.StoreTest do
  use ExUnit.Case
  @moduletag :redis

  alias TftTracker.{Store, TestStore}

  # Discord ids arrive as integers from Nostrum.
  @guild TestStore.guild()
  @puuid "test-puuid-0123456789"

  setup do
    TestStore.start!()
    :ok
  end

  defp register(user_id, opts \\ [], puuid \\ @puuid),
    do: Store.register(TestStore.player(puuid), @guild, user_id, opts)

  test "register and unregister a player" do
    assert register(111) == :ok
    assert Store.players() == [@puuid]
    assert Store.guild_players(@guild) == [@puuid]
    assert Store.user_players(111, @guild) == [@puuid]
    assert Store.player(@puuid) == %{TestStore.player(@puuid) | icon_id: "29"}

    assert Store.unregister(@puuid, @guild) == :removed
    assert Store.players() == []
    assert Store.player(@puuid) == nil
    assert TestStore.keys("*puuid*") == []
  end

  test "a player stays tracked as long as one server wants them" do
    register(111)
    Store.register(TestStore.player(@puuid), 999, 222)

    assert Store.unregister(@puuid, @guild) == :ok
    assert Store.players() == [@puuid]
    assert Store.owner(@puuid, 999) == "222"
  end

  test "another member cannot take over a tracked player" do
    assert register(111) == :ok
    assert register(222) == {:error, :owned_by_other}
    assert Store.user_players(111, @guild) == [@puuid]
    assert Store.user_players(222, @guild) == []
    assert Store.owner(@puuid, @guild) == "111"
  end

  test "linking a tracked player to another member moves it" do
    assert register(111) == :ok
    assert register(222, transfer: true) == :ok
    assert Store.user_players(111, @guild) == []
    assert Store.user_players(222, @guild) == [@puuid]
  end

  test "the limit holds, also for commands sent at the same time" do
    results =
      1..5
      |> Task.async_stream(&register(111, [limit: 1], "puuid-#{&1}"))
      |> Enum.map(&elem(&1, 1))

    assert Enum.count(results, &(&1 == :ok)) == 1
    assert [puuid] = Store.user_players(111, @guild)
    # The same player again is not a second one.
    assert register(111, [limit: 1], puuid) == :ok
  end

  test "channels of servers that chose one" do
    register(111)
    assert Store.channels(@puuid) == []
    assert Store.all_channels() == []

    Store.set_channel(@guild, 555)
    Store.register(TestStore.player(@puuid), 999, 222)
    assert Store.channels(@puuid) == [555]
    assert Store.channel(@guild) == 555
    assert Store.channel(999) == nil
  end

  test "a profile update does not bring back a removed player" do
    Store.update_profile(@puuid, name: "x")
    assert TestStore.keys("*puuid*") == []
  end

  test "messages of older versions can still be edited" do
    Redix.command!(TftTracker.Redis, ["SET", "game:#{@puuid}:EUW1_1:messages", ~s([["555",7]])])
    assert Store.messages(@puuid, "EUW1_1") == [{555, 7}]
  end

  test "bot admins" do
    assert Store.add_admin(999)
    refute Store.add_admin(999)
    assert Store.admin?("999")
    assert Store.remove_admin(999)
    refute Store.admin?(999)
  end
end
