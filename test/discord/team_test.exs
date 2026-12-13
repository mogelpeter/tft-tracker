defmodule TftTracker.Discord.TeamTest do
  # Needs ImageMagick, like the bot image.
  use ExUnit.Case
  @moduletag :imagemagick

  import TftTracker.FakeHttp, only: [response: 1, response: 2]

  alias Nostrum.Struct.Embed
  alias TftTracker.Discord.Team
  alias TftTracker.FakeHttp
  alias TftTracker.Riot.{Assets, GameResult}

  # A 1x1 PNG.
  @icon Base.decode64!(
          "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGM44OAAAAMEAUGZwmssAAAAAElFTkSuQmCC"
        )

  setup do
    # A version of its own, so no test sees the data another one cached.
    version = "test-#{System.unique_integer([:positive])}"
    previous = Assets.version()
    Assets.put_version(version)
    Hammer.delete_buckets("champions:refresh")
    Hammer.delete_buckets("team_planner:refresh")
    :persistent_term.erase({TftTracker.Riot.TeamPlanner, 19})
    on_exit(fn -> Assets.put_version(previous) end)

    test = self()

    FakeHttp.use!(fn req ->
      send(test, {:request, req.url.path})

      case Path.basename(req.url.path) do
        "versions.json" -> response(200, [version])
        "tft-champion.json" -> response(200, champions())
        "DA_19_Ahri.png" -> response(200, @icon)
        "DA_Jax19.png" -> response(200, @icon)
        "TFTSet19_latest_en_us.json" -> response(200, lookup())
        _ -> response(404)
      end
    end)

    :ok
  end

  defp champions do
    %{
      "data" =>
        for {id, name, cost} <- [{"DA_19_Ahri", "Ahri", 4}, {"DA_Jax19", "Jax", 1}], into: %{} do
          {"path/#{id}",
           %{"id" => id, "name" => name, "tier" => cost, "image" => %{"icon" => "#{id}.png"}}}
        end
    }
  end

  defp lookup do
    %{
      "units" => [
        %{"apiName" => "DA_19_Ahri", "code" => "3e9"},
        %{"apiName" => "DA_Jax19", "code" => "407"}
      ]
    }
  end

  defp attach(units), do: Team.attach(%Embed{}, %GameResult{units: units, set_number: 19})

  defp button(extras), do: hd(hd(extras[:components]).components).custom_id
  defp unit(id, stars), do: %{id: id, stars: stars}

  test "the team is attached as a picture" do
    {embed, extras} = attach([unit("DA_Jax19", 3), unit("DA_19_Ahri", 2)])
    [file] = extras[:files]

    assert embed.image.url == "attachment://team.png"
    assert file.name == "team.png"
    assert <<0x89, "PNG", _::binary-size(12), width::32, height::32, _::binary>> = file.body
    assert width == 8 * 128 + 7 * 8
    assert height == 164
    # By cost, not by stars.
    assert [%{name: "Team", value: "Ahri, Jax"}] = embed.fields
  end

  test "more than eight units need a second row" do
    {_, extras} = attach(for _ <- 1..9, do: unit("DA_Jax19", 1))
    [%{body: <<_::binary-size(16), width::32, height::32, _::binary>>}] = extras[:files]

    assert {width, height} == {8 * 128 + 7 * 8, 2 * 164 + 8}
  end

  test "the button carries the Team Planner code, without copies of a champion" do
    {_, extras} = attach([unit("DA_Jax19", 1), unit("DA_19_Ahri", 2), unit("DA_Jax19", 2)])

    assert button(extras) == "comp:023e9407" <> String.duplicate("000", 8) <> "TFTSet19"
  end

  test "champion data and icons are fetched once" do
    attach([unit("DA_Jax19", 1)])
    attach([unit("DA_Jax19", 2)])

    assert_received {:request, "/cdn/" <> _}
    assert_received {:request, "/lookups/" <> _}
    assert_received {:request, "/cdn/" <> _}
    refute_received {:request, _}
  end

  test "a unit unknown to the champion data is named after its id" do
    {embed, _} = attach([unit("DA_Jax19", 1), unit("DA_NewGuy20", 2)])

    assert [%{name: "Team", value: "Jax, NewGuy"}] = embed.fields
  end

  test "without any icon the team is listed in text" do
    FakeHttp.use!(fn _ -> response(503) end)

    {embed, []} = attach([unit("DA_Seraphine19_Indie", 3)])

    assert embed.image == nil
    assert [%{name: "Team", value: "Seraphine"}] = embed.fields
  end

  test "a result without units stays as it is" do
    assert attach([]) == {%Embed{}, []}
    assert attach(nil) == {%Embed{}, []}
  end
end
