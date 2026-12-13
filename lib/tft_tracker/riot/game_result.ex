defmodule TftTracker.Riot.GameResult do
  @moduledoc "One player's result, read from a match of the TFT match API."

  alias TftTracker.Riot.{Queue, Rank}

  defstruct [
    :match_id,
    :queue_id,
    :ended_at,
    :set_number,
    :name,
    :tag,
    :placement,
    :last_round,
    :gold_left,
    :level,
    :damage_dealt,
    :partner,
    # The board at the end: champion id and star level.
    :units,
    # Set if the player has no rank yet: games played, nil inside if unknown.
    :placements,
    # League entry after the game and the LP it changed, if known.
    :rank,
    :lp_change
  ]

  @type t :: %__MODULE__{}

  @spec parse(String.t(), map(), String.t()) :: t()
  def parse(match_id, %{"info" => info}, puuid) do
    players = info["participants"]
    player = Enum.find(players, %{}, &(&1["puuid"] == puuid))
    queue_id = info["queueId"] || info["queue_id"]

    %__MODULE__{
      match_id: match_id,
      queue_id: queue_id,
      ended_at: info["game_datetime"],
      set_number: info["tft_set_number"],
      name: player["riotIdGameName"],
      tag: player["riotIdTagline"],
      placement: player["placement"],
      last_round: player["last_round"],
      gold_left: player["gold_left"],
      level: player["level"],
      damage_dealt: player["total_damage_to_players"],
      partner: if(queue_id == Queue.double_up(), do: partner(players, player)),
      units: units(player)
    }
  end

  @spec put_rank(t(), Rank.entry() | nil, integer() | nil) :: t()
  def put_rank(result, rank, lp_change), do: %{result | rank: rank, lp_change: lp_change}

  @doc "Placement as shown in the client: in Double Up two players share one."
  @spec place(t()) :: integer() | nil
  def place(%{placement: placement, queue_id: queue_id}) when is_integer(placement),
    do: if(queue_id == Queue.double_up(), do: div(placement + 1, 2), else: placement)

  def place(_), do: nil

  @spec top_half?(t()) :: boolean()
  def top_half?(%{placement: placement}), do: placement in 1..4

  @doc "Milliseconds since the game ended; a game without a date counts as old."
  @spec age(t()) :: integer()
  def age(%{ended_at: ended_at}), do: System.os_time(:millisecond) - (ended_at || 0)

  defp units(player) do
    for %{"character_id" => id} = unit <- player["units"] || [],
        do: %{id: id, stars: unit["tier"]}
  end

  defp partner(players, player) do
    with %{"riotIdGameName" => name, "riotIdTagline" => tag} <-
           Enum.find(players, &(&1["puuid"] != player["puuid"] and same_team?(&1, player))) do
      "#{name}##{tag}"
    else
      _ -> nil
    end
  end

  defp same_team?(%{"partner_group_id" => a}, %{"partner_group_id" => b}), do: a == b

  # Partners have neighbouring placements: 1-2, 3-4, 5-6, 7-8.
  defp same_team?(%{"placement" => a}, %{"placement" => b}),
    do: div(a + 1, 2) == div(b + 1, 2)

  defp same_team?(_, _), do: false
end
