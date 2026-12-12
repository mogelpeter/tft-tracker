defmodule Tft_tracker.CommandHandler do
  use Nostrum.Consumer
  require Logger

  alias Tft_tracker.Consumer
  alias Tft_tracker.Commands

  @commands %{
    "track" => Commands.Track,
    "untrack" => Commands.Untrack,
    "set_channel" => Commands.SetChannel,
    "trackedlist" => Commands.Trackedlist,
    "profile" => Commands.Profile,
    "link" => Commands.Link,
    "addadmin" => Commands.Addadmin,
    "removeadmin" => Commands.Removeadmin,
    "export" => Commands.Export,
    "import" => Commands.Import
  }

  # Because we're shifting almost all the work of handling commands off to Nosedrum
  # we don't need to do anything more than load our commands, then pass any interaction_create
  # messages off to Nosedrum.Storage.Dispatcher
  def handle_event({:READY, data, _ws_state}), do: Consumer.Ready.handle(data)

  def handle_event({:INTERACTION_CREATE, interaction, _}) do
    case interaction.type do
      4 -> # APPLICATION_COMMAND_AUTOCOMPLETE
        handle_autocomplete(interaction)

      _ ->
        dispatch_command(interaction)
    end
  end

  defp dispatch_command(interaction) do
    case interaction.data do
      %{name: name} when is_binary(name) ->
        case Map.get(@commands, name) do
          nil ->
            Logger.warning("Unknown command: #{name}")
          module ->
            result = module.command(interaction)
            Nostrum.Api.create_interaction_response(interaction, %{
              type: 4,
              data: response_data(result)
            })
        end
      _ ->
        :noop
    end
  end

  @doc false
  # Discord knows no "ephemeral" key, it needs flag 64.
  def response_data(result) do
    case Map.new(result) do
      %{ephemeral: true} = data -> data |> Map.delete(:ephemeral) |> Map.put(:flags, 64)
      data -> data
    end
  end

  defp handle_autocomplete(interaction) do
    choices =
      case interaction.data.name do
        "untrack" -> Commands.Untrack.autocomplete(interaction)
        _ -> []
      end

    Nostrum.Api.create_interaction_response(interaction, %{
      type: 8, # APPLICATION_COMMAND_AUTOCOMPLETE_RESULT
      data: %{choices: choices}
    })
  end
end
