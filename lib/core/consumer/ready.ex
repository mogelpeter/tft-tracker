defmodule Tft_tracker.Consumer.Ready do
  require Logger
  @moduledoc "Handles the `READY` event."

  alias Tft_tracker.Commands
  alias Nostrum.Api

  @commands %{
    "track" => Commands.Track,
    "untrack" => Commands.Untrack,
    "set_channel" => Commands.SetChannel,
    "trackedlist" => Commands.Trackedlist,
    "profile" => Commands.Profile,
    "link" => Commands.Link,
    "addadmin" => Commands.Addadmin,
    "removeadmin" => Commands.Removeadmin
  }

  @spec handle(map()) :: :ok
  def handle(data) do
    Task.start(fn ->
      # Wipe global commands — old versions registered globally, causing duplicates
      # alongside guild-specific commands in every guild.
      case Api.bulk_overwrite_global_application_commands([]) do
        {:ok, _} -> Logger.info("Cleared global application commands")
        {:error, e} -> Logger.warning("Failed to clear global commands: #{inspect(e)}")
      end

      Enum.each(data.guilds, fn guild ->
        try do
          overwrite_and_register_commands(guild.id)
          Logger.info("Successfully loaded commands for guild #{guild.id}")
        rescue
          e ->
            Logger.error("Failed to load commands for guild #{guild.id}: #{inspect(e)}")
        end
      end)
    end)

    Logger.notice("⚡ Logged in and ready, seeing `#{length(data.guilds)}` guilds.")
    :ok = Api.update_status(:online, "Teamfight Tactics")
  end

  defp overwrite_and_register_commands(guild_id) do
    command_list = build_command_list()

    case Api.bulk_overwrite_guild_application_commands(guild_id, command_list) do
      {:ok, _} ->
        Logger.info("Bulk overwrote #{length(command_list)} commands for guild #{guild_id}")
        register_routes_locally(guild_id)

      {:error, error} ->
        Logger.error("Failed to bulk overwrite commands for guild #{guild_id}: #{inspect(error)}")
    end
  end

  defp build_command_list() do
    Enum.map(@commands, fn {name, module} ->
      %{
        name: name,
        description: module.description(),
        type: 1,
        options: module.options()
      }
    end)
  end

  defp register_routes_locally(guild_id) do
    Enum.each(@commands, fn {name, module} ->
      try do
        Nosedrum.Storage.Dispatcher.add_command(name, module, guild_id)
      rescue
        e -> Logger.warning("Failed to register local route for #{name}: #{inspect(e)}")
      end
    end)
  end
end
