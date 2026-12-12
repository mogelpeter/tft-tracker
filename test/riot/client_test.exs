defmodule TftTracker.Riot.ClientTest do
  use ExUnit.Case

  import TftTracker.FakeHttp, only: [response: 1, response: 2, response: 3]

  alias TftTracker.FakeHttp
  alias TftTracker.Riot.{CircuitBreaker, Client}
  alias TftTracker.Tracking

  setup do
    start_supervised!(CircuitBreaker)
    :ok
  end

  # Answers with the responses in order, the last one repeats.
  defp sequence(responses) do
    counter = :counters.new(1, [])

    FakeHttp.use!(fn _ ->
      :counters.add(counter, 1, 1)
      Enum.at(responses, min(:counters.get(counter, 1), length(responses)) - 1)
    end)

    counter
  end

  test "a 429 with a short Retry-After is retried" do
    sequence([response(429, %{}, [{"retry-after", "0"}]), response(200, %{"puuid" => "abc"})])
    assert Client.account("name", "tag") == {:ok, %{puuid: "abc", name: "name", tag: "tag"}}
  end

  test "a long Retry-After is not waited for" do
    counter = sequence([response(429, %{}, [{"retry-after", "100"}])])
    assert Client.account("name", "tag") == {:error, :rate_limited}
    assert :counters.get(counter, 1) == 1
  end

  test "a server error is retried, then reported" do
    sequence([response(503), response(200, ["EUW1_1"])])
    assert Client.match_ids("p", :euw1, 5) == {:ok, ["EUW1_1"]}

    counter = sequence([response(503)])
    assert Client.match_ids("p", :euw1, 5) == {:error, {:status, 503}}
    assert :counters.get(counter, 1) == 3
  end

  test "Riot ID parts cannot change the request path" do
    test_pid = self()

    FakeHttp.use!(fn req ->
      send(test_pid, {:path, req.url.path})
      response(404)
    end)

    assert Client.account("a/b?c", "EUW#1") == :not_found
    assert_received {:path, "/riot/account/v1/accounts/by-riot-id/a%2Fb%3Fc/EUW%231"}
  end

  test "only a 404 means not found" do
    requests = [
      &Client.live_game("p", &1),
      &Client.match("EUW1_1", &1),
      &Client.icon_id("p", &1),
      fn _ -> Client.riot_id("p") end
    ]

    for request <- requests do
      FakeHttp.use!(fn _ -> response(403) end)
      assert request.(:euw1) == {:error, {:status, 403}}

      FakeHttp.use!(fn _ -> response(404) end)
      assert request.(:euw1) == :not_found
    end
  end

  test "ranks of both queues come from one request" do
    solo = %{"queueType" => "RANKED_TFT", "tier" => "GOLD"}
    double_up = %{"queueType" => "RANKED_TFT_DOUBLE_UP", "tier" => "IRON"}
    turbo = %{"queueType" => "RANKED_TFT_TURBO"}

    FakeHttp.use!(fn _ -> response(200, [solo, turbo, double_up]) end)
    assert Client.ranks("p", :euw1) == {:ok, %{1100 => solo, 1160 => double_up}}

    FakeHttp.use!(fn _ -> response(200, []) end)
    assert Client.ranks("p", :euw1) == {:ok, %{}}
  end

  test "the two-minute limit of Riot is not exceeded" do
    FakeHttp.use!(fn _ -> response(200, []) end)

    # Uses the limit up without the requests.
    bucket = Client.bucket("https://euw1.api.riotgames.com", :long)
    for _ <- 1..90, do: Hammer.check_rate(bucket, 120_000, 90)

    assert Client.ranks("p", :euw1) == {:error, :rate_limited}
    assert Client.match_ids("p", :euw1, 5) == {:ok, []}
  end

  test "an API failure while looking up a player is returned to the command" do
    FakeHttp.use!(fn _ -> response(403) end)
    assert Tracking.find_player("name", "tag", :euw1) == {:error, {:status, 403}}
  end
end
