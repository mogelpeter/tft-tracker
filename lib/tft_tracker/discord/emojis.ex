defmodule TftTracker.Discord.Emojis do
  @moduledoc """
  Custom emojis in messages. The bot can only use emojis of its own application or of a server
  it is a member of; for your own bot, upload them and replace the ids here.
  """

  @ranks %{
    "IRON" => "<:iron:1348063618406547506>",
    "BRONZE" => "<:bronze:1348063612786311289>",
    "SILVER" => "<:silver:1348063617030819963>",
    "GOLD" => "<:gold:1348063611293143253>",
    "PLATINUM" => "<:platinum:1348063615474864159>",
    "EMERALD" => "<:emerald:1348065041504796703>",
    "DIAMOND" => "<:diamond:1348063610152157195>",
    "MASTER" => "<:master:1348063619904049152>",
    "GRANDMASTER" => "<:grandmaster:1348063622470832140>",
    "CHALLENGER" => "<:challenger:1348063621112004730>"
  }

  def rank(tier), do: Map.get(@ranks, tier, ":grey_question:")
  def loading, do: "<a:loading:1421800357494784083>"
end
