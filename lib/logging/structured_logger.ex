defmodule Tft_tracker.Logging.StructuredLogger do
  @moduledoc """
  Structured logging system for TFT Tracker.
  Provides consistent, contextual logging with metadata.
  """

  require Logger

  @type log_level :: :debug | :info | :warning | :error
  @type context :: %{
    module: atom(),
    function: atom(),
    puuid: String.t() | nil,
    game_id: String.t() | nil,
    guild_id: String.t() | nil,
    user_id: String.t() | nil,
    request_id: String.t() | nil
  }

  @doc """
  Log with structured context and metadata.
  """
  @spec log(log_level(), String.t(), context(), keyword()) :: :ok
  def log(level, message, context \\ %{}, metadata \\ []) do
    enhanced_metadata = build_metadata(context, metadata)
    Logger.log(level, message, enhanced_metadata)
  end

  @doc """
  Log API call attempts with timing.
  """
  @spec log_api_call(atom(), String.t(), context(), function()) :: any()
  def log_api_call(api_name, endpoint, context \\ %{}, fun) do
    start_time = System.monotonic_time(:millisecond)
    request_id = generate_request_id()

    enhanced_context = Map.merge(context, %{
      api_name: api_name,
      endpoint: endpoint,
      request_id: request_id
    })

    log(:info, "API call started", enhanced_context, [
      api_name: api_name,
      endpoint: endpoint,
      request_id: request_id
    ])

    try do
      result = fun.()
      end_time = System.monotonic_time(:millisecond)
      duration = end_time - start_time

      log(:info, "API call completed", enhanced_context, [
        api_name: api_name,
        endpoint: endpoint,
        request_id: request_id,
        duration_ms: duration,
        status: :success
      ])

      result
    rescue
      e ->
        end_time = System.monotonic_time(:millisecond)
        duration = end_time - start_time

        log(:error, "API call failed", enhanced_context, [
          api_name: api_name,
          endpoint: endpoint,
          request_id: request_id,
          duration_ms: duration,
          status: :error,
          error: inspect(e)
        ])

        reraise e, __STACKTRACE__
    end
  end

  @doc """
  Log worker lifecycle events.
  """
  @spec log_worker_event(atom(), String.t(), context(), keyword()) :: :ok
  def log_worker_event(event, message, context \\ %{}, metadata \\ []) do
    enhanced_metadata = [
      worker_event: event,
      pid: self(),
      node: node()
    ] ++ metadata

    log(:info, message, context, enhanced_metadata)
  end

  @doc """
  Log summoner-specific events with full context.
  """
  @spec log_summoner_event(String.t(), String.t(), String.t() | nil, context(), keyword()) :: :ok
  def log_summoner_event(puuid, event, game_id \\ nil, context \\ %{}, metadata \\ []) do
    enhanced_context = Map.merge(context, %{
      puuid: puuid,
      game_id: game_id,
      event_type: :summoner_event
    })

    enhanced_metadata = [
      summoner_event: event,
      puuid: puuid,
      game_id: game_id
    ] ++ metadata

    log(:info, event, enhanced_context, enhanced_metadata)
  end

  @doc """
  Log errors with full context and stack trace.
  """
  @spec log_error(String.t(), any(), context(), keyword()) :: :ok
  def log_error(message, error, context \\ %{}, metadata \\ []) do
    enhanced_metadata = [
      error_type: error.__struct__ || :unknown,
      error_message: Exception.message(error),
      stacktrace: Exception.format_stacktrace(__STACKTRACE__)
    ] ++ metadata

    log(:error, message, context, enhanced_metadata)
  end

  @doc """
  Log performance metrics.
  """
  @spec log_performance(String.t(), integer(), context(), keyword()) :: :ok
  def log_performance(operation, duration_ms, context \\ %{}, metadata \\ []) do
    enhanced_metadata = [
      performance_metric: operation,
      duration_ms: duration_ms,
      timestamp: System.system_time(:second)
    ] ++ metadata

    level = cond do
      duration_ms > 10000 -> :warning  # > 10 seconds
      duration_ms > 5000 -> :info      # > 5 seconds
      true -> :debug
    end

    log(level, "Performance: #{operation} took #{duration_ms}ms", context, enhanced_metadata)
  end

  @doc """
  Time a function execution and log performance.
  """
  @spec time_execution(String.t(), context(), function()) :: any()
  def time_execution(operation, context \\ %{}, fun) do
    start_time = System.monotonic_time(:millisecond)

    try do
      result = fun.()
      end_time = System.monotonic_time(:millisecond)
      duration = end_time - start_time

      log_performance(operation, duration, context)
      result
    rescue
      e ->
        end_time = System.monotonic_time(:millisecond)
        duration = end_time - start_time

        log_performance("#{operation} (failed)", duration, context, [status: :error])
        reraise e, __STACKTRACE__
    end
  end

  @doc """
  Create a context map for logging.
  """
  @spec create_context(keyword()) :: context()
  def create_context(opts \\ []) do
    %{
      module: Keyword.get(opts, :module),
      function: Keyword.get(opts, :function),
      puuid: Keyword.get(opts, :puuid),
      game_id: Keyword.get(opts, :game_id),
      guild_id: Keyword.get(opts, :guild_id),
      user_id: Keyword.get(opts, :user_id),
      request_id: Keyword.get(opts, :request_id)
    }
    |> Enum.reject(fn {_k, v} -> is_nil(v) end)
    |> Map.new()
  end

  # Private functions

  defp build_metadata(context, metadata) do
    base_metadata = [
      timestamp: System.system_time(:second),
      pid: self(),
      node: node()
    ]

    context_metadata = context
    |> Enum.filter(fn {_k, v} -> not is_nil(v) end)
    |> Enum.into([])

    base_metadata ++ context_metadata ++ metadata
  end

  defp generate_request_id() do
    :crypto.strong_rand_bytes(8)
    |> Base.encode16(case: :lower)
  end
end