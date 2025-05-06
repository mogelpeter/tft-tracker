defmodule Tft_tracker.Structs.GameResults do
alias Tft_tracker.Structs.GameResults

  defstruct [
    :game_id,
    :queue_id,
    :last_round,
    :gold_left,
    :damage_dealt,
    :time_eliminated,
    :placement,
    :set_number,
    :partner_name,       # Name des Partners im Double Up Modus
    :rank_tier,          # z.B. "GOLD", "PLATINUM"
    :rank_division,      # z.B. "I", "II", "III", "IV"
    :lp,                 # Aktuelle LP
    :lp_change,          # LP Änderung durch das Spiel
    :wins,               # Anzahl Ranked Wins 
    :losses              # Anzahl Ranked Losses
  ]

  @type game_id :: String.t() | nil

  @type last_round :: integer() | nil

  @type gold_left :: integer() | nil

  @type time_eliminated :: float() | nil

  @type damage_dealt :: integer() | nil

  @type queue_id :: integer() | nil

  @type placement :: integer() | nil

  @type set_number :: String.t() | nil
  
  @type partner_name :: String.t() | nil
  
  @type rank_tier :: String.t() | nil
  
  @type rank_division :: String.t() | nil
  
  @type lp :: integer() | nil
  
  @type lp_change :: integer() | nil

  @type wins :: integer() | nil
  
  @type losses :: integer() | nil

  @type t :: %__MODULE__{
    game_id: game_id(),
    queue_id: queue_id(),
    last_round: last_round(),
    damage_dealt: damage_dealt(),
    gold_left: gold_left(),
    time_eliminated: float(),
    placement: placement(),
    set_number: set_number(),
    partner_name: partner_name(),
    rank_tier: rank_tier(),
    rank_division: rank_division(),
    lp: lp(),
    lp_change: lp_change(),
    wins: wins(),
    losses: losses()
  }

  @spec parse_from_body_response(map(), String.t()) :: GameResults.t()
  def parse_from_body_response(body, puuid) do
    participant = get_participant_info(body, puuid)
    partner_name = get_partner_name(body, puuid, body["info"]["queueId"])
    
    %GameResults{
      game_id: body["info"]["gameId"],
      queue_id: body["info"]["queueId"],
      last_round: participant["last_round"],
      damage_dealt: participant["total_damage_to_players"],
      gold_left: participant["gold_left"],
      time_eliminated: participant["time_eliminated"],
      placement: participant["placement"],
      set_number: body["info"]["tft_set_number"],
      partner_name: partner_name
    }
  end

  @spec get_participant_info(map(), String.t()) :: map()
  defp get_participant_info(body, puuid) do
    body["info"]["participants"]
    |> Enum.find(fn participant -> participant["puuid"] == puuid end)
  end
  
  @spec get_partner_name(map(), String.t(), integer()) :: String.t() | nil
  defp get_partner_name(body, puuid, 1160) do
    # Verbesserte Double Up Partner-Erkennung
    require Logger
    
    participants = body["info"]["participants"]
    own_participant = Enum.find(participants, fn p -> p["puuid"] == puuid end)
    
    case own_participant do
      nil -> 
        Logger.warning("Couldn't find participant with puuid #{puuid} in match data", [])
        nil
      participant ->
        # Im Double Up Modus haben wir mehrere Möglichkeiten, den Partner zu finden
        # 1. Über die companion location (Teams teilen die gleiche Location)
        # 2. Über die Platzierung (Partner haben immer aufeinanderfolgende Platzierungen)
        
        # Methode 1: Companion Location
        own_location = participant["companion"]["location"]
        partner_by_location = Enum.find(participants, fn p -> 
          p["puuid"] != puuid && p["companion"]["location"] == own_location
        end)
        
        # Methode 2: Basierend auf Platzierung (1-2, 3-4, 5-6, 7-8 sind Partner)
        own_placement = participant["placement"]
        expected_partner_placement = case own_placement do
          1 -> 2
          2 -> 1
          3 -> 4
          4 -> 3
          5 -> 6
          6 -> 5
          7 -> 8
          8 -> 7
          _ -> nil
        end
        
        partner_by_placement = Enum.find(participants, fn p ->
          p["puuid"] != puuid && p["placement"] == expected_partner_placement
        end)
        
        # Verwende den Partner, den wir gefunden haben (Priorität: Platzierung)
        partner = partner_by_placement || partner_by_location
        
        case partner do
          nil -> 
            Logger.warning("Couldn't find partner for participant with puuid #{puuid}", [])
            nil
          partner_info -> 
            case Tft_tracker.HttpClient.get_gametag_from_puuid(partner_info["puuid"]) do
              %{game_name: name, tag_line: tag} -> "#{name}##{tag}"
              _ -> 
                # Fallback: Versuche Namen aus den Match-Daten zu extrahieren
                partner_info["name"] || nil
            end
        end
    end
  end
  
  defp get_partner_name(_body, _puuid, _queue_id), do: nil
  
  @spec update_with_rank_info(GameResults.t(), map(), integer()) :: GameResults.t()
  def update_with_rank_info(game_results, rank_data, lp_change) do
    %GameResults{
      game_results |
      rank_tier: rank_data["tier"],
      rank_division: rank_data["rank"],
      lp: rank_data["leaguePoints"],
      lp_change: lp_change,
      wins: rank_data["wins"],
      losses: rank_data["losses"]
    }
  end
end
