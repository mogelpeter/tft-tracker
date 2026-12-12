defmodule TftTracker.Riot.Queue do
  @moduledoc "The ranked TFT queues the bot reports."

  @type id :: integer()

  @solo 1100
  @double_up 1160
  @logo_url "https://ddragon.leagueoflegends.com/cdn/13.24.1/img/tft-queue/"

  def solo, do: @solo
  def double_up, do: @double_up
  def ranked, do: [@solo, @double_up]

  @spec ranked?(id() | nil) :: boolean()
  def ranked?(id), do: id in [@solo, @double_up]

  def name(@solo), do: "Ranked"
  def name(@double_up), do: "Double Up"
  def name(_), do: "Unknown"

  @doc "Queue of a league entry, nil for queues the bot does not report."
  def from_league("RANKED_TFT"), do: @solo
  def from_league("RANKED_TFT_DOUBLE_UP"), do: @double_up
  def from_league(_), do: nil

  def logo_url(id) when id in [@solo, @double_up], do: "#{@logo_url}#{id}.png"
  def logo_url(_), do: "#{@logo_url}#{@solo}.png"
end
