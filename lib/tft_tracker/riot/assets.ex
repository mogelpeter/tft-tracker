defmodule TftTracker.Riot.Assets do
  @moduledoc "Image URLs and the current set. The defaults are replaced once Riot was asked."

  @default_version "16.24.1"
  @default_set 19
  @default_icon 29

  def version, do: Application.get_env(:tft_tracker, :ddragon_version, @default_version)
  def put_version(version), do: Application.put_env(:tft_tracker, :ddragon_version, version)

  def current_set, do: Application.get_env(:tft_tracker, :current_tft_set, @default_set)

  @doc "Remembers the set of a match. Only ever goes up: revival modes replay old sets."
  def put_set(set) when is_integer(set) do
    if set > current_set(), do: Application.put_env(:tft_tracker, :current_tft_set, set)
    :ok
  end

  def put_set(_), do: :ok

  def icon_url(icon_id),
    do:
      "https://ddragon.leagueoflegends.com/cdn/#{version()}/img/profileicon/#{icon_id || @default_icon}.png"
end
