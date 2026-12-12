defmodule TftTracker.Tracking.ProfileWorker do
  @moduledoc "Refreshes the Riot ID and icon of one player after the start and every 12 hours."
  use GenServer

  alias TftTracker.Riot.Client
  alias TftTracker.{Safely, Store}
  alias TftTracker.Tracking.PlayerSupervisor

  @interval :timer.hours(12)

  def start_link(puuid),
    do: GenServer.start_link(__MODULE__, puuid, name: PlayerSupervisor.via({__MODULE__, puuid}))

  @impl true
  def init(puuid) do
    Process.send_after(self(), :refresh, 10_000 + :rand.uniform(60_000))
    {:ok, puuid}
  end

  @impl true
  def handle_info(:refresh, puuid) do
    Safely.run("Profile refresh", fn -> refresh(puuid) end)
    Process.send_after(self(), :refresh, @interval)
    {:noreply, puuid}
  end

  defp refresh(puuid) do
    with %{platform: platform} <- Store.player(puuid) do
      with {:ok, %{name: name, tag: tag}} <- Client.riot_id(puuid),
           do: Store.update_profile(puuid, name: name, tag: tag)

      with {:ok, icon_id} <- Client.icon_id(puuid, platform),
           do: Store.update_profile(puuid, icon_id: icon_id)
    end
  end
end
