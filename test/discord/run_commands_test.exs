defmodule TftTracker.Discord.RunCommandsTest do
  @moduledoc "Runs the slash commands as members with different permissions."
  use ExUnit.Case
  @moduletag :redis

  import TftTracker.FakeHttp, only: [response: 1, response: 2]

  alias Nostrum.Cache.GuildCache
  alias Nostrum.Struct.Guild.Member
  alias TftTracker.Discord.Commands
  alias TftTracker.Riot.CircuitBreaker
  alias TftTracker.Tracking
  alias TftTracker.{FakeDiscord, FakeHttp, Store, TestStore}

  @guild TestStore.guild()
  # The bot owner of the test config.
  @bot_owner 1
  @server_owner 10
  @admin 11
  @member 12
  @other 13
  @admin_role 500

  setup do
    FakeDiscord.use!()
    TestStore.start!()
    start_supervised!(Nostrum.Cache.CacheSupervisor)
    start_supervised!(CircuitBreaker)
    start_supervised!({Registry, keys: :unique, name: TftTracker.Registry})
    start_supervised!(Tracking.supervisor_spec())

    GuildCache.create(%{
      id: @guild,
      owner_id: @server_owner,
      roles: [%{id: @guild, permissions: 0}, %{id: @admin_role, permissions: 8}],
      channels: [],
      emojis: [],
      members: []
    })

    FakeHttp.use!(fn req -> riot(req.url.path) end)
    :ok
  end

  defp riot("/riot/account/v1/accounts/by-riot-id/nobody/" <> _), do: response(404)

  defp riot("/riot/account/v1/accounts/by-riot-id/" <> rest) do
    [name, tag] = String.split(rest, "/")
    response(200, %{"puuid" => "puuid-#{name}", "gameName" => name, "tagLine" => tag})
  end

  defp riot("/tft/summoner/v1/summoners/by-puuid/" <> _),
    do: response(200, %{"profileIconId" => 5})

  defp riot("/tft/league/v1/by-puuid/" <> _), do: response(200, [])
  defp riot(_), do: response(404)

  defp interaction(user, options) do
    %{
      user: %{id: user},
      guild_id: @guild,
      member: %Member{roles: if(user == @admin, do: [@admin_role], else: [])},
      data: %{
        options: Enum.map(options, fn {name, value} -> %{name: "#{name}", value: value} end)
      }
    }
  end

  # The final answer, also of commands that answer in two steps.
  defp run(command, user, options \\ []) do
    case command.run(interaction(user, options)) do
      {:later, first, fun} ->
        assert [%{}] = first.embeds
        fun.()

      answer ->
        answer
    end
  end

  defp title(%{embeds: [embed]}) do
    Jason.encode!(embed)
    embed.title
  end

  defp track(user, name),
    do: title(run(Commands.Track, user, game_name: name, tag_line: "EUW", platform: "euw1"))

  test "/track: members get one player, server admins more" do
    assert track(@member, "nobody") == "Player not found"
    assert track(@member, "a") == "Player tracking started"
    assert track(@member, "b") == "Tracking failed"
    assert track(@other, "a") == "Tracking failed"
    assert track(@admin, "b") == "Player tracking started"
    assert track(@admin, "c") == "Player tracking started"
    assert track(@server_owner, "d") == "Player tracking started"
    assert Store.user_players(@member, @guild) == ["puuid-a"]
  end

  test "/untrack: own players for members, all for server admins" do
    track(@member, "a")
    track(@admin, "b")

    names = fn user ->
      for choice <- Commands.Untrack.autocomplete(interaction(user, summoner: "")),
          do: choice.name
    end

    assert names.(@member) == ["a#EUW (EUW)"]
    assert length(names.(@admin)) == 2

    assert title(run(Commands.Untrack, @member, summoner: "puuid-b")) == "Not removed"
    assert title(run(Commands.Untrack, @member, summoner: "typed by hand")) == "Not removed"
    assert title(run(Commands.Untrack, @member)) == "Player untracked"
    assert title(run(Commands.Untrack, @member)) == "No tracked players"
    assert title(run(Commands.Untrack, @admin, summoner: "puuid-b")) == "Player untracked"
    assert Store.players() == []
  end

  test "/link: only bot admins, and they may move a player" do
    track(@member, "a")
    options = [name: "a", tag: "EUW", region: "euw1", user: @other]

    assert title(run(Commands.Link, @admin, options)) == "🚫 Access denied"
    assert title(run(Commands.Addadmin, @admin, user: @admin)) == "🚫 Access denied"
    assert title(run(Commands.Addadmin, @bot_owner, user: @admin)) == "✅ Admin added"
    assert title(run(Commands.Link, @admin, options)) == "✅ Player linked"
    assert Store.owner("puuid-a", @guild) == "#{@other}"
    assert title(run(Commands.Removeadmin, @bot_owner, user: @admin)) == "✅ Admin removed"
  end

  test "/set_channel: saved only if the bot can post there" do
    assert title(run(Commands.SetChannel, @member, channel: 777)) == "🚫 Access denied"

    FakeDiscord.fail([%{status_code: 403}])
    assert title(run(Commands.SetChannel, @admin, channel: 777)) == "Channel not set"
    assert Store.channel(@guild) == nil

    assert title(run(Commands.SetChannel, @admin, channel: 777)) == "Alert channel set"
    assert_received {:created, 777, _, _}
    assert Store.channel(@guild) == 777
  end

  test "/trackedlist, /profile and /export" do
    track(@member, "a")

    assert title(run(Commands.Trackedlist, @member)) == "🚫 Access denied"
    assert %{embeds: [list]} = run(Commands.Trackedlist, @admin)
    assert list.description =~ "<@#{@member}>:\n• **a#EUW (EUW)**"

    options = [name: "a", tag: "EUW", region: "euw1", queue_type: "both"]
    assert %{embeds: [profile]} = run(Commands.Profile, @member, options)
    assert profile.title == "a#EUW"
    assert length(profile.fields) == 2

    assert %{files: [%{body: json}]} = run(Commands.Export, @bot_owner)
    assert json =~ "puuid-a"
    refute Map.has_key?(run(Commands.Export, @admin), :files)
  end
end
