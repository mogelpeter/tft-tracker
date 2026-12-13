defmodule TftTracker.Startup do
  @moduledoc "What happens once after the supervision tree is up."

  alias TftTracker.Riot.{Assets, Client}
  alias TftTracker.{Safely, Store, Tracking}
  require Logger

  def run do
    # Not guarded: without players the bot is useless, so a failure restarts this task.
    count = Tracking.start_all()
    Logger.notice("TFT Tracker started, tracking #{count} players")

    Safely.run("asset detection", &detect_assets/0)
    :ok
  end

  defp detect_assets do
    with {:ok, version} <- Client.ddragon_version(), do: Assets.put_version(version)

    with [puuid | _] <- Store.players(),
         %{platform: platform} <- Store.player(puuid),
         {:ok, [match_id | _]} <- Client.match_ids(puuid, platform, 1),
         {:ok, %{"info" => info}} <- Client.match(match_id, platform) do
      Assets.put_set(info["tft_set_number"])
    end

    Logger.info("Game data version #{Assets.version()}, TFT set #{Assets.current_set()}")
  end
end
