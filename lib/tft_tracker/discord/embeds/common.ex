defmodule TftTracker.Discord.Embeds.Common do
  @moduledoc "Parts shared by the game and profile embeds."

  alias TftTracker.Discord.Emojis
  alias TftTracker.Riot.{Platform, Rank}

  @apex ~w(MASTER GRANDMASTER CHALLENGER)

  @doc "Profile page on lolchess.gg."
  def profile_url(platform, name, tag, set) do
    region = platform |> Platform.label() |> String.downcase()
    "https://lolchess.gg/profile/#{region}/#{encode(name)}-#{encode(tag)}/set#{set}"
  end

  @doc ~S(Rank of a league entry, e.g. "GOLD IV". Master and above have no divisions.)
  def rank_text(nil), do: "#{Emojis.rank(nil)} Unranked"

  def rank_text(%{"tier" => tier} = entry) when tier in @apex or not is_map_key(entry, "rank"),
    do: "#{Emojis.rank(tier)} #{tier}"

  def rank_text(entry), do: "#{Emojis.rank(entry["tier"])} #{entry["tier"]} #{entry["rank"]}"

  def lp(entry), do: entry["leaguePoints"] || 0

  def win_rate(entry) do
    case Rank.games(entry) do
      0 -> 0.0
      games -> Float.round((entry["wins"] || 0) / games * 100, 1)
    end
  end

  def now, do: DateTime.to_iso8601(DateTime.utc_now())

  defp encode(text),
    do: text |> to_string() |> String.trim() |> URI.encode(&URI.char_unreserved?/1)
end
