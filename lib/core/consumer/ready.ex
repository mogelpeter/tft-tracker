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
      # Increased delay to prevent overwhelming the dispatcher
      Process.sleep(500)
    end)
  end

  defp load_command({name, cog}, guild_id) do
    case is_map(cog) do
      # It's a command with subcommands
      true ->
        Enum.each(cog, fn {subname, module} ->
          add_command_with_retry([name, subname], module, guild_id, "#{name}/#{subname}")
        end)

      # It's a plain command
      false ->
        add_command_with_retry(name, cog, guild_id, name)
    end
  end

  defp add_command_with_retry(command_name, module, guild_id, display_name, retries \\ 3) do
    try do
      # Wrap the call with timeout protection using Process.spawn_link and receive
      parent = self()

      pid = spawn_link(fn ->
        try do
          result = Nosedrum.Storage.Dispatcher.add_command(command_name, module, guild_id)
          send(parent, {:success, result})
        rescue
          error ->
            send(parent, {:error, {:rescue, error}})
        catch
          kind, reason ->
            send(parent, {:error, {kind, reason}})
        end
      end)

      receive do
        {:success, result} ->
          Logger.debug("Successfully added command #{display_name} for guild #{guild_id}")
          result
        {:error, {kind, reason}} ->
          exit({kind, reason})
      after
        30_000 -> # 30 second timeout
          Process.exit(pid, :kill)
          raise "Command registration timeout after 30 seconds"
      end
    rescue
      e ->
        handle_command_retry(command_name, module, guild_id, display_name, retries, "error: #{inspect(e)}")
    catch
      :exit, {:timeout, _} ->
        handle_command_retry(command_name, module, guild_id, display_name, retries, "timeout")
      :exit, reason ->
        handle_command_retry(command_name, module, guild_id, display_name, retries, "exit: #{inspect(reason)}")
    end
  end

  defp handle_command_retry(command_name, module, guild_id, display_name, retries, reason) when retries > 0 do
    Logger.warning("Failed to add command #{display_name} for guild #{guild_id} (#{reason}), retrying... (#{retries} attempts left)")
    Process.sleep(3000) # Wait 3 seconds before retry
    add_command_with_retry(command_name, module, guild_id, display_name, retries - 1)
  end

  defp handle_command_retry(_command_name, _module, guild_id, display_name, 0, reason) do
    Logger.error("Failed to add command #{display_name} for guild #{guild_id} after all retries: #{reason}")
  end
end
