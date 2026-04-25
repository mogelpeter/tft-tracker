defmodule Tft_tracker.Consumer.Ready do
  require Logger
  @moduledoc "Handles the `READY` event."

  alias Tft_tracker.Commands
  alias Tft_tracker.HttpClient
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
      setup_global_commands()
      clear_stale_guild_commands(data.guilds)
      detect_ddragon_version()
      detect_current_tft_set()
    end)

    Logger.notice("⚡ Logged in and ready, seeing `#{length(data.guilds)}` guilds.")
    :ok = Api.update_status(:online, "Teamfight Tactics")
  end

  # Register commands globally with Discord (once, not per-guild).
  # Only overwrites if the command set has changed to avoid rate limits.
  defp setup_global_commands() do
    desired = build_command_list()
    desired_names = desired |> Enum.map(& &1[:name]) |> Enum.sort()

    needs_update =
      case Api.get_global_application_commands() do
        {:ok, existing} ->
          existing_names = existing |> Enum.map(& &1.name) |> Enum.sort()
          existing_names != desired_names

        {:error, e} ->
          Logger.warning("Could not fetch global commands, will overwrite: #{inspect(e)}")
          true
      end

    if needs_update do
      case Api.bulk_overwrite_global_application_commands(desired) do
        {:ok, _} ->
          Logger.info("Registered #{length(desired)} global application commands")

        {:error, e} ->
          Logger.error("Failed to register global commands: #{inspect(e)}")
      end
    else
      Logger.info("Global commands already up to date, skipping overwrite")
    end

    # Register routing handlers locally in nosedrum (no guild_id = global routing)
    Enum.each(@commands, fn {name, module} ->
      try do
        Nosedrum.Storage.Dispatcher.add_command(name, module)
      rescue
        e -> Logger.warning("Failed to register local route for #{name}: #{inspect(e)}")
      end
    end)
  end

  # Remove guild-specific commands from every guild — they cause duplicates
  # alongside global commands. Only calls Discord when guild commands exist.
  # 1 second sleep between guilds to stay within rate limits.
  defp clear_stale_guild_commands(guilds) do
    Enum.with_index(guilds)
    |> Enum.each(fn {guild, idx} ->
      if idx > 0, do: Process.sleep(1000)

      case Api.get_guild_application_commands(guild.id) do
        {:ok, []} ->
          :ok

        {:ok, _existing} ->
          Logger.info("Clearing guild-specific commands for guild #{guild.id}")

          case Api.bulk_overwrite_guild_application_commands(guild.id, []) do
            {:ok, _} ->
              Logger.info("Cleared guild commands for guild #{guild.id}")

            {:error, e} ->
              Logger.warning("Failed to clear guild commands for #{guild.id}: #{inspect(e)}")
          end

        {:error, e} ->
          Logger.warning("Could not check guild commands for #{guild.id}: #{inspect(e)}")
      end
    end)
  end

  defp detect_ddragon_version() do
    case HttpClient.get_latest_ddragon_version() do
      {:ok, version} ->
        Application.put_env(:tft_tracker, :ddragon_version, version)
        Logger.info("DDragon version detected: #{version}")
      {:error, reason} ->
        Logger.warning("Could not detect DDragon version: #{reason}")
    end
  end

  defp detect_current_tft_set() do
    summoners = GenServer.call(Tft_tracker.RedisWorker, {:get_tracked_summoners})

    case summoners do
      [puuid | _] ->
        platform = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, puuid})
        if platform do
          case HttpClient.get_recent_match_set(puuid, String.to_atom(platform)) do
            {:ok, set_number} ->
              Application.put_env(:tft_tracker, :current_tft_set, set_number)
              Logger.info("TFT set detected: #{set_number}")
            {:error, reason} ->
              Logger.warning("Could not detect TFT set: #{reason}")
          end
        end
      _ ->
        Logger.info("No tracked summoners — skipping TFT set detection")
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
end
