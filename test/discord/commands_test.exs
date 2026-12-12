defmodule TftTracker.Discord.CommandsTest do
  use ExUnit.Case, async: true

  alias TftTracker.Discord.{Command, Commands}
  alias TftTracker.Riot.Platform

  test "every command is complete enough for Discord" do
    for definition <- Commands.definitions() do
      assert definition.name =~ ~r/\A[a-z_]{1,32}\z/
      assert String.length(definition.description) in 1..100

      for option <- definition.options do
        assert is_integer(option.type), "#{definition.name} #{option.name}"
        assert String.length(option.description) in 1..100
        # Discord rejects all commands if one option offers suggestions it cannot have.
        if option[:autocomplete], do: assert(option.type == 3)
      end
    end

    assert {:ok, _} = Jason.encode(Commands.definitions())
  end

  test "every platform choice is a platform the Riot client knows" do
    for choice <- Platform.choices(), do: assert(Platform.parse(choice.value))
  end

  test "ephemeral answers are sent with the Discord flag" do
    assert Commands.response_data(%{content: "x", ephemeral: true}) == %{content: "x", flags: 64}
    assert Commands.response_data(%{content: "x"}) == %{content: "x"}
  end

  test "options without a value are missing" do
    assert Command.options(%{data: %{options: nil}}) == %{}
    assert Command.options(%{data: %{options: [%{name: "a", value: 1}]}}) == %{"a" => 1}
  end
end
