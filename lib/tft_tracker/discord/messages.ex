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
  @typedoc "`:files` and `:components` sent with an embed."
  @type extras :: keyword()

  @attempts 3
  @retry_delay 1_000
  @permanent 400..404

  @doc "Returns the sent messages and the channels worth another try."
  @spec post([channel_id()], Embed.t(), extras()) :: {[message()], [channel_id()]}
  def post(channel_ids, embed, extras \\ [])

  def post([], _embed, _extras) do
    Logger.warning("No alert channel set, use /set_channel")
    {[], []}
  end

  def post(channel_ids, embed, extras) do
    results =
      for channel_id <- Enum.uniq(channel_ids) do
        request = &api().create_message(channel_id, &1)
        {channel_id, send_embed("Message to channel #{channel_id}", request, embed, extras)}
      end

    {for({channel_id, {:ok, message}} <- results, do: {channel_id, message.id}),
     for({channel_id, :retry} <- results, do: channel_id)}
  end

  @doc "Returns the messages worth another try."
  @spec edit([message()], Embed.t(), extras()) :: [message()]
  def edit(messages, embed, extras \\ []) do
    Enum.filter(messages, fn {channel_id, message_id} ->
      request = &api().edit_message(channel_id, message_id, &1)
      send_embed("Edit in channel #{channel_id}", request, embed, extras) == :retry
    end)
  end

  # A channel without Attach Files still gets the message, only without its picture.
  defp send_embed(label, request, embed, extras) do
    result = attempt(label, fn -> request.([embeds: [embed]] ++ extras) end, @attempts)

    if result == :refused and Keyword.has_key?(extras, :files),
      do: send_embed(label, request, %{embed | image: nil}, Keyword.delete(extras, :files)),
      else: result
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

  defp hint(403),
    do: ". The bot needs View Channel, Send Messages, Embed Links and Attach Files there"

  defp hint(_), do: ""

  # Replaced in tests.
  defp api, do: Application.get_env(:tft_tracker, :discord_api, Nostrum.Api)
end
