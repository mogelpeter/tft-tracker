defmodule Tft_tracker.SummonersHealthCheck do
  @moduledoc """
  Health check functions for summoner tracking system.
  Provides diagnostics and testing utilities.
  """

  require Logger

  @doc """
  Check the health of the summoner tracking system.
  Returns a report with counts and status information.
  """
  def health_report() do
    Logger.info("Generating summoner tracking health report...")

    try do
      # Get Redis summoner count
      redis_summoners = GenServer.call(Tft_tracker.RedisWorker, {:get_tracked_summoners}, 5000)
      redis_count = length(redis_summoners)

      # Get running supervisor count
      running_supervisors = get_running_supervisors()
      supervisor_count = length(running_supervisors)

      # Check SummonersManager status
      manager_status = case Process.whereis(Tft_tracker.SummonersManager) do
        nil -> :not_running
        _pid -> :running
      end

      report = %{
        redis_summoners_count: redis_count,
        running_supervisors_count: supervisor_count,
        summoners_manager_status: manager_status,
        redis_summoners: redis_summoners,
        running_supervisors: running_supervisors,
        mismatch: redis_count != supervisor_count,
        timestamp: System.system_time(:second)
      }

      Logger.info("Health report: #{inspect(report)}")
      report
    rescue
      e ->
        Logger.error("Failed to generate health report: #{inspect(e)}")
        %{error: inspect(e), timestamp: System.system_time(:second)}
    end
  end

  @doc """
  Get list of currently running summoner supervisors.
  """
  def get_running_supervisors() do
    try do
      case Process.whereis(Tft_tracker.SummonersSupervisor) do
        nil ->
          []
        supervisor_pid ->
          DynamicSupervisor.which_children(supervisor_pid)
          |> Enum.map(fn {_id, pid, _type, _modules} ->
            case pid do
              pid when is_pid(pid) ->
                # Extract summoner PUUID from supervisor name
                case Process.info(pid, :registered_name) do
                  {:registered_name, name} ->
                    name
                    |> Atom.to_string()
                    |> String.replace("_supervisor", "")
                  _ -> "unknown"
                end
              _ -> "unknown"
            end
          end)
          |> Enum.reject(&(&1 == "unknown"))
      end
    rescue
      e ->
        Logger.error("Failed to get running supervisors: #{inspect(e)}")
        []
    end
  end

  @doc """
  Test summoner restoration by manually triggering the startup process.
  """
  def test_summoner_restoration() do
    Logger.info("Testing summoner restoration...")

    # Generate health report before
    before_report = health_report()
    Logger.info("Before restoration: #{inspect(before_report)}")

    # Trigger manual restart
    Tft_tracker.SummonersManager.restart_all_summoners()

    # Wait a moment for the restart to process
    Process.sleep(3000)

    # Generate health report after
    after_report = health_report()
    Logger.info("After restoration: #{inspect(after_report)}")

    %{
      before: before_report,
      after: after_report,
      success: after_report.redis_summoners_count == after_report.running_supervisors_count
    }
  end

  @doc """
  Force stop all summoner supervisors (for testing recovery).
  """
  def stop_all_summoners() do
    Logger.warning("Force stopping all summoner supervisors...")

    try do
      case Process.whereis(Tft_tracker.SummonersSupervisor) do
        nil ->
          Logger.info("SummonersSupervisor not running")
          :ok
        supervisor_pid ->
          children = DynamicSupervisor.which_children(supervisor_pid)
          Logger.info("Stopping #{length(children)} summoner supervisors")

          Enum.each(children, fn {_id, pid, _type, _modules} ->
            case pid do
              pid when is_pid(pid) ->
                DynamicSupervisor.terminate_child(supervisor_pid, pid)
              _ -> :ok
            end
          end)

          Logger.info("All summoner supervisors stopped")
          :ok
      end
    rescue
      e ->
        Logger.error("Failed to stop summoners: #{inspect(e)}")
        {:error, e}
    end
  end
end