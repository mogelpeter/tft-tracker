defmodule TftTracker.StartupTest do
  use ExUnit.Case
  @moduletag :redis

  alias TftTracker.{FakeDiscord, Startup, Store, TestStore}

  setup do
    FakeDiscord.use!()
    TestStore.start!()
    :ok
  end

  test "posts one short message into every channel set with /set_channel" do
    Store.set_channel(1, 555)
    Store.set_channel(2, 666)

    Startup.send_notice()

    assert_received {:created, 555, _, embed}
    assert_received {:created, 666, _, ^embed}
    refute_received {:created, _, _, _}
    assert embed.description == "✅ TFT Tracker is online, tracking 0 summoners."
  end

  test "stays quiet without a channel" do
    Startup.send_notice()
    refute_received {:created, _, _, _}
  end
end
