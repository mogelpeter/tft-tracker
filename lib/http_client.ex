defmodule Tft_tracker.HttpClient do
  alias Tft_tracker.Types.Platforms
  alias Tft_tracker.Types.Regions
  alias Req.Response

  require Logger

  @api_timeout 10000  # 10 Sekunden Timeout für API-Anfragen

  @spec get_riot_account_from_id(String.t(), String.t()) :: {:ok, String.t()} | :not_exist | {:error, String.t()}
  def get_riot_account_from_id(gameName, tagLine) do
    encoded_game_name = URI.encode(gameName)
    encoded_tag_line = URI.encode(tagLine)

    # Default to europe as the nearest endpoint
    req = Req.new(
      base_url: Regions.endpoint(:europe), 
      headers: %{x_riot_token: get_api_key()},
      connect_options: [timeout: @api_timeout],
      receive_timeout: @api_timeout
    )

    case Req.get(req, url: "/riot/account/v1/accounts/by-riot-id/#{encoded_game_name}/#{encoded_tag_line}") do
      {:ok, %Response{status: status, body: body}} when status in 200..299 ->
        {:ok, body["puuid"]}

      {:ok, %Response{status: status}} when status == 404 ->
        :not_exist

      {:ok, %Response{status: status, body: body}} ->
        Logger.error("HTTP GET request failed with status #{status}: #{inspect(body)}")
        {:error, "HTTP GET request failed with status #{status}"}

      {:error, reason} ->
        Logger.error("HTTP GET request failed: #{inspect(reason)}")
        {:error, "HTTP GET request failed: #{inspect(reason)}"}

    end
  end

  @spec get_gametag_from_puuid(String.t()) :: %{game_name: String.t(), tag_line: String.t()} | :not_found
  def get_gametag_from_puuid(puuid) do
    url = "/riot/account/v1/accounts/by-puuid/#{puuid}"
    # Default to europe as the nearest endpoint
    req = Req.new(
      base_url: Regions.endpoint(:europe), 
      headers: %{x_riot_token: get_api_key()},
      connect_options: [timeout: @api_timeout],
      receive_timeout: @api_timeout
    )

    try do
      case Req.get!(req, url: url) do
        %Response{status: status, body: body} when status in 200..299 ->
          %{game_name: body["gameName"], tag_line: body["tagLine"]}

        %Response{status: status} when status == 404 ->
          :not_found

        %Response{status: status, body: body} ->
          Logger.error("HTTP GET request failed with status #{status}: #{inspect(body)}")
          {:error, "HTTP GET request failed with status #{status}"}
      end
    rescue
      e -> 
        Logger.error("Exception in get_gametag_from_puuid: #{inspect(e)}")
        :not_found
    end
  end

  @spec get_summoner_from_puuid(
          any(),
          Platforms.t()
        ) :: :not_exist | {:error, String.t()} | {:ok, any()}
  def get_summoner_from_puuid(puuid, platform) do
    url = "/tft/summoner/v1/summoners/by-puuid/#{puuid}"
    req = Req.new(
      base_url: Platforms.endpoint(platform), 
      headers: %{x_riot_token: get_api_key()},
      connect_options: [timeout: @api_timeout],
      receive_timeout: @api_timeout
    )

    case Req.get(req, url: url) do
      {:ok, %Response{status: status, body: body}} when status in 200..299 ->
        {:ok, body}

        {:ok, %Response{status: status}} when status == 404 ->
          :not_exist

        {:ok, %Response{status: status, body: body}} ->
          Logger.error("HTTP GET request failed with status #{status}: #{inspect(body)}")
          {:error, "HTTP GET request failed with status #{status}"}

        {:error, reason} ->
          Logger.error("HTTP GET request failed: #{inspect(reason)}")
          {:error, "HTTP GET request failed: #{inspect(reason)}"}
    end
  end

  @spec get_summoner_rank(String.t(), Platforms.t(), integer() | nil) :: {:ok, map()} | :not_ranked | {:error, String.t()}
  def get_summoner_rank(summoner_id, platform, queue_id \\ nil) do
    url = "/tft/league/v1/entries/by-summoner/#{summoner_id}"
    req = Req.new(
      base_url: Platforms.endpoint(platform), 
      headers: %{x_riot_token: get_api_key()},
      connect_options: [timeout: @api_timeout],
      receive_timeout: @api_timeout
    )
    
    case Req.get(req, url: url) do
      {:ok, %Response{status: status, body: body}} when status in 200..299 ->
        case body do
          [] -> :not_ranked  # Summoner hat keinen Rang
          entries ->
            # Filter nach der richtigen Queue (falls angegeben)
            queue_type = get_queue_type_for_queue_id(queue_id)
            
            # Wähle den entsprechenden Eintrag je nach Queue
            rank_entry = cond do
              # Wenn eine spezifische Queue gefragt ist
              queue_type != nil -> 
                Enum.find(entries, &(&1["queueType"] == queue_type))
                
              # Ansonsten Standard: RANKED_TFT für Solo-Queue
              true -> 
                Enum.find(entries, &(&1["queueType"] == "RANKED_TFT")) || List.first(entries)
            end
            
            if rank_entry do
              {:ok, rank_entry}
            else
              :not_ranked
            end
        end
      
      {:ok, %Response{status: status}} when status == 404 ->
        :not_ranked
        
      {:ok, %Response{status: status, body: body}} ->
        Logger.error("HTTP GET request failed with status #{status}: #{inspect(body)}")
        {:error, "HTTP GET request failed with status #{status}"}
        
      {:error, reason} ->
        Logger.error("HTTP GET request failed: #{inspect(reason)}")
        {:error, "HTTP GET request failed: #{inspect(reason)}"}
    end
  end
  
  # Neue Hilfsfunktion, um die richtige Queue-Type für die API zu erhalten
  defp get_queue_type_for_queue_id(queue_id) do
    case queue_id do
      1100 -> "RANKED_TFT"           # Standard Ranked Solo Queue
      1160 -> "RANKED_TFT_DOUBLE_UP" # Double Up Queue
      1130 -> "RANKED_TFT_TURBO"     # Hyper Roll
      _ -> nil                       # Wenn keine oder unbekannte Queue, verwenden wir nil
    end
  end

  @spec get_current_game_infos(String.t(), Platforms.t()) :: map() | :not_in_game
  def get_current_game_infos(puuid, platform) do
    url = "/lol/spectator/tft/v5/active-games/by-puuid/#{puuid}"
    req = Req.new(
      base_url: Platforms.endpoint(platform), 
      headers: %{x_riot_token: get_api_key()},
      connect_options: [timeout: @api_timeout],
      receive_timeout: @api_timeout
    )

    try do
      case Req.get!(req, url: url) do
        %Response{status: status, body: body} when status in 200..299 ->
          Logger.debug("Found active game for #{puuid} on #{platform}")
          body

        %Response{status: status} when status == 404 ->
          Logger.debug("No active game found for #{puuid} on #{platform}")
          :not_in_game

        %Response{status: status, body: body} ->
          Logger.error("HTTP GET request failed with status #{status}: #{inspect(body)}")
          :not_in_game  # Behandle andere Fehler als nicht im Spiel
      end
    rescue
      e -> 
        Logger.error("Exception in get_current_game_infos: #{inspect(e)}")
        :not_in_game
    end
  end

  @spec get_match_result(
          String.t(),
          Platforms.t()
        ) :: map() | :not_found
  def get_match_result(match_id, platform) do
    region = Platforms.region(platform)
    endpoint = Regions.endpoint(region)
    url = "/tft/match/v1/matches/#{match_id}"
    req = Req.new(
      base_url: endpoint, 
      headers: %{x_riot_token: get_api_key()},
      connect_options: [timeout: @api_timeout],
      receive_timeout: @api_timeout
    )

    try do
      case Req.get!(req, url: url) do
        %Response{status: status, body: body} when status in 200..299 ->
          body

        %Response{status: status} when status == 404 ->
          :not_found

        %Response{status: status, body: body} ->
          Logger.error("HTTP GET request failed with status #{status}: #{inspect(body)}")
          :not_found  # Behandle andere Fehler als Spiel nicht gefunden
      end
    rescue
      e -> 
        Logger.error("Exception in get_match_result: #{inspect(e)}")
        :not_found
    end
  end

  defp get_api_key() do
    Application.get_env(:tft_tracker, :api_key)
  end
end
