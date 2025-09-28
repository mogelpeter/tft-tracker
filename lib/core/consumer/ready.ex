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
    # Removed "logchannel" and "debug_logs" commands
  }

  @spec handle(map()) :: :ok
  def handle(data) do
    # Load commands asynchronously to avoid timeouts
    Task.start(fn ->
      Enum.each(data.guilds, fn guild ->
        try do
          cleanup_and_load_commands(guild.id)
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

  defp cleanup_and_load_commands(guild_id) do
    # Get existing commands for the guild
    case Api.get_guild_application_commands(guild_id) do
      {:ok, existing_commands} ->
        # Create list of all current command names
        current_command_names = Map.keys(@commands)
        
        # Delete any commands not in current list
        Enum.each(existing_commands, fn command ->
          if command.name not in current_command_names do
            Logger.info("Deleting outdated command: #{command.name}")
            Api.delete_guild_application_command(guild_id, command.id)
          end
        end)
        
      {:error, error} ->
        Logger.error("Failed to get existing commands: #{inspect(error)}")
    end
    
    # Load current commands
    load_commands(guild_id)
  end

  defp load_commands(guild_id) do
    [@commands]
    |> Stream.concat()
    |> Enum.each(fn command ->
      load_command(command, guild_id)
      # Small delay to prevent overwhelming the dispatcher
      Process.sleep(100)
    end)
  end

  defp load_command({name, cog}, guild_id) do
    case is_map(cog) do
      # It's a command with subcommands
      true ->
        Enum.each(cog, fn {subname, module} ->
          try do
            Nosedrum.Storage.Dispatcher.add_command([name, subname], module, guild_id)
          catch
            :exit, {:timeout, _} ->
              Logger.error("Timeout adding subcommand #{name}/#{subname} for guild #{guild_id}")
            :exit, reason ->
              Logger.error("Exit when adding subcommand #{name}/#{subname}: #{inspect(reason)}")
          rescue
            e ->
              Logger.error("Failed to add subcommand #{name}/#{subname}: #{inspect(e)}")
          end
        end)

      # It's a plain command
      false ->
        try do
          Nosedrum.Storage.Dispatcher.add_command(name, cog, guild_id)
        catch
          :exit, {:timeout, _} ->
            Logger.error("Timeout adding command #{name} for guild #{guild_id}")
          :exit, reason ->
            Logger.error("Exit when adding command #{name}: #{inspect(reason)}")
        rescue
          e ->
            Logger.error("Failed to add command #{name}: #{inspect(e)}")
        end
    end
  end
end
