defmodule TftTracker.Discord.Embeds.Reply do
  @moduledoc "Answers to slash commands."

  import Nostrum.Struct.Embed

  alias Nostrum.Struct.{Embed, User}
  alias TftTracker.Discord.{Embeds, Emojis}

  @green 0x79CE4B
  @red 0xBC3D36
  @blue 0x3498DB
  @bright_green 0x00FF00

  def success(title, text), do: build(title, text, @green)
  def error(title, text), do: build(title, text, @red)
  def info(title, text), do: build(title, text, @blue)
  def loading(title, text), do: build("#{Emojis.loading()} #{title}", text, @blue)

  @doc "A single line without title and footer."
  def plain(text), do: put_color(%Embed{description: text}, @bright_green)

  # Discord's limit for a description.
  defp build(title, text, color) do
    %Embed{}
    |> put_title(title)
    |> put_description(String.slice(text, 0, 4096))
    |> put_color(color)
    |> signed()
  end

  def signed(embed) do
    embed
    |> put_footer("TFT Tracker", avatar_url())
    |> put_timestamp(Embeds.Common.now())
  end

  # From the cache: a request per answer would eat into Discord's 3 second window.
  defp avatar_url do
    if user = Nostrum.Cache.Me.get(), do: User.avatar_url(user, "png")
  end
end
