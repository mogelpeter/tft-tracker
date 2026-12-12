defmodule TftTracker.Discord.Commands.Profile do
  @moduledoc false
  @behaviour TftTracker.Discord.Command

  import Nostrum.Struct.Embed
  import TftTracker.Discord.Command, only: [private: 1]
  import TftTracker.Discord.Embeds.Common

  alias Nostrum.Struct.Embed
  alias TftTracker.Discord.Command
  alias TftTracker.Discord.Commands.Track
  alias TftTracker.Discord.Embeds.Reply
  alias TftTracker.Riot.{Assets, Client, Platform, Queue}
  alias TftTracker.Tracking

  @turquoise 0x1ABC9C

  @impl true
  def description, do: "Show rank and statistics of any TFT player"

  @impl true
  def options do
    Track.player_options("name", "tag", "region") ++
      [
        %{
          type: :string,
          name: "queue_type",
          description: "Which ranked stats to show",
          required: false,
          choices: [
            %{name: "Ranked", value: "solo"},
            %{name: "Double Up", value: "doubleup"},
            %{name: "Both", value: "both"}
          ]
        }
      ]
  end

  @impl true
  def run(interaction) do
    %{"name" => name, "tag" => tag, "region" => region} = options = Command.options(interaction)
    queues = queues(options["queue_type"])

    {:later, private(Reply.loading("Looking up player...", "**#{name}##{tag}**")),
     fn -> private(look_up(name, tag, Platform.parse(region), queues)) end}
  end

  defp look_up(name, tag, platform, queues) do
    with {:ok, player} <- Tracking.find_player(name, tag, platform),
         {:ok, ranks} <- Client.ranks(player.puuid, platform) do
      build(player, ranks, queues)
    else
      :not_found -> Track.not_found(name, tag, platform)
      {:error, reason} -> Reply.error("Profile not available", Client.describe_error(reason))
    end
  end

  @doc false
  def build(player, ranks, queues) do
    embed =
      %Embed{}
      |> put_title("#{player.name}##{player.tag}")
      |> put_url(profile_url(player.platform, player.name, player.tag, Assets.current_set()))
      |> put_thumbnail(Assets.icon_url(player.icon_id))
      |> put_description("**Region:** #{Platform.label(player.platform)}")
      |> put_color(@turquoise)
      |> Reply.signed()

    Enum.reduce(queues, embed, &put_queue(&2, &1, ranks[&1]))
  end

  defp put_queue(embed, queue, nil),
    do: put_field(embed, "🏆 #{Queue.name(queue)}", rank_text(nil), false)

  defp put_queue(embed, queue, rank) do
    put_field(
      embed,
      "🏆 #{Queue.name(queue)}",
      "#{rank_text(rank)} • **#{lp(rank)} LP**\n" <>
        "W/L: #{rank["wins"] || 0}/#{rank["losses"] || 0} • #{win_rate(rank)}% WR",
      false
    )
  end

  defp queues("doubleup"), do: [Queue.double_up()]
  defp queues("both"), do: Queue.ranked()
  defp queues(_), do: [Queue.solo()]
end
