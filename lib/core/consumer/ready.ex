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
      register_guild_commands(data.guilds)
      clear_global_commands()
      detect_ddragon_version()
      detect_current_tft_set()
    end)

    Logger.notice("⚡ Logged in and ready, seeing `#{length(data.guilds)}` guilds.")
    :ok = Api.update_status(:online, "Teamfight Tactics")
  end

  # Guild commands propagate instantly (vs global commands' ~1h delay).
  # Only overwrites when command set has changed to avoid rate limits.
  defp register_guild_commands(guilds) do
    desired = build_command_list()
    desired_names = desired |> Enum.map(& &1[:name]) |> Enum.sort()

    Enum.each(guilds, fn guild ->
      needs_update =
        case Api.get_guild_application_commands(guild.id) do
          {:ok, existing} ->
            existing_names = existing |> Enum.map(& &1.name) |> Enum.sort()
            existing_names != desired_names
          {:error, e} ->
            Logger.warning("Could not fetch commands for guild #{guild.id}, will overwrite: #{inspect(e)}")
            true
        end

      if needs_update do
        case Api.bulk_overwrite_guild_application_commands(guild.id, desired) do
          {:ok, _} ->
            Logger.info("Registered #{length(desired)} commands in guild #{guild.id}")
          {:error, e} ->
            Logger.error("Failed to register commands in guild #{guild.id}: #{inspect(e)}")
        end
      else
        Logger.info("Commands up to date in guild #{guild.id}, skipping overwrite")
      end

    end)
  end

  # Clear any leftover global commands from previous bot versions.
  defp clear_global_commands() do
    case Api.get_global_application_commands() do
      {:ok, []} ->
        :ok
      {:ok, _existing} ->
        Logger.info("Clearing stale global commands...")
        case Api.bulk_overwrite_global_application_commands([]) do
          {:ok, _} -> Logger.info("Global commands cleared")
          {:error, e} -> Logger.warning("Failed to clear global commands: #{inspect(e)}")
        end
      {:error, e} ->
        Logger.warning("Could not check global commands: #{inspect(e)}")
    end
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
        options: module.options() |> Enum.map(&normalize_option/1)
      }
    end)
  end

  defp normalize_option(opt) do
    Map.update!(opt, :type, &option_type_int/1)
  end

  defp option_type_int(t) when is_integer(t), do: t
  defp option_type_int(:sub_command), do: 1
  defp option_type_int(:sub_command_group), do: 2
  defp option_type_int(:string), do: 3
  defp option_type_int(:integer), do: 4
  defp option_type_int(:boolean), do: 5
  defp option_type_int(:user), do: 6
  defp option_type_int(:channel), do: 7
  defp option_type_int(:role), do: 8
  defp option_type_int(:mentionable), do: 9
  defp option_type_int(:number), do: 10
  defp option_type_int(:attachment), do: 11
end
