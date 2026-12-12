defmodule Tft_tracker.CommandsTest do
  use ExUnit.Case, async: true

  alias Tft_tracker.Commands
  alias Tft_tracker.Types.Platforms

  @commands [
    Commands.Track,
    Commands.Untrack,
    Commands.SetChannel,
    Commands.Trackedlist,
    Commands.Profile,
    Commands.Link,
    Commands.Addadmin,
    Commands.Removeadmin,
    Commands.Export,
    Commands.Import
  ]

  test "every platform choice is a platform the Riot client knows" do
    for {module, option} <- [{Commands.Track, "platform"}, {Commands.Link, "region"}],
        choice <- Enum.find(module.options(), &(&1.name == option)).choices do
      assert Platforms.valid?(choice.value), "#{inspect(module)} offers #{choice.value}"
    end
  end

  test "autocomplete is only requested on option types Discord allows it for" do
    for module <- @commands, option <- module.options(), option[:autocomplete] do
      assert option.type in [:string, :integer, :number], "#{inspect(module)} #{option.name}"
    end
  end

  test "ephemeral responses are sent with the Discord flag" do
    assert Tft_tracker.CommandHandler.response_data(content: "x", ephemeral: true) ==
             %{content: "x", flags: 64}

    assert Tft_tracker.CommandHandler.response_data(content: "x") == %{content: "x"}
  end
end
