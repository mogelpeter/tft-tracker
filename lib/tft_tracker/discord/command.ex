defmodule TftTracker.Discord.Command do
  @moduledoc """
  A slash command.

  `run/1` returns the answer: `:embeds`, `:content`, `:files` and `:ephemeral` (only visible to
  the user). Discord wants an answer within 3 seconds, so anything that waits for Riot returns
  `{:later, answer, fun}`: the answer is shown at once and then replaced by the result of `fun`.
  """

  @type answer :: %{
          optional(:embeds) => [Nostrum.Struct.Embed.t()],
          optional(:content) => String.t(),
          optional(:files) => [map()],
          optional(:ephemeral) => boolean()
        }

  @callback description() :: String.t()
  @callback options() :: [map()]
  @callback run(Nostrum.Struct.Interaction.t()) :: answer() | {:later, answer(), (-> answer())}
  @callback autocomplete(Nostrum.Struct.Interaction.t()) :: [map()]
  @optional_callbacks autocomplete: 1

  @doc "Options the user filled in, by name."
  @spec options(Nostrum.Struct.Interaction.t()) :: %{String.t() => term()}
  def options(interaction), do: Map.new(interaction.data.options || [], &{&1.name, &1.value})

  def public(embed), do: %{embeds: [embed]}
  def private(embed), do: %{embeds: [embed], ephemeral: true}
end
