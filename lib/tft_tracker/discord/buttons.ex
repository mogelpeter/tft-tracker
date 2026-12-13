defmodule TftTracker.Discord.Buttons do
  @moduledoc """
  Buttons below messages. Their id carries all they need, so they keep working after a restart.
  """

  require Logger

  @reply 4
  @ephemeral 64
  @comp "comp:"

  @doc "Components for a message with a Team Planner code."
  def copy_comp(code) do
    button = %{type: 2, style: 2, label: "Copy Comp", custom_id: @comp <> code}
    [%{type: 1, components: [button]}]
  end

  @doc """
  The answer to a click, nil for unknown buttons. Discord cannot write to the clipboard, so
  the code is shown to the user alone, with nothing else that would be copied along.
  """
  def answer(@comp <> code), do: %{type: @reply, data: %{content: code, flags: @ephemeral}}
  def answer(_), do: nil

  def press(%{data: %{custom_id: id}} = interaction) do
    with %{} = answer <- answer(id),
         {:error, reason} <- Nostrum.Api.create_interaction_response(interaction, answer),
         do: Logger.error("Answer to the button #{id} failed: #{inspect(reason)}")
  end
end
