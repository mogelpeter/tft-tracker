defmodule TftTracker.Discord.Messages do
  @moduledoc """
  Posts and edits channel messages. Short failures are retried here; what still fails is
  returned, so the caller can try again later. Messages Discord refuses for good (no
  permission, channel or message deleted) are logged and dropped.
  """

  alias Nostrum.Struct.Embed
  require Logger

  @type channel_id :: integer()
  @type message :: {channel_id(), message_id :: integer()}

  @attempts 3
  @retry_delay 1_000
  @permanent 400..404

  @doc "Returns the sent messages and the channels worth another try."
  @spec post([channel_id()], Embed.t()) :: {[message()], [channel_id()]}
  def post([], _embed) do
    Logger.warning("No alert channel set, use /set_channel")
    {[], []}
  end

  def post(channel_ids, embed) do
    results =
      for channel_id <- Enum.uniq(channel_ids) do
        request = fn -> api().create_message(channel_id, embeds: [embed]) end
        {channel_id, attempt("Message to channel #{channel_id}", request, @attempts)}
      end

    {for({channel_id, {:ok, message}} <- results, do: {channel_id, message.id}),
     for({channel_id, :retry} <- results, do: channel_id)}
  end

  @doc "Returns the messages worth another try."
  @spec edit([message()], Embed.t()) :: [message()]
  def edit(messages, embed) do
    Enum.filter(messages, fn {channel_id, message_id} ->
      request = fn -> api().edit_message(channel_id, message_id, embeds: [embed]) end
      attempt("Edit in channel #{channel_id}", request, @attempts) == :retry
    end)
  end

  defp attempt(label, request, attempts) do
    case run(request) do
      {:ok, message} ->
        {:ok, message}

      {:error, %{status_code: status} = error} when status in @permanent ->
        Logger.error("#{label} refused (#{status}): #{inspect(error)}#{hint(status)}")
        :refused

      {:error, reason} when attempts > 1 ->
        Logger.warning("#{label} failed, trying again: #{inspect(reason)}")
        Process.sleep(Application.get_env(:tft_tracker, :discord_retry_delay, @retry_delay))
        attempt(label, request, attempts - 1)

      {:error, reason} ->
        Logger.error("#{label} failed: #{inspect(reason)}")
        :retry
    end
  end

  # Nostrum's rate limiter exits the caller when a request times out.
  defp run(request) do
    request.()
  catch
    kind, reason -> {:error, {kind, reason}}
  end

  defp hint(403), do: ". The bot needs View Channel, Send Messages and Embed Links there"
  defp hint(_), do: ""

  # Replaced in tests.
  defp api, do: Application.get_env(:tft_tracker, :discord_api, Nostrum.Api)
end
