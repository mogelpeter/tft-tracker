defmodule TftTracker.Riot.TeamPlanner do
  @moduledoc """
  Codes for the Team Planner of the game client: "02", ten champions of three hex digits
  ("000" is an empty slot) and the set. Riot publishes neither the format nor, for set 19, the
  champion numbers; they come from MetaTFT's public lookup file.
  """

  alias TftTracker.Riot.Client
  require Logger

  @slots 10
  # A new champion is missing from the kept codes; look for it at most this often.
  @refresh_window :timer.hours(1)

  @doc """
  Code for the champions, the first ten if there are more. Nil if none of them is known.
  """
  @spec code(integer(), [String.t()]) :: String.t() | nil
  def code(set, ids) do
    codes = codes(set, ids)

    case for(id <- Enum.uniq(ids), code = codes[id], do: code) |> Enum.take(@slots) do
      [] ->
        nil

      team ->
        "02" <>
          Enum.join(team) <> String.duplicate("000", @slots - length(team)) <> "TFTSet#{set}"
    end
  end

  # Champion id to code. Only the codes are kept: the file is large.
  defp codes(set, ids) do
    case :persistent_term.get({__MODULE__, set}, nil) do
      nil ->
        fetch(set, %{})

      codes ->
        if Enum.all?(ids, &is_map_key(codes, &1)) or not refresh?(),
          do: codes,
          else: fetch(set, codes)
    end
  end

  defp refresh?,
    do: match?({:allow, _}, Hammer.check_rate("team_planner:refresh", @refresh_window, 1))

  defp fetch(set, previous) do
    with url = "https://data.metatft.com/lookups/TFTSet#{set}_latest_en_us.json",
         {:ok, %{status: 200, body: %{"units" => units}}} <- Client.static(url),
         codes =
           for(
             %{"apiName" => id, "code" => <<_::binary-size(3)>> = code} <- units,
             into: %{},
             do: {id, code}
           ),
         true <- codes != %{} do
      :persistent_term.put({__MODULE__, set}, codes)
      codes
    else
      other ->
        Logger.warning("No Team Planner codes for set #{set}: #{inspect(other, limit: 5)}")
        previous
    end
  end
end
