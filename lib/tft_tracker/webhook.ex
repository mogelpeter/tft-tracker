defmodule TftTracker.Webhook do
  @moduledoc """
  Optional messages for the operator through a Discord webhook (`WEBHOOK`). Sending happens in
  the background and never affects the caller.
  """
  require Logger

  # A fault that repeats every round is reported once per window.
  @error_window :timer.minutes(10)

  def error(title, details) do
    case Hammer.check_rate("webhook:#{title}", @error_window, 1) do
      {:allow, _} -> deliver("🚨 #{title}", details, 0xFF0000)
      _ -> :ok
    end
  end

  def info(title, details), do: deliver("ℹ️ #{title}", details, 0x00FF00)
  def audit(title, details), do: deliver("🗃️ #{title}", details, 0x0099FF)

  defp deliver(title, details, color) do
    url = Application.get_env(:tft_tracker, :webhook_url)

    if url not in [nil, ""] do
      embed = %{
        title: title,
        description: String.slice(details, 0, 2000),
        color: color,
        timestamp: DateTime.to_iso8601(DateTime.utc_now())
      }

      Task.start(fn -> send_embed(url, embed) end)
    end

    :ok
  end

  defp send_embed(url, embed) do
    # :transient also retries a POST, and Req honours Retry-After.
    case Req.post(url,
           json: %{username: "TFT Tracker Monitor", embeds: [embed]},
           retry: :transient
         ) do
      {:ok, %{status: status}} when status in 200..299 -> :ok
      {:ok, %{status: status}} -> Logger.warning("Webhook answered with status #{status}")
      {:error, reason} -> Logger.warning("Webhook failed: #{inspect(reason)}")
    end
  end
end
