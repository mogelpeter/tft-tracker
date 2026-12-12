defmodule Tft_tracker.HttpClientTest do
  use ExUnit.Case

  alias Tft_tracker.{CircuitBreaker, HttpClient, SummonerVerifier}

  setup do
    start_supervised!({Tft_tracker.Monitoring.MetricsCollector, []})
    start_supervised!({CircuitBreaker, [name: CircuitBreaker]})
    on_exit(fn -> Application.delete_env(:tft_tracker, :req_options) end)
    :ok
  end

  # Replaces the network with a function returning the response for a request.
  defp stub(fun), do: Tft_tracker.FakeHttp.use!(fun)

  defp response(status, body \\ %{}, headers \\ []),
    do: Req.Response.new(status: status, body: body, headers: headers)

  test "a 429 with Retry-After is retried" do
    counter = :counters.new(1, [])

    stub(fn _req ->
      :counters.add(counter, 1, 1)

      if :counters.get(counter, 1) == 1,
        do: response(429, %{}, [{"retry-after", "0"}]),
        else: response(200, %{"puuid" => "abc"})
    end)

    assert HttpClient.get_riot_account_from_id("name", "tag") == {:ok, "abc"}
  end

  test "Riot ID parts cannot change the request path" do
    test_pid = self()

    stub(fn req ->
      send(test_pid, {:path, req.url.path})
      response(404)
    end)

    assert HttpClient.get_riot_account_from_id("a/b?c", "EUW#1") == :not_exist
    assert_received {:path, "/riot/account/v1/accounts/by-riot-id/a%2Fb%3Fc/EUW%231"}
  end

  test "an API failure is not reported as 'not in game'" do
    stub(fn _req -> response(403) end)
    assert {:error, _} = HttpClient.get_current_game_infos("puuid", :euw1)

    stub(fn _req -> response(404) end)
    assert HttpClient.get_current_game_infos("puuid", :euw1) == :not_in_game
  end

  test "the current set is read from the newest match" do
    stub(fn req ->
      case req.url.path do
        "/tft/match/v1/matches/by-puuid/puuid/ids" -> response(200, ["EUW1_1"])
        "/tft/match/v1/matches/EUW1_1" -> response(200, %{"info" => %{"tft_set_number" => 19}})
        _ -> response(403)
      end
    end)

    assert HttpClient.get_recent_match_set("puuid", :euw1) == {:ok, 19}
  end

  test "an API failure during verification is returned to the command" do
    stub(fn _req -> response(403) end)
    assert {:error, _} = SummonerVerifier.verify_from_riot_name("name", "tag", :euw1)
  end
end
