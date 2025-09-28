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
          case Api.create_message(channel_id_int, embeds: [embed]) do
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
end
