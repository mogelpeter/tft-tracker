defmodule Tft_tracker.AlertsDispatcher do
  require Logger

  alias Nostrum.Api

  @spec dispatch_embed(Nostrum.Struct.Embed.t(), list()) :: term()
  def dispatch_embed(embed, channel_ids) do
    valid_channel_ids = channel_ids
    |> Enum.filter(&present_channel_id?/1)
    
    if Enum.empty?(valid_channel_ids) do
      Logger.warning("No valid channel IDs found to dispatch embed to")
      :no_valid_channels
    else
      Logger.debug("Dispatching embed to #{length(valid_channel_ids)} channels")
      
      Enum.each(valid_channel_ids, fn channel_id ->
        Logger.debug("Dispatching new embed to channel #{channel_id}")
        Task.start(fn -> 
          case send_embed_safe(channel_id, embed) do
            :ok -> 
              Logger.debug("Successfully sent embed to channel #{channel_id}")
            {:error, reason} -> 
              Logger.warning("Failed to send embed to channel #{channel_id}: #{inspect(reason)}")
          end
        end)
      end)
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
        Api.create_message(channel_id_int, embeds: [embed])
        :ok
      rescue
        e in Nostrum.Error.ApiError -> 
          case e do
            %{status_code: 403} -> 
              {:error, "Missing permissions for channel #{channel_id}"}
            %{status_code: 404} -> 
              {:error, "Channel #{channel_id} not found"}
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
