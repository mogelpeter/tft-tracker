defmodule Tft_tracker.AlertsDispatcher do
  require Logger

  alias Nostrum.Api

  @spec dispatch_embed(Nostrum.Struct.Embed.t(), list()) :: term()
  def dispatch_embed(embed, channel_ids) do
    alias Tft_tracker.Logging.StructuredLogger
    alias Tft_tracker.Monitoring.MetricsCollector

    context = StructuredLogger.create_context(module: __MODULE__, function: :dispatch_embed)

    valid_channel_ids = channel_ids
    |> Enum.filter(&present_channel_id?/1)

    if Enum.empty?(valid_channel_ids) do
      StructuredLogger.log(:warning, "No valid channel IDs found to dispatch embed to", context, [
        total_channels: length(channel_ids),
        invalid_channels: channel_ids
      ])
      MetricsCollector.record_error(:no_valid_channels, __MODULE__)
      :no_valid_channels
    else
      StructuredLogger.log(:debug, "Dispatching embed to channels", context, [
        channel_count: length(valid_channel_ids)
      ])

      # Use Task.Supervisor for better error handling and monitoring
      # Stagger API calls to prevent rate limiting
      Enum.with_index(valid_channel_ids)
      |> Enum.each(fn {channel_id, index} ->
        Task.start(fn ->
          # Add staggered delay to prevent rate limiting
          Process.sleep(index * 200)  # 200ms between each call
          send_embed_with_retry(channel_id, embed, context, 3)
        end)
      end)
    end
  end

  @spec dispatch_embed_with_message_ids(Nostrum.Struct.Embed.t(), list()) :: {:ok, list()} | {:error, term()}
  def dispatch_embed_with_message_ids(embed, channel_ids) do
    alias Tft_tracker.Logging.StructuredLogger
    alias Tft_tracker.Monitoring.MetricsCollector

    context = StructuredLogger.create_context(module: __MODULE__, function: :dispatch_embed_with_message_ids)

    valid_channel_ids = channel_ids
    |> Enum.filter(&present_channel_id?/1)

    if Enum.empty?(valid_channel_ids) do
      StructuredLogger.log(:warning, "No valid channel IDs found to dispatch embed to", context, [
        total_channels: length(channel_ids),
        invalid_channels: channel_ids
      ])
      MetricsCollector.record_error(:no_valid_channels, __MODULE__)
      {:error, :no_valid_channels}
    else
      StructuredLogger.log(:debug, "Dispatching embed to channels with message ID tracking", context, [
        channel_count: length(valid_channel_ids)
      ])

      # Send messages synchronously and collect message IDs
      message_ids = Enum.with_index(valid_channel_ids)
      |> Enum.map(fn {channel_id, index} ->
        # Add staggered delay to prevent rate limiting
        Process.sleep(index * 200)
        case send_embed_safe_with_message_id(channel_id, embed) do
          {:ok, message_id} -> {channel_id, message_id}
          {:error, _reason} -> {channel_id, nil}
        end
      end)
      |> Enum.filter(fn {_channel_id, message_id} -> message_id != nil end)

      {:ok, message_ids}
    end
  end

  @doc """
  Edits the given messages and returns those worth another try. Messages that are gone or
  not accessible are dropped.
  """
  @spec edit_messages([{term(), term()}], Nostrum.Struct.Embed.t()) :: [{term(), term()}]
  def edit_messages(message_data, embed) do
    Enum.filter(message_data, fn {channel_id, message_id} ->
      edit_message(parse_channel_id(channel_id), message_id, embed, 3) == :retry
    end)
  end

  defp edit_message(nil, _message_id, _embed, _attempts), do: :gone

  defp edit_message(channel_id, message_id, embed, attempts) do
    result =
      try do
        api().edit_message(channel_id, message_id, embeds: [embed])
      catch
        kind, reason -> {:error, {kind, reason}}
      end

    case result do
      {:ok, _} ->
        :ok

      {:error, %{status_code: status}} when status in [400, 401, 403, 404] ->
        Logger.warning("Message #{message_id} in channel #{channel_id} cannot be edited (#{status})")
        :gone

      {:error, reason} when attempts > 1 ->
        Logger.warning("Edit of message #{message_id} failed, retrying: #{inspect(reason)}")
        Process.sleep(1000)
        edit_message(channel_id, message_id, embed, attempts - 1)

      {:error, reason} ->
        Logger.error("Edit of message #{message_id} in channel #{channel_id} failed: #{inspect(reason)}")
        :retry
    end
  end

  # Send embed with retry mechanism
  defp send_embed_with_retry(channel_id, embed, context, retries_left) do
    # Add small delay to prevent rate limiting
    Process.sleep(100)
    start_time = System.monotonic_time(:millisecond)

    case send_embed_safe(channel_id, embed) do
      :ok ->
        end_time = System.monotonic_time(:millisecond)
        duration = end_time - start_time

        alias Tft_tracker.Logging.StructuredLogger
        alias Tft_tracker.Monitoring.MetricsCollector

        StructuredLogger.log(:debug, "Successfully sent embed to channel", context, [
          channel_id: channel_id,
          duration_ms: duration
        ])
        MetricsCollector.record_performance("discord_message_send", duration, %{channel_id: channel_id})

      {:error, reason} when retries_left > 0 ->
        alias Tft_tracker.Logging.StructuredLogger

        StructuredLogger.log(:warning, "Failed to send embed, retrying", context, [
          channel_id: channel_id,
          error: reason,
          retries_left: retries_left - 1
        ])

        # Wait before retrying (exponential backoff)
        wait_time = (4 - retries_left) * 1000  # 1s, 2s, 3s
        Process.sleep(wait_time)

        send_embed_with_retry(channel_id, embed, context, retries_left - 1)

      {:error, reason} ->
        end_time = System.monotonic_time(:millisecond)
        duration = end_time - start_time

        alias Tft_tracker.Logging.StructuredLogger
        alias Tft_tracker.Monitoring.MetricsCollector

        StructuredLogger.log(:error, "Failed to send embed after all retries", context, [
          channel_id: channel_id,
          error: reason,
          duration_ms: duration
        ])
        MetricsCollector.record_error(:discord_send_failure, __MODULE__, %{channel_id: channel_id})
    end
  end
  
  defp present_channel_id?(nil), do: false
  defp present_channel_id?(""), do: false
  defp present_channel_id?(_), do: true
  
  defp send_embed_safe(channel_id, embed) do
    channel_id_int = parse_channel_id(channel_id)

    if channel_id_int do
      try do
        Logger.debug("Sending embed to channel #{channel_id_int}")

        # Validate embed before sending
        if embed && is_struct(embed, Nostrum.Struct.Embed) do
          case api().create_message(channel_id_int, embeds: [embed]) do
            {:ok, _message} ->
              :ok
            {:error, %Nostrum.Error.ApiError{} = e} ->
              case e do
                %{status_code: 403} ->
                  {:error, "Missing permissions for channel #{channel_id}"}
                %{status_code: 404} ->
                  {:error, "Channel #{channel_id} not found"}
                %{status_code: 429} ->
                  {:error, "Rate limited for channel #{channel_id}"}
                %{status_code: 500} ->
                  {:error, "Discord server error for channel #{channel_id}"}
                %{status_code: 502} ->
                  {:error, "Discord bad gateway for channel #{channel_id}"}
                _ ->
                  {:error, "API error: #{inspect(e)}"}
              end
            {:error, reason} ->
              {:error, "Discord API error: #{inspect(reason)}"}
          end
        else
          {:error, "Invalid embed structure"}
        end
      rescue
        e in Nostrum.Error.ApiError ->
          case e do
            %{status_code: 403} ->
              {:error, "Missing permissions for channel #{channel_id}"}
            %{status_code: 404} ->
              {:error, "Channel #{channel_id} not found"}
            %{status_code: 429} ->
              {:error, "Rate limited for channel #{channel_id}"}
            _ ->
              {:error, "API error: #{inspect(e)}"}
          end
        e ->
          {:error, "Unexpected error: #{inspect(e)}"}
      end
    else
      {:error, "Could not parse channel ID: #{inspect(channel_id)}"}
    end
  end
  
  defp parse_channel_id(channel_id) when is_integer(channel_id), do: channel_id
  defp parse_channel_id(channel_id) when is_binary(channel_id) do
    case Integer.parse(channel_id) do
      {num, ""} -> num
      _ ->
        Logger.error("Invalid channel ID format: #{inspect(channel_id)}")
        nil
    end
  end
  defp parse_channel_id(_), do: nil

  # Send embed and return message ID for later editing
  defp send_embed_safe_with_message_id(channel_id, embed) do
    channel_id_int = parse_channel_id(channel_id)

    if channel_id_int do
      try do
        Logger.debug("Sending embed to channel #{channel_id_int} with message ID tracking")

        if embed && is_struct(embed, Nostrum.Struct.Embed) do
          case api().create_message(channel_id_int, embeds: [embed]) do
            {:ok, message} ->
              {:ok, message.id}
            {:error, %Nostrum.Error.ApiError{} = e} ->
              case e do
                %{status_code: 403} ->
                  {:error, "Missing permissions for channel #{channel_id}"}
                %{status_code: 404} ->
                  {:error, "Channel #{channel_id} not found"}
                %{status_code: 429} ->
                  {:error, "Rate limited for channel #{channel_id}"}
                _ ->
                  {:error, "API error: #{inspect(e)}"}
              end
            {:error, reason} ->
              {:error, "Discord API error: #{inspect(reason)}"}
          end
        else
          {:error, "Invalid embed structure"}
        end
      rescue
        e in Nostrum.Error.ApiError ->
          case e do
            %{status_code: 403} ->
              {:error, "Missing permissions for channel #{channel_id}"}
            %{status_code: 404} ->
              {:error, "Channel #{channel_id} not found"}
            %{status_code: 429} ->
              {:error, "Rate limited for channel #{channel_id}"}
            _ ->
              {:error, "API error: #{inspect(e)}"}
          end
        e ->
          {:error, "Unexpected error: #{inspect(e)}"}
      end
    else
      {:error, "Could not parse channel ID: #{inspect(channel_id)}"}
    end
  end

  # Replaced in tests.
  defp api(), do: Application.get_env(:tft_tracker, :discord_api, Api)
end
