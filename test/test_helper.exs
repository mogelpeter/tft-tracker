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

  def create_message(channel, embeds: [embed]) do
    id = System.unique_integer([:positive])
    answer({:created, channel, id, embed}, id)
  end

  def edit_message(channel, message, embeds: [embed]),
    do: answer({:edited, channel, message, embed}, message)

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

ExUnit.start(
  capture_log: true,
  exclude: if(System.get_env("REDIS_HOST"), do: [], else: [:redis])
)
