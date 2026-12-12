defmodule TftTracker.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    # Nostrum warns about every gateway event it does not know.
    Logger.put_module_level(Nostrum.Shard.Dispatch, :error)

    children = [
      TftTracker.Store,
      TftTracker.Riot.CircuitBreaker,
      {Registry, keys: :unique, name: TftTracker.Registry},
      TftTracker.Tracking.supervisor_spec(),
      TftTracker.Heartbeat,
      TftTracker.Discord.Consumer,
      Supervisor.child_spec({Task, &TftTracker.Startup.run/0}, restart: :transient)
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: TftTracker.Supervisor)
  end
end
