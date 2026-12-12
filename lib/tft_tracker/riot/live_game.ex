defmodule TftTracker.Riot.LiveGame do
  @moduledoc "A running game reported by the spectator API."

  @enforce_keys [:id]
  defstruct [:id, :queue_id, :icon_id]

  @type t :: %__MODULE__{id: String.t(), queue_id: integer() | nil, icon_id: integer() | nil}

  @spec parse(map(), String.t()) :: t()
  def parse(body, puuid) do
    player = Enum.find(body["participants"], %{}, &(&1["puuid"] == puuid))

    %__MODULE__{
      # Same format as the match id, which is how the result is found later.
      id: "#{body["platformId"]}_#{body["gameId"]}",
      queue_id: body["gameQueueConfigId"],
      icon_id: player["profileIconId"]
    }
  end
end
