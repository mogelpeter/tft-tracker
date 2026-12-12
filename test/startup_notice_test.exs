defmodule Tft_tracker.StartupNoticeTest do
  use ExUnit.Case
  @moduletag :redis

  alias Tft_tracker.{RedisWorker, StartupNotice}
  alias Tft_tracker.Database.Protection

  defmodule FakeDiscord do
    def create_message(channel, embeds: [embed]) do
      send(:startup_test, {:created, channel, embed})
      {:ok, %{id: System.unique_integer([:positive])}}
    end
  end

  setup do
    Process.register(self(), :startup_test)
    Tft_tracker.TestRedis.start!()
    start_supervised!({Tft_tracker.Monitoring.MetricsCollector, []})
    Application.put_env(:tft_tracker, :discord_api, FakeDiscord)
    on_exit(fn -> Application.delete_env(:tft_tracker, :discord_api) end)
  end

  test "posts one short message into every channel set with /set_channel" do
    GenServer.call(RedisWorker, {:set_guild_channel, 123_456_789_012_345_678, 555})
    GenServer.call(RedisWorker, {:set_guild_channel, 223_456_789_012_345_678, 666})

    StartupNotice.send_notice()

    assert_received {:created, 555, embed}
    assert_received {:created, 666, ^embed}
    refute_received {:created, _, _}
    assert embed.description == "✅ TFT Tracker is online, tracking 0 summoners."
    assert embed.fields in [nil, []]
  end

  test "stays quiet without a channel" do
    StartupNotice.send_notice()

    refute_received {:created, _, _}
  end

  test "no webhook is needed to start" do
    assert Protection.validate_environment() == :ok
  end
end
