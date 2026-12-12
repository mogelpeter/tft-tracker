# Tests run with --no-start: no Discord login, no Riot requests.
# Redis tests are tagged :redis and need a disposable Redis (REDIS_HOST/REDIS_PORT).
for app <- [:req, :redix, :hammer], do: {:ok, _} = Application.ensure_all_started(app)

defmodule Tft_tracker.FakeHttp do
  @moduledoc "Req adapter answering with a function instead of the network."
  def use!(fun) do
    # The rate limiter would otherwise count the requests of all tests together.
    for host <- ["euw1", "europe"],
        do: Hammer.delete_buckets("riot_api:#{:erlang.phash2("https://#{host}.api.riotgames.com")}")

    Application.put_env(:tft_tracker, :fake_http, fun)
    Application.put_env(:tft_tracker, :req_options, adapter: __MODULE__)
  end

  def run(request), do: {request, Application.fetch_env!(:tft_tracker, :fake_http).(request)}
end

defmodule Tft_tracker.TestRedis do
  @moduledoc "Starts the Redis worker on an empty database."
  def start!() do
    # The connection of the previous test may still be shutting down.
    wait_until_free(100)
    ExUnit.Callbacks.start_supervised!(Tft_tracker.RedisWorker)
    Redix.command!(:redix, ["FLUSHDB"])
  end

  defp wait_until_free(tries) do
    if Process.whereis(:redix) && tries > 0 do
      Process.sleep(10)
      wait_until_free(tries - 1)
    end
  end
end

ExUnit.start(exclude: if(System.get_env("REDIS_HOST"), do: [], else: [:redis]))
