# Tests run with --no-start: no Discord login, no Riot requests.
# Redis tests are tagged :redis and need a disposable Redis (REDIS_HOST/REDIS_PORT).
for app <- [:req, :redix, :hammer], do: {:ok, _} = Application.ensure_all_started(app)

Application.put_env(:tft_tracker, :riot_retry_delay, 1)
Application.put_env(:tft_tracker, :discord_retry_delay, 1)

defmodule TftTracker.FakeHttp do
  @moduledoc "Req adapter answering with a function instead of the network."
  alias TftTracker.Riot.Client

  def use!(fun) do
    # The request limits would otherwise count the requests of all tests together.
    for host <- ["euw1", "europe"],
        window <- [:short, :long],
        do: Hammer.delete_buckets(Client.bucket("https://#{host}.api.riotgames.com", window))

    Application.put_env(:tft_tracker, :fake_http, fun)
    Application.put_env(:tft_tracker, :req_options, adapter: __MODULE__)
    ExUnit.Callbacks.on_exit(fn -> Application.delete_env(:tft_tracker, :req_options) end)
  end

  def run(request), do: {request, Application.fetch_env!(:tft_tracker, :fake_http).(request)}

  def response(status, body \\ %{}, headers \\ []),
    do: Req.Response.new(status: status, body: body, headers: headers)
end

defmodule TftTracker.FakeDiscord do
  @moduledoc """
  Sends every message and edit to the test process. `fail/1` lets the next requests fail.
  """
  def use! do
    Process.register(self(), __MODULE__)
    fail([])
    Application.put_env(:tft_tracker, :discord_api, __MODULE__)
    ExUnit.Callbacks.on_exit(fn -> Application.delete_env(:tft_tracker, :discord_api) end)
  end

  @doc "Errors for the next requests, e.g. `[:timeout, %{status_code: 403}]`."
  def fail(errors), do: Application.put_env(:tft_tracker, :discord_errors, errors)

  def create_message(channel, [{:embeds, [embed]} | extras]) do
    id = System.unique_integer([:positive])
    extras(channel, extras)
    answer({:created, channel, id, embed}, id)
  end

  def edit_message(channel, message, [{:embeds, [embed]} | extras]) do
    extras(channel, extras)
    answer({:edited, channel, message, embed}, message)
  end

  defp extras(channel, extras) do
    Enum.each(extras, fn
      {:files, files} ->
        send(__MODULE__, {:files, channel, Enum.map(files, & &1.name)})

      {:components, components} ->
        Jason.encode!(components)
        [%{components: [button]}] = components
        send(__MODULE__, {:button, channel, button.custom_id})
    end)
  end

  defp answer(event, id) do
    # What Discord gets must be valid JSON.
    event |> elem(3) |> Jason.encode!()

    case Application.get_env(:tft_tracker, :discord_errors) do
      [error | rest] ->
        fail(rest)
        {:error, error}

      [] ->
        send(__MODULE__, event)
        {:ok, %{id: id}}
    end
  end
end

defmodule TftTracker.FakeDdragon do
  @moduledoc "Champion data with one champion, `unit/0`, for `FakeHttp`."
  alias TftTracker.FakeHttp
  alias TftTracker.Riot.Assets

  # A 1x1 PNG.
  @icon Base.decode64!(
          "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGM44OAAAAMEAUGZwmssAAAAAElFTkSuQmCC"
        )

  @doc "A version of its own, so no test sees the data another one cached."
  def use! do
    :persistent_term.erase({TftTracker.Riot.TeamPlanner, 19})
    previous = Assets.version()
    Assets.put_version("test-#{System.unique_integer([:positive])}")
    ExUnit.Callbacks.on_exit(fn -> Assets.put_version(previous) end)
  end

  @doc "A unit as the match API sends it."
  def unit, do: %{"character_id" => "DA_Jax19", "tier" => 2}

  def respond("/lookups/" <> _),
    do: FakeHttp.response(200, %{"units" => [%{"apiName" => "DA_Jax19", "code" => "407"}]})

  def respond("/cdn/" <> path) do
    case Path.basename(path) do
      "tft-champion.json" ->
        champion = %{"id" => "DA_Jax19", "name" => "Jax", "tier" => 1}

        FakeHttp.response(200, %{
          "data" => %{"jax" => Map.put(champion, "image", %{"icon" => "DA_Jax19.png"})}
        })

      "DA_Jax19.png" ->
        FakeHttp.response(200, @icon)
    end
  end
end

defmodule TftTracker.TestStore do
  @moduledoc "Starts the store on an empty database, with one tracked player if wanted."
  alias TftTracker.Store

  @guild 123_456_789_012_345_678
  @channel 555

  def guild, do: @guild

  def start! do
    # The connection of the previous test may still be shutting down.
    wait_until_free(100)
    ExUnit.Callbacks.start_supervised!(Store)
    Redix.command!(TftTracker.Redis, ["FLUSHDB"])
  end

  def player(puuid),
    do: %{puuid: puuid, platform: :euw1, name: "name", tag: "tag", icon_id: 29}

  def track!(puuid) do
    :ok = Store.register(player(puuid), @guild, 111)
    :ok = Store.set_channel(@guild, @channel)
  end

  def keys(pattern), do: Redix.command!(TftTracker.Redis, ["KEYS", pattern])

  defp wait_until_free(tries) do
    if Process.whereis(TftTracker.Redis) && tries > 0 do
      Process.sleep(10)
      wait_until_free(tries - 1)
    end
  end
end

# On Windows "convert" is a disk tool.
imagemagick? = match?({:unix, _}, :os.type()) and System.find_executable("convert") != nil

ExUnit.start(
  capture_log: true,
  exclude:
    if(System.get_env("REDIS_HOST"), do: [], else: [:redis]) ++
      if(imagemagick?, do: [], else: [:imagemagick])
)
