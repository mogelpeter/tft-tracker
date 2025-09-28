defmodule Tft_tracker.SummonersDbFetcher do
  require Logger

  @doc """
  Retrieve all tracker summoners in DB and create childrens ready to be started and supervised.
  """
  @spec fetch_db_summoners() :: list()
  def fetch_db_summoners() do
    Logger.info("Retrieving all tracked summoners from database...")

    try do
      # Wait for Redis to be ready with a timeout
      tracked_summoners = GenServer.call(Tft_tracker.RedisWorker, {:get_tracked_summoners}, 10000)
      Logger.info("Got a total of #{length(tracked_summoners)} tracked summoners from Redis")

      if length(tracked_summoners) > 0 do
        Logger.debug("Tracked summoners: #{inspect(tracked_summoners)}")
      end

      summoner_specs = Enum.map(tracked_summoners, fn summoner ->
        Logger.debug("Creating child spec for summoner: #{summoner}")
        %{
          puuid: summoner,
          child_spec: %{
            id: "summoner_supervisor_#{summoner}",
            start: {Tft_tracker.SummonerSupervisor, :start_link, [[summoner_puuid: summoner]]}
          },
        }
      end)

      Logger.info("Created #{length(summoner_specs)} summoner child specifications")
      summoner_specs
    rescue
      e ->
        Logger.error("Failed to fetch tracked summoners from database: #{inspect(e)}")
        []
    catch
      :exit, reason ->
        Logger.error("Redis call timed out or failed: #{inspect(reason)}")
        []
    end
  end
end
