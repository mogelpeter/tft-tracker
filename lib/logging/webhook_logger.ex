defmodule Tft_tracker.Logging.WebhookLogger do
  @moduledoc """
  Module for sending critical logs and alerts to Discord via webhook.
  Used for monitoring database operations, errors, and system events.
  """
  require Logger
  alias Tft_tracker.HttpClient

  @max_message_length 2000
  @retry_attempts 3
  @retry_delay_ms 1000

  @doc """
  Send a critical error message to Discord webhook
  """
  @spec send_error(String.t(), map()) :: :ok | {:error, String.t()}
  def send_error(message, metadata \\ %{}) do
    embed = create_error_embed(message, metadata)
    send_webhook([embed])
  end

  @doc """
  Send a warning message to Discord webhook
  """
  @spec send_warning(String.t(), map()) :: :ok | {:error, String.t()}
  def send_warning(message, metadata \\ %{}) do
    embed = create_warning_embed(message, metadata)
    send_webhook([embed])
  end

  @doc """
  Send a database operation alert to Discord webhook
  """
  @spec send_database_alert(String.t(), String.t(), map()) :: :ok | {:error, String.t()}
  def send_database_alert(operation, details, metadata \\ %{}) do
    embed = create_database_embed(operation, details, metadata)
    send_webhook([embed])
  end

  @doc """
  Send a system info message to Discord webhook
  """
  @spec send_info(String.t(), map()) :: :ok | {:error, String.t()}
  def send_info(message, metadata \\ %{}) do
    embed = create_info_embed(message, metadata)
    send_webhook([embed])
  end

  @doc """
  Send a database protection alert when dangerous operations are blocked
  """
  @spec send_protection_alert(String.t(), String.t(), map()) :: :ok | {:error, String.t()}
  def send_protection_alert(operation, reason, metadata \\ %{}) do
    embed = create_protection_embed(operation, reason, metadata)
    send_webhook([embed])
  end

  # Private helper functions

  defp create_error_embed(message, metadata) do
    %{
      title: "🚨 Critical Error",
      description: truncate_message(message),
      color: 0xFF0000, # Red
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      fields: create_metadata_fields(metadata),
      footer: %{
        text: "TFT Tracker Error Monitor",
        icon_url: "https://cdn.discordapp.com/emojis/1234567890123456789.png"
      }
    }
  end

  defp create_warning_embed(message, metadata) do
    %{
      title: "⚠️ Warning",
      description: truncate_message(message),
      color: 0xFFA500, # Orange
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      fields: create_metadata_fields(metadata),
      footer: %{
        text: "TFT Tracker Warning Monitor"
      }
    }
  end

  defp create_database_embed(operation, details, metadata) do
    %{
      title: "🗃️ Database Operation",
      description: "**Operation:** #{operation}\\n**Details:** #{truncate_message(details)}",
      color: 0x0099FF, # Blue
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      fields: create_metadata_fields(metadata),
      footer: %{
        text: "TFT Tracker Database Monitor"
      }
    }
  end

  defp create_info_embed(message, metadata) do
    %{
      title: "ℹ️ System Info",
      description: truncate_message(message),
      color: 0x00FF00, # Green
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      fields: create_metadata_fields(metadata),
      footer: %{
        text: "TFT Tracker Info Monitor"
      }
    }
  end

  defp create_protection_embed(operation, reason, metadata) do
    %{
      title: "🛡️ Database Protection Alert",
      description: "**Blocked Operation:** #{operation}\\n**Reason:** #{truncate_message(reason)}",
      color: 0xFF6600, # Orange-red
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      fields: create_metadata_fields(metadata),
      footer: %{
        text: "TFT Tracker Protection System"
      }
    }
  end

  defp create_metadata_fields(metadata) when map_size(metadata) == 0, do: []
  defp create_metadata_fields(metadata) do
    metadata
    |> Enum.take(10) # Limit to 10 fields to avoid Discord limits
    |> Enum.map(fn {key, value} ->
      %{
        name: String.capitalize(to_string(key)),
        value: truncate_field_value(format_value(value)),
        inline: true
      }
    end)
  end

  defp truncate_message(message) when byte_size(message) <= @max_message_length do
    message
  end
  defp truncate_message(message) do
    binary_part(message, 0, @max_message_length - 3) <> "..."
  end

  defp format_value(value) when is_binary(value), do: value
  defp format_value(value) when is_number(value), do: to_string(value)
  defp format_value(value) when is_atom(value), do: to_string(value)
  defp format_value(value) when is_map(value) do
    # Format maps as key-value pairs
    value
    |> Enum.map(fn {k, v} -> "#{k}: #{format_simple_value(v)}" end)
    |> Enum.join(", ")
  end
  defp format_value(value) when is_list(value) do
    # Format lists as comma-separated values
    value
    |> Enum.map(&format_simple_value/1)
    |> Enum.join(", ")
  end
  defp format_value(value), do: inspect(value)

  # Helper for formatting simple values within maps/lists
  defp format_simple_value(value) when is_binary(value), do: value
  defp format_simple_value(value) when is_number(value), do: to_string(value)
  defp format_simple_value(value) when is_atom(value), do: to_string(value)
  defp format_simple_value(value), do: inspect(value)

  defp truncate_field_value(value) when byte_size(value) <= 1024, do: value
  defp truncate_field_value(value) do
    binary_part(value, 0, 1021) <> "..."
  end

  defp send_webhook(embeds) do
    webhook_url = Application.get_env(:tft_tracker, :webhook_url)

    if webhook_url && webhook_url != "" do
      send_webhook_with_retry(webhook_url, embeds, @retry_attempts)
    else
      Logger.warning("Webhook URL not configured, skipping webhook notification")
      {:error, "webhook_not_configured"}
    end
  end

  defp send_webhook_with_retry(_webhook_url, _embeds, 0) do
    Logger.error("Failed to send webhook after all retry attempts")
    {:error, "max_retries_exceeded"}
  end

  defp send_webhook_with_retry(webhook_url, embeds, attempts_left) do
    payload = %{
      embeds: embeds,
      username: "TFT Tracker Monitor",
      avatar_url: "https://cdn.discordapp.com/avatars/1234567890123456789/avatar.png"
    }

    headers = [
      {"Content-Type", "application/json"}
    ]

    case Req.post(webhook_url, json: payload, headers: headers, receive_timeout: 10_000) do
      {:ok, %{status: status}} when status in 200..299 ->
        Logger.debug("Webhook sent successfully")
        :ok

      {:ok, %{status: 429, headers: response_headers}} ->
        # Rate limited, extract retry-after header
        retry_after = get_retry_after(response_headers)
        Logger.warning("Webhook rate limited, retrying after #{retry_after}ms")
        Process.sleep(retry_after)
        send_webhook_with_retry(webhook_url, embeds, attempts_left - 1)

      {:ok, %{status: status, body: body}} ->
        Logger.error("Webhook failed with status #{status}: #{inspect(body)}")
        if attempts_left > 1 do
          Process.sleep(@retry_delay_ms)
          send_webhook_with_retry(webhook_url, embeds, attempts_left - 1)
        else
          {:error, "webhook_failed_#{status}"}
        end

      {:error, reason} ->
        Logger.error("Webhook request failed: #{inspect(reason)}")
        if attempts_left > 1 do
          Process.sleep(@retry_delay_ms)
          send_webhook_with_retry(webhook_url, embeds, attempts_left - 1)
        else
          {:error, "request_failed"}
        end
    end
  end

  defp get_retry_after(headers) do
    case List.keyfind(headers, "retry-after", 0) do
      {"retry-after", value} ->
        case Integer.parse(value) do
          {seconds, _} -> seconds * 1000
          _ -> @retry_delay_ms
        end
      _ -> @retry_delay_ms
    end
  end
end