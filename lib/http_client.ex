defmodule Tft_tracker.HttpClient do
  alias Tft_tracker.Types.Platforms
  alias Tft_tracker.Types.Regions
  alias Req.Response

  require Logger
  use Retry

  @api_timeout 15000  # 15 seconds timeout for API requests
  @connect_timeout 5000  # 5 seconds for connection
  @rate_limit_bucket "riot_api"
  @rate_limit_scale 1000  # 1 second
  @rate_limit_limit 20   # 20 requests per second (conservative limit)

  # Riot API specific rate limit headers
  @retry_delay_ms 1000
  @max_retries 3

  # Helper function to make API requests with rate limiting and retry logic
  defp make_api_request(req, url, options \\ []) do
    alias Tft_tracker.Monitoring.MetricsCollector

    bucket_key = "#{@rate_limit_bucket}:#{:erlang.phash2(req.options.base_url)}"

    case Hammer.check_rate(bucket_key, @rate_limit_scale, @rate_limit_limit) do
      {:allow, _count} ->
        # Use circuit breaker to protect against cascading failures
        start_time = System.monotonic_time(:millisecond)

        result =
          Tft_tracker.CircuitBreaker.call(fn -> request_with_retry(req, url, options) end)

        if result == {:error, :circuit_open} do
          Logger.warning("Circuit breaker is open, rejecting request")
        end

        # Record metrics
        end_time = System.monotonic_time(:millisecond)
        duration = end_time - start_time
        status = case result do
          {:ok, _} -> :success
          {:error, _} -> :error
        end
        MetricsCollector.record_api_call(:riot_api, url, duration, status)

        result

      {:deny, _limit} ->
        Logger.warning("Rate limit exceeded for bucket #{bucket_key}")
        {:error, :rate_limit_exceeded}
    end
  end

  defp request_with_retry(req, url, options) do
    retry with: exponential_backoff() |> randomize |> cap(@retry_delay_ms * 8) |> Stream.take(@max_retries) do
      case Req.get(req, [{:url, url} | options]) do
        {:ok, %Response{status: 429} = response} ->
          retry_after = get_retry_after_header(response)
          Logger.warning("Rate limited by Riot API, retrying after #{retry_after}ms")
          Process.sleep(retry_after)
          {:error, :rate_limited}

        {:ok, %Response{status: status}} when status in [500, 502, 503, 504] ->
          Logger.warning("API server error #{status}, retrying...")
          {:error, :server_error}

        {:ok, %Response{} = response} ->
          {:ok, response}

        {:error, %Req.TransportError{} = error} ->
          Logger.warning("Transport error: #{inspect(error)}, retrying...")
          {:error, :transport_error}

        {:error, reason} ->
          Logger.error("API request failed: #{inspect(reason)}")
          {:error, reason}
      end
    after
      result -> result
    else
      error ->
        Logger.error("All retry attempts failed: #{inspect(error)}")
        {:error, :max_retries_exceeded}
    end
  end

  defp get_retry_after_header(%Response{} = response) do
    case Response.get_header(response, "retry-after") do
      [value | _] ->
        case Integer.parse(value) do
          {seconds, _} -> seconds * 1000  # Convert to milliseconds
          _ -> @retry_delay_ms
        end
      _ -> @retry_delay_ms
    end
  end

  defp create_request_client(base_url) do
    Req.new(
      base_url: base_url,
      headers: %{"X-Riot-Token" => get_api_key()},
      connect_options: [timeout: @connect_timeout],
      receive_timeout: @api_timeout,
      retry: false  # We handle retries manually
    )
    # Lets tests replace the network.
    |> Req.merge(Application.get_env(:tft_tracker, :req_options, []))
  end

  @spec get_riot_account_from_id(String.t(), String.t()) :: {:ok, String.t()} | :not_exist | {:error, String.t()}
  def get_riot_account_from_id(gameName, tagLine) do
    encoded_game_name = URI.encode(gameName, &URI.char_unreserved?/1)
    encoded_tag_line = URI.encode(tagLine, &URI.char_unreserved?/1)
    url = "/riot/account/v1/accounts/by-riot-id/#{encoded_game_name}/#{encoded_tag_line}"

    req = create_request_client(Regions.endpoint(:europe))

    case make_api_request(req, url) do
      {:ok, %Response{status: status, body: body}} when status in 200..299 ->
        case body["puuid"] do
          nil -> {:error, "Invalid response: missing puuid"}
          puuid when is_binary(puuid) -> {:ok, puuid}
          _ -> {:error, "Invalid response: puuid is not a string"}
        end

      {:ok, %Response{status: 404}} ->
        :not_exist

      {:ok, %Response{status: status, body: body}} ->
        Logger.error("Riot API error #{status}: #{inspect(body)}")
        {:error, "Riot API error #{status}"}

      {:error, :rate_limit_exceeded} ->
        {:error, "Rate limit exceeded, please try again later"}

      {:error, :circuit_open} ->
        {:error, "Service temporarily unavailable, please try again later"}

      {:error, reason} ->
        Logger.error("Failed to get riot account: #{inspect(reason)}")
        {:error, "API request failed"}
    end
  end

  @spec get_gametag_from_puuid(String.t()) :: %{game_name: String.t(), tag_line: String.t()} | :not_found | {:error, String.t()}
  def get_gametag_from_puuid(puuid) do
    url = "/riot/account/v1/accounts/by-puuid/#{puuid}"
    req = create_request_client(Regions.endpoint(:europe))

    case make_api_request(req, url) do
      {:ok, %Response{status: status, body: body}} when status in 200..299 ->
        case {body["gameName"], body["tagLine"]} do
          {game_name, tag_line} when is_binary(game_name) and is_binary(tag_line) ->
            %{game_name: game_name, tag_line: tag_line}
          _ ->
            Logger.error("Invalid gametag response: #{inspect(body)}")
            {:error, "Invalid response format"}
        end

      {:ok, %Response{status: 404}} ->
        :not_found

      {:ok, %Response{status: status, body: body}} ->
        Logger.error("Riot API error #{status}: #{inspect(body)}")
        :not_found

      {:error, reason} ->
        Logger.error("Failed to get gametag: #{inspect(reason)}")
        :not_found
    end
  end

  @spec get_summoner_from_puuid(String.t(), Platforms.t()) :: :not_exist | {:error, String.t()} | {:ok, map()}
  def get_summoner_from_puuid(puuid, platform) do
    url = "/tft/summoner/v1/summoners/by-puuid/#{puuid}"
    req = create_request_client(Platforms.endpoint(platform))

    case make_api_request(req, url) do
      {:ok, %Response{status: status, body: body}} when status in 200..299 ->
        if is_map(body) and Map.has_key?(body, "puuid") and Map.has_key?(body, "profileIconId") do
          {:ok, body}
        else
          Logger.error("Invalid summoner response: #{inspect(body)}")
          {:error, "Invalid response format"}
        end

      {:ok, %Response{status: 404}} ->
        :not_exist

      {:ok, %Response{status: status, body: body}} ->
        Logger.error("Riot API error #{status}: #{inspect(body)}")
        {:error, "Riot API error #{status}"}

      {:error, :rate_limit_exceeded} ->
        {:error, "Rate limit exceeded, please try again later"}

      {:error, reason} ->
        Logger.error("Failed to get summoner: #{inspect(reason)}")
        {:error, "API request failed"}
    end
  end

  @spec get_summoner_rank(String.t(), Platforms.t(), integer() | nil) :: {:ok, map()} | :not_ranked | {:error, String.t()}
  def get_summoner_rank(puuid, platform, queue_id \\ nil) do
    url = "/tft/league/v1/by-puuid/#{puuid}"
    req = create_request_client(Platforms.endpoint(platform))

    case make_api_request(req, url) do
      {:ok, %Response{status: status, body: body}} when status in 200..299 ->
        case body do
          [] ->
            :not_ranked
          entries when is_list(entries) ->
            queue_type = get_queue_type_for_queue_id(queue_id)

            rank_entry = cond do
              queue_type != nil ->
                Enum.find(entries, &(is_map(&1) and &1["queueType"] == queue_type))
              true ->
                Enum.find(entries, &(is_map(&1) and &1["queueType"] == "RANKED_TFT")) || List.first(entries)
            end

            if rank_entry && is_map(rank_entry) do
              {:ok, rank_entry}
            else
              :not_ranked
            end
          _ ->
            Logger.error("Invalid rank response format: #{inspect(body)}")
            {:error, "Invalid response format"}
        end

      {:ok, %Response{status: 404}} ->
        :not_ranked

      {:ok, %Response{status: status, body: body}} ->
        Logger.error("Riot API error #{status}: #{inspect(body)}")
        {:error, "Riot API error #{status}"}

      {:error, :rate_limit_exceeded} ->
        {:error, "Rate limit exceeded, please try again later"}

      {:error, reason} ->
        Logger.error("Failed to get summoner rank: #{inspect(reason)}")
        {:error, "API request failed"}
    end
  end
  
  # Helper function to get the correct queue type for the API
  defp get_queue_type_for_queue_id(queue_id) do
    case queue_id do
      1100 -> "RANKED_TFT"
      1160 -> "RANKED_TFT_DOUBLE_UP"
      _ -> nil
    end
  end

  @spec get_current_game_infos(String.t(), Platforms.t()) :: map() | :not_in_game | {:error, term()}
  def get_current_game_infos(puuid, platform) do
    url = "/lol/spectator/tft/v5/active-games/by-puuid/#{puuid}"
    req = create_request_client(Platforms.endpoint(platform))

    # Only a 404 means "not in game". Failures are returned as errors, otherwise an
    # outage would look like the end of a game.
    case make_api_request(req, url) do
      {:ok, %Response{status: status, body: body}} when status in 200..299 ->
        if is_map(body) and body["gameId"] && body["participants"] do
          Logger.debug("Found active game for #{puuid} on #{platform}")
          body
        else
          Logger.error("Invalid game info response: #{inspect(body)}")
          {:error, :invalid_response}
        end

      {:ok, %Response{status: 404}} ->
        Logger.debug("No active game found for #{puuid} on #{platform}")
        :not_in_game

      {:ok, %Response{status: status, body: body}} ->
        Logger.error("Riot API error #{status}: #{inspect(body)}")
        {:error, {:status, status}}

      {:error, reason} ->
        Logger.warning("Failed to get current game info: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @spec get_match_result(String.t(), Platforms.t()) :: map() | :not_found | {:error, String.t()}
  def get_match_result(match_id, platform) do
    region = Platforms.region(platform)
    endpoint = Regions.endpoint(region)
    url = "/tft/match/v1/matches/#{match_id}"
    req = create_request_client(endpoint)

    case make_api_request(req, url) do
      {:ok, %Response{status: status, body: body}} when status in 200..299 ->
        if is_map(body) and body["metadata"] && body["info"] do
          body
        else
          Logger.error("Invalid match result response: #{inspect(body)}")
          {:error, "Invalid response format"}
        end

      {:ok, %Response{status: 404}} ->
        :not_found

      {:ok, %Response{status: status, body: body}} ->
        Logger.error("Riot API error #{status}: #{inspect(body)}")
        :not_found

      {:error, :rate_limit_exceeded} ->
        {:error, "Rate limit exceeded, please try again later"}

      {:error, reason} ->
        Logger.error("Failed to get match result: #{inspect(reason)}")
        :not_found
    end
  end

  @doc "Ids of the latest matches, newest first."
  @spec get_match_ids(String.t(), Platforms.t()) :: {:ok, [String.t()]} | {:error, term()}
  def get_match_ids(puuid, platform) do
    req = create_request_client(Regions.endpoint(Platforms.region(platform)))

    case make_api_request(req, "/tft/match/v1/matches/by-puuid/#{puuid}/ids?count=5") do
      {:ok, %Response{status: status, body: ids}} when status in 200..299 and is_list(ids) ->
        {:ok, ids}

      {:ok, %Response{status: status}} ->
        {:error, {:status, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @spec get_recent_match_set(String.t(), Platforms.t()) :: {:ok, integer()} | {:error, String.t()}
  def get_recent_match_set(puuid, platform) do
    region = Platforms.region(platform)
    endpoint = Regions.endpoint(region)
    req = create_request_client(endpoint)

    with {:ok, %Response{status: ls, body: [match_id | _]}} when ls in 200..299 <-
           make_api_request(req, "/tft/match/v1/matches/by-puuid/#{puuid}/ids?count=1"),
         {:ok, %Response{status: ms, body: body}} when ms in 200..299 <-
           make_api_request(req, "/tft/match/v1/matches/#{match_id}") do
      case get_in(body, ["info", "tft_set_number"]) do
        nil -> {:error, "no tft_set_number in match data"}
        set -> {:ok, set}
      end
    else
      _ -> {:error, "could not fetch match for set detection"}
    end
  end

  @spec get_latest_ddragon_version() :: {:ok, String.t()} | {:error, String.t()}
  def get_latest_ddragon_version() do
    case Req.get("https://ddragon.leagueoflegends.com/api/versions.json", receive_timeout: 10_000) do
      {:ok, %{status: status, body: [latest | _]}} when status in 200..299 ->
        {:ok, latest}
      _ ->
        {:error, "could not fetch ddragon versions"}
    end
  end

  defp get_api_key() do
    Application.get_env(:tft_tracker, :api_key)
  end
end
