defmodule Tft_tracker.SummonerVerifier do
  @moduledoc """
  Module that include some functions to ensure summoner data integrity
  """
  require Logger

  alias Tft_tracker.Types.Platforms
  alias Tft_tracker.HttpClient

  @spec verify_from_riot_name(String.t(), String.t(), Platforms.t()) :: {:ok, String.t(), String.t(), integer()} | :no_summoner_found | {:error, String.t()}
  def verify_from_riot_name(game_name, tag_line, platform) do
    Logger.debug("Checking if #{game_name}##{tag_line} is a valid TFT summoner in #{platform}... ")
    case HttpClient.get_riot_account_from_id(game_name, tag_line) do
      {:ok, puuid} ->
        Logger.debug("Got Riot account PUUID: #{puuid}")
        case HttpClient.get_summoner_from_puuid(puuid, platform) do
          {:ok, body} ->
            Logger.debug("Summoner found for PUUID: #{puuid} on #{platform}")
            # TFT endpoint doesn't provide id field, use puuid as fallback
            summoner_id = body["id"] || puuid
            icon_id = body["profileIconId"] || 29
            {:ok, puuid, summoner_id, icon_id}
          :not_exist ->
            :no_summoner_found
          {:error, reason} ->
            Logger.error("Failed to get summoner from puuid: #{reason}")
            {:error, reason}
        end
      :not_exist ->
        :no_summoner_found
      {:error, reason} ->
        {:error, reason}
    end
  end
end
