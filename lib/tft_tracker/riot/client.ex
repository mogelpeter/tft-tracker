defmodule TftTracker.Riot.Client do
  @moduledoc """
  Requests to the Riot API.

  Every function returns `{:ok, value}`, `:not_found` or `{:error, reason}`. Only a 404 is
  "not found"; an outage or a bad key is always an error, so callers never mistake one for
  the other.
  """

  alias TftTracker.Riot.{CircuitBreaker, LiveGame, Platform, Queue}
  require Logger

  @type result(value) :: {:ok, value} | :not_found | {:error, term()}

  # Riot allows 20 requests/s and 100 per 2 minutes for each host. The long limit keeps a
  # reserve because Riot's window does not start at the same time as ours.
  @second {1_000, 20}
  @two_minutes {120_000, 90}
  @slot_wait 250
  @slot_tries 12

  @attempts 3
  @retry_delay 500
  # Longer waits are left to the next round of the worker.
  @max_retry_after 10

  # account-v1 answers for all players on every regional host.
  @account_url "https://europe.api.riotgames.com"

  @doc "The account of a Riot ID, with the spelling Riot uses."
  @spec account(String.t(), String.t()) ::
          result(%{puuid: String.t(), name: String.t(), tag: String.t()})
  def account(name, tag) do
    path = "/riot/account/v1/accounts/by-riot-id/#{encode(name)}/#{encode(tag)}"

    get(@account_url, path, fn
      %{"puuid" => puuid} = body when is_binary(puuid) ->
        {:ok, %{puuid: puuid, name: body["gameName"] || name, tag: body["tagLine"] || tag}}

      _ ->
        :invalid
    end)
  end

  @spec riot_id(String.t()) :: result(%{name: String.t(), tag: String.t()})
  def riot_id(puuid) do
    get(@account_url, "/riot/account/v1/accounts/by-puuid/#{puuid}", fn
      %{"gameName" => name, "tagLine" => tag} when is_binary(name) and is_binary(tag) ->
        {:ok, %{name: name, tag: tag}}

      _ ->
        :invalid
    end)
  end

  @spec icon_id(String.t(), Platform.t()) :: result(integer())
  def icon_id(puuid, platform) do
    get(Platform.url(platform), "/tft/summoner/v1/summoners/by-puuid/#{puuid}", fn
      %{"profileIconId" => icon_id} -> {:ok, icon_id}
      _ -> :invalid
    end)
  end

  @doc "League entries by queue id. A queue without an entry is missing: the player is unranked."
  @spec ranks(String.t(), Platform.t()) ::
          {:ok, %{Queue.id() => map()}} | {:error, term()}
  def ranks(puuid, platform) do
    path = "/tft/league/v1/by-puuid/#{puuid}"

    with :not_found <-
           get(Platform.url(platform), path, fn
             entries when is_list(entries) ->
               {:ok,
                for(
                  %{"queueType" => type} = entry <- entries,
                  queue = Queue.from_league(type),
                  into: %{},
                  do: {queue, entry}
                )}

             _ ->
               :invalid
           end),
         do: {:ok, %{}}
  end

  @doc "The running game; `:not_found` if the player is not in one."
  @spec live_game(String.t(), Platform.t()) :: result(LiveGame.t())
  def live_game(puuid, platform) do
    get(Platform.url(platform), "/lol/spectator/tft/v5/active-games/by-puuid/#{puuid}", fn
      %{"gameId" => _, "participants" => players} = body when is_list(players) ->
        {:ok, LiveGame.parse(body, puuid)}

      _ ->
        :invalid
    end)
  end

  @doc "A finished match as Riot sends it, see `GameResult.parse/3`."
  @spec match(String.t(), Platform.t()) :: result(map())
  def match(match_id, platform) do
    get(Platform.region_url(platform), "/tft/match/v1/matches/#{match_id}", fn
      %{"info" => %{"participants" => players}} = body when is_list(players) -> {:ok, body}
      _ -> :invalid
    end)
  end

  @doc "Ids of the latest matches, newest first."
  @spec match_ids(String.t(), Platform.t(), pos_integer()) :: result([String.t()])
  def match_ids(puuid, platform, count) do
    get(
      Platform.region_url(platform),
      "/tft/match/v1/matches/by-puuid/#{puuid}/ids?count=#{count}",
      fn
        ids when is_list(ids) -> {:ok, ids}
        _ -> :invalid
      end
    )
  end

  @doc "Version of the static game data, used in image URLs."
  @spec ddragon_version() :: {:ok, String.t()} | {:error, term()}
  def ddragon_version do
    case static("https://ddragon.leagueoflegends.com/api/versions.json") do
      {:ok, %{status: 200, body: [latest | _]}} -> {:ok, latest}
      other -> {:error, other}
    end
  end

  @doc "Static game data: public, without API key or request limit."
  @spec static(String.t(), keyword()) :: {:ok, Req.Response.t()} | {:error, Exception.t()}
  def static(url, options \\ []) do
    [url: url, receive_timeout: 15_000]
    |> Keyword.merge(options)
    |> Req.new()
    |> Req.merge(Application.get_env(:tft_tracker, :req_options, []))
    |> Req.get()
  end

  @doc "An error reason in words, for Discord."
  @spec describe_error(term()) :: String.t()
  def describe_error({:status, status}) when status in [401, 403],
    do: "Riot rejected the bot's API key. Please tell the bot owner."

  def describe_error(reason) when reason in [:rate_limited, :circuit_open],
    do: "Too many requests or a Riot outage right now. Please try again in a few minutes."

  def describe_error(_), do: "The Riot API did not answer. Please try again later."

  # -- Requests

  defp get(base_url, path, parse) do
    with :ok <- wait_for_slot(base_url),
         {:ok, response} <- CircuitBreaker.call(base_url, fn -> attempt(base_url, path, 1) end) do
      case response do
        %{status: status, body: body} when status in 200..299 ->
          with :invalid <- parse.(body) do
            Logger.error("Unexpected answer from #{path}: #{inspect(body, limit: 10)}")
            {:error, :invalid_response}
          end

        %{status: 404} ->
          :not_found

        %{status: status} ->
          Logger.error("Riot API status #{status} for #{path}")
          {:error, {:status, status}}
      end
    end
  end

  defp attempt(base_url, path, attempt) do
    outcome =
      case Req.get(client(base_url), url: path) do
        {:ok, %{status: 429} = response} -> {:retry, :rate_limited, retry_after(response)}
        {:ok, %{status: status}} when status >= 500 -> {:retry, {:status, status}, nil}
        {:ok, response} -> {:ok, response}
        {:error, error} -> {:retry, error, nil}
      end

    case outcome do
      {:ok, response} ->
        {:ok, response}

      {:retry, reason, seconds}
      when attempt < @attempts and (seconds == nil or seconds <= @max_retry_after) ->
        Logger.debug("Retrying #{path}: #{inspect(reason)}")
        Process.sleep(if seconds, do: seconds * 1000, else: retry_delay() * attempt)
        attempt(base_url, path, attempt + 1)

      {:retry, reason, _} ->
        Logger.warning("Request #{path} failed: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp retry_after(response) do
    with [value | _] <- Req.Response.get_header(response, "retry-after"),
         {seconds, _} <- Integer.parse(value) do
      seconds
    else
      _ -> nil
    end
  end

  # Many players polling at once only have to wait a moment; a used up two-minute limit is
  # reported instead, the workers come back on their own.
  defp wait_for_slot(base_url) do
    {scale, limit} = @two_minutes

    case Hammer.check_rate(bucket(base_url, :long), scale, limit) do
      {:allow, _} ->
        wait_for_second(base_url, @slot_tries)

      _ ->
        Logger.warning("Request limit for #{base_url} used up, skipping")
        {:error, :rate_limited}
    end
  end

  defp wait_for_second(_base_url, 0), do: {:error, :rate_limited}

  defp wait_for_second(base_url, tries) do
    {scale, limit} = @second

    case Hammer.check_rate(bucket(base_url, :short), scale, limit) do
      {:allow, _} ->
        :ok

      _ ->
        Process.sleep(@slot_wait)
        wait_for_second(base_url, tries - 1)
    end
  end

  @doc false
  def bucket(base_url, window), do: "riot:#{window}:#{base_url}"

  defp client(base_url) do
    [
      base_url: base_url,
      headers: %{"X-Riot-Token" => Application.get_env(:tft_tracker, :api_key)},
      connect_options: [timeout: 5_000],
      receive_timeout: 15_000,
      # Retries are handled above, where Retry-After and the breaker are known.
      retry: false
    ]
    |> Req.new()
    # Lets tests replace the network.
    |> Req.merge(Application.get_env(:tft_tracker, :req_options, []))
  end

  defp retry_delay, do: Application.get_env(:tft_tracker, :riot_retry_delay, @retry_delay)
  defp encode(text), do: URI.encode(text, &URI.char_unreserved?/1)
end
