defmodule TftTracker.Riot.CircuitBreaker do
  @moduledoc """
  Pauses requests to a host that keeps failing. Every host is counted on its own, so an outage
  of one Riot region does not stop the others.

  After the pause one request is let through per `timeout` until a request succeeds.
  """
  use GenServer
  require Logger

  @threshold 5
  @timeout :timer.seconds(30)

  def start_link(opts \\ []),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @doc """
  Runs `fun` unless `host` is paused, then `{:error, :circuit_open}` is returned. It runs in the
  calling process, so a slow request does not hold up anyone else.
  """
  @spec call(GenServer.server(), term(), (-> {:ok, term()} | {:error, term()})) ::
          {:ok, term()} | {:error, term()}
  def call(breaker \\ __MODULE__, host, fun) do
    if GenServer.call(breaker, {:allow?, host}) do
      result = run(fun)
      GenServer.cast(breaker, {:report, host, match?({:ok, _}, result)})
      result
    else
      {:error, :circuit_open}
    end
  end

  defp run(fun) do
    fun.()
  rescue
    error ->
      Logger.error("Request crashed: #{Exception.message(error)}")
      {:error, :request_crashed}
  end

  @impl true
  def init(opts) do
    {:ok,
     %{
       threshold: Keyword.get(opts, :threshold, @threshold),
       timeout: Keyword.get(opts, :timeout, @timeout),
       # host => {failures in a row, time from which the next request is allowed}
       hosts: %{}
     }}
  end

  @impl true
  def handle_call({:allow?, host}, _from, state) do
    case state.hosts[host] do
      {failures, retry_at} when failures >= state.threshold ->
        if now() >= retry_at,
          # Moved right away: a probe that never reports back cannot block the host forever.
          do: {:reply, true, put_in(state.hosts[host], {failures, now() + state.timeout})},
          else: {:reply, false, state}

      _ ->
        {:reply, true, state}
    end
  end

  @impl true
  def handle_cast({:report, host, true}, state),
    do: {:noreply, %{state | hosts: Map.delete(state.hosts, host)}}

  def handle_cast({:report, host, false}, state) do
    {failures, _} = Map.get(state.hosts, host, {0, 0})
    failures = failures + 1

    if failures == state.threshold,
      do: Logger.warning("Pausing requests to #{host} after #{failures} failures")

    {:noreply, put_in(state.hosts[host], {failures, now() + state.timeout})}
  end

  defp now, do: System.monotonic_time(:millisecond)
end
