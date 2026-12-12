defmodule TftTracker.Discord.Commands do
  @moduledoc "All slash commands: registering them at Discord and running them."

  alias Nostrum.Api
  alias TftTracker.Discord.{Command, Commands, Embeds}
  alias TftTracker.Safely
  require Logger

  @commands %{
    "track" => Commands.Track,
    "untrack" => Commands.Untrack,
    "profile" => Commands.Profile,
    "set_channel" => Commands.SetChannel,
    "trackedlist" => Commands.Trackedlist,
    "link" => Commands.Link,
    "addadmin" => Commands.Addadmin,
    "removeadmin" => Commands.Removeadmin,
    "export" => Commands.Export,
    "import" => Commands.Import
  }

  @option_types %{string: 3, user: 6, channel: 7, attachment: 11}
  @reply 4
  @autocomplete_reply 8
  @ephemeral 64

  def all, do: @commands

  @doc """
  Registers the commands in a server. Server commands are available at once, and overwriting
  them every time keeps changed options up to date.
  """
  def register(guild_id) do
    case Api.bulk_overwrite_guild_application_commands(guild_id, definitions()) do
      {:ok, _} ->
        Logger.info("Registered #{map_size(@commands)} commands in server #{guild_id}")

      {:error, reason} ->
        Logger.error("Failed to register commands in server #{guild_id}: #{inspect(reason)}")
    end
  end

  @doc "Removes the global commands of old versions, they would show up twice."
  def clear_global do
    with {:ok, [_ | _]} <- Api.get_global_application_commands(),
         do: Api.bulk_overwrite_global_application_commands([])
  end

  @doc false
  def definitions do
    for {name, module} <- @commands do
      %{
        name: name,
        description: module.description(),
        type: 1,
        options: Enum.map(module.options(), &Map.update!(&1, :type, fn t -> @option_types[t] end))
      }
    end
  end

  @doc "Runs a command. Whatever happens, the user gets an answer."
  def run(interaction) do
    name = interaction.data.name

    case Safely.run("/#{name}", fn -> Map.fetch!(@commands, name).run(interaction) end) do
      :failed ->
        reply(interaction, failure())

      {:later, answer, fun} ->
        if reply(interaction, answer) == :ok do
          case Safely.run("/#{name}", fun) do
            :failed -> edit(interaction, failure())
            answer -> edit(interaction, answer)
          end
        end

      answer ->
        reply(interaction, answer)
    end
  end

  def autocomplete(interaction) do
    name = interaction.data.name

    choices =
      case Safely.run("/#{name} suggestions", fn ->
             apply(Map.fetch!(@commands, name), :autocomplete, [interaction])
           end) do
        :failed -> []
        choices -> choices
      end

    respond(interaction, @autocomplete_reply, %{choices: choices})
  end

  defp failure do
    Command.private(
      Embeds.Reply.error("Something went wrong", "The command failed. Please try again later.")
    )
  end

  defp reply(interaction, answer), do: respond(interaction, @reply, response_data(answer))

  defp respond(interaction, type, data) do
    case Api.create_interaction_response(interaction, %{type: type, data: data}) do
      {:error, reason} ->
        Logger.error("Answer to /#{interaction.data.name} failed: #{inspect(reason)}")
        :error

      _ ->
        :ok
    end
  end

  defp edit(interaction, answer) do
    with {:error, reason} <-
           Api.edit_interaction_response(interaction, Map.delete(answer, :ephemeral)),
         do: Logger.error("Answer to /#{interaction.data.name} failed: #{inspect(reason)}")
  end

  @doc false
  # Discord knows no "ephemeral" key, it needs a flag.
  def response_data(answer) do
    case Map.pop(answer, :ephemeral, false) do
      {true, data} -> Map.put(data, :flags, @ephemeral)
      {false, data} -> data
    end
  end
end
