defmodule Tft_tracker.Helpers.EmbedConstants do
  @moduledoc """
  Constants used across embed modules for TFT tracking.
  """

  alias Tft_tracker.Types.Platforms

  # DDragon version fallback — overridden at runtime by auto-detection on startup
  @ddragon_version_fallback "15.1.1"
  @lolchess_profile_url "https://lolchess.gg/profile"

  # Current TFT set fallback — overridden at runtime from match data or startup detection
  @current_set "19"

  # Rank Emojis - Discord custom emoji IDs
  @rank_emojis %{
    "IRON" => "<:iron:1348063618406547506>",
    "BRONZE" => "<:bronze:1348063612786311289>",
    "SILVER" => "<:silver:1348063617030819963>",
    "GOLD" => "<:gold:1348063611293143253>",
    "PLATINUM" => "<:platinum:1348063615474864159>",
    "EMERALD" => "<:emerald:1348065041504796703>",
    "DIAMOND" => "<:diamond:1348063610152157195>",
    "MASTER" => "<:master:1348063619904049152>",
    "GRANDMASTER" => "<:grandmaster:1348063622470832140>",
    "CHALLENGER" => "<:challenger:1348063621112004730>",
    "UNRANKED" => ":grey_question:"
  }

  @doc """
  Get the profile icon base URL. Uses runtime-detected DDragon version if available.
  """
  def profile_icon_url() do
    version = Application.get_env(:tft_tracker, :ddragon_version, @ddragon_version_fallback)
    "https://ddragon.leagueoflegends.com/cdn/#{version}/img/profileicon/"
  end

  @doc """
  Get the lolchess profile base URL.
  """
  def lolchess_profile_url(), do: @lolchess_profile_url

  @doc """
  Get current TFT set number. Returns runtime-cached value from match data, falling back to compile-time default.
  """
  def current_set(), do: Application.get_env(:tft_tracker, :current_tft_set, @current_set)

  @doc """
  Get current TFT set in short format (e.g., "set14").
  """
  def current_set_short(), do: "set#{current_set()}"

  @doc """
  Get rank emoji for a given tier.
  """
  def rank_emoji(tier), do: @rank_emojis[tier] || @rank_emojis["UNRANKED"]

  @doc """
  Get all rank emojis.
  """
  def rank_emojis(), do: @rank_emojis

  @doc """
  Convert a platform (e.g. :eun1) to the region name lolchess.gg uses ("eune").
  """
  def get_lolchess_platform(platform) do
    platform = if is_binary(platform), do: String.to_existing_atom(platform), else: platform
    platform |> Platforms.tft_tracker_website_platform() |> String.downcase()
  end

  @doc """
  Extract base name and tag from game name and tag line for URL formatting.
  """
  def extract_name_and_tag(game_name, tag_line) do
    if tag_line do
      {format_for_url(game_name), format_for_url(tag_line)}
    else
      case String.split(game_name, "#", parts: 2) do
        [name, tag] -> {format_for_url(name), format_for_url(tag)}
        [name] -> {format_for_url(name), nil}
      end
    end
  end

  @doc """
  Format text for URL usage (replace spaces with hyphens, URL encode special characters).
  """
  def format_for_url(text) do
    text
    |> String.trim()
    |> URI.encode(&URI.char_unreserved?/1)
  end
end