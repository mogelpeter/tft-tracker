defmodule TftTracker.Discord.Commands.Untrack do
  @moduledoc false
  @behaviour TftTracker.Discord.Command

  import TftTracker.Discord.Command, only: [private: 1]

  alias TftTracker.Discord.{Command, Permissions}
  alias TftTracker.Discord.Embeds.Reply
  alias TftTracker.Riot.Platform
  alias TftTracker.{Store, Tracking}

  @impl true
  def description, do: "Stop tracking a TFT player"

  @impl true
  def options do
    [
      %{
        type: :string,
        name: "summoner",
        description: "The player to remove",
        required: false,
        autocomplete: true
      }
    ]
  end

  @impl true
  def run(%{guild_id: guild_id, user: user} = interaction) do
    embed =
      case Command.options(interaction) do
        %{"summoner" => puuid} ->
          if allowed?(interaction, Store.owner(puuid, guild_id)),
            do: untrack(puuid, guild_id),
            else: Reply.error("Not removed", "Please pick one of your players from the list.")

        _ ->
          case Store.user_players(user.id, guild_id) do
            [] -> Reply.info("No tracked players", "You are not tracking anyone on this server.")
            [puuid] -> untrack(puuid, guild_id)
            puuids -> choose(puuids)
          end
      end

    private(embed)
  end

  # Server admins may remove everyone on their own server.
  @impl true
  def autocomplete(%{guild_id: guild_id, user: user} = interaction) do
    typed = interaction |> Command.options() |> Map.get("summoner", "") |> String.downcase()

    puuids =
      if Permissions.server_admin?(interaction),
        do: Store.guild_players(guild_id),
        else: Store.user_players(user.id, guild_id)

    for(puuid <- puuids, do: %{name: label(puuid), value: puuid})
    |> Enum.filter(&String.contains?(String.downcase(&1.name), typed))
    |> Enum.take(25)
  end

  defp allowed?(_interaction, nil), do: false

  defp allowed?(interaction, owner),
    do: owner == "#{interaction.user.id}" or Permissions.server_admin?(interaction)

  defp untrack(puuid, guild_id) do
    label = label(puuid)

    case Tracking.unregister(puuid, guild_id) do
      :ok -> Reply.success("Player untracked", "No longer tracking **#{label}**.")
      {:error, :not_tracked} -> Reply.error("Not removed", "This player is not tracked here.")
    end
  end

  defp choose(puuids) do
    Reply.info("Which player?", """
    You are tracking:

    #{Enum.map_join(puuids, "\n", &"• **#{label(&1)}**")}

    Use `/untrack` and pick one from the suggestions.
    """)
  end

  @doc "Name of a stored player for lists."
  def label(puuid) do
    case Store.player(puuid) do
      nil -> "Unknown player"
      player -> "#{player.name}##{player.tag} (#{Platform.label(player.platform)})"
    end
  end
end
