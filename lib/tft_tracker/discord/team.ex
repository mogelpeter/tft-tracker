defmodule TftTracker.Discord.Team do
  @moduledoc """
  The team of a result as one picture (ImageMagick): champion icons framed in the color of
  their cost, with their stars below. An embed cannot hold several pictures of its own.
  The names are listed in text as well: the picture has none, and a result is never held up
  by it. A button gives the Team Planner code of the team.
  """

  import Nostrum.Struct.Embed

  alias Nostrum.Struct.Embed
  alias TftTracker.Discord.Buttons
  alias TftTracker.Riot.{Champions, GameResult, TeamPlanner}
  require Logger

  @file_name "team.png"
  # Discord scales the picture to the width of the embed: more columns, smaller icons. The
  # width is the same for every team, and with it the size of the icons.
  @columns 8
  @gap 8
  @tile 128
  @frame 4
  @tile_height 164
  @star_radius 16
  @star_spacing 32
  @cost_colors %{1 => "#9AA4AF", 2 => "#11B288", 3 => "#207AC7", 4 => "#C440DA", 5 => "#FFB93B"}
  @star_colors %{1 => "#CD7F32", 2 => "#D8DEE4", 3 => "#FFD700"}

  @doc "Returns the embed, and the files and buttons to send with it."
  @spec attach(Embed.t(), GameResult.t()) :: {Embed.t(), keyword()}
  def attach(embed, %{units: units}) when units in [nil, []], do: {embed, []}

  def attach(embed, %{units: units, set_number: set}) do
    team = team(units)
    embed = put_list(embed, team)

    case render(team) do
      {:ok, png} ->
        files = [%{name: @file_name, body: png}]

        {put_image(embed, "attachment://#{@file_name}"),
         [files: files] ++ buttons(set, units, team)}

      :error ->
        {embed, buttons(set, units, team)}
    end
  end

  defp buttons(set, units, team) do
    ids = Enum.map(team, & &1.id)

    case set && units != [] &&
           safely("Team Planner code", nil, fn -> TeamPlanner.code(set, ids) end) do
      code when is_binary(code) -> [components: Buttons.copy_comp(code)]
      _ -> []
    end
  end

  # By cost, the most expensive first.
  defp team(units) do
    champions = safely("Champion data", %{}, fn -> Champions.lookup(Enum.map(units, & &1.id)) end)

    units
    |> Enum.map(fn %{id: id, stars: stars} ->
      champion = champions[id]

      %{
        id: id,
        name: if(champion, do: champion.name, else: name_from_id(id)),
        cost: if(champion, do: champion.cost, else: 0),
        stars: stars || 1,
        icon: champion && safely("Icon of #{id}", nil, fn -> Champions.icon_file(champion) end)
      }
    end)
    |> Enum.sort_by(&{-&1.cost, &1.name})
  end

  # "DA_Seraphine19_Indie" -> "Seraphine"
  defp name_from_id(id) do
    id
    |> String.split("_")
    |> Enum.reject(&(&1 =~ ~r/^(DA|TFT\d*|\d+)$/))
    |> List.first(id)
    |> String.replace(~r/\d+$/, "")
  end

  defp put_list(embed, team) do
    text = Enum.map_join(team, ", ", & &1.name)
    put_field(embed, "Team", String.slice(text, 0, 1024))
  end

  defp render(team) do
    if Enum.any?(team, & &1.icon),
      do: safely("Team picture", :error, fn -> convert(team) end),
      else: :error
  end

  defp convert(team) do
    rows = ceil(length(team) / @columns)
    width = @columns * @tile + (@columns - 1) * @gap
    height = rows * @tile_height + (rows - 1) * @gap

    tiles =
      team
      |> Enum.with_index()
      |> Enum.flat_map(fn {unit, index} ->
        x = rem(index, @columns) * (@tile + @gap)
        y = div(index, @columns) * (@tile_height + @gap)
        tile(unit, x, y)
      end)

    args = ["-size", "#{width}x#{height}", "xc:none"] ++ tiles ++ ["png:-"]

    case System.cmd("convert", args) do
      {png, 0} ->
        {:ok, png}

      {_, status} ->
        Logger.warning("Team picture: convert ended with status #{status}")
        :error
    end
  end

  defp tile(unit, x, y) do
    inner = @tile - 2 * @frame
    color = Map.get(@cost_colors, unit.cost, "#FFB93B")
    frame = "rectangle #{x},#{y} #{x + @tile - 1},#{y + @tile - 1}"

    icon =
      if unit.icon,
        do: [
          "(",
          unit.icon,
          "-resize",
          "#{inner}x#{inner}!",
          ")",
          "-geometry",
          "+#{x + @frame}+#{y + @frame}",
          "-composite"
        ],
        else: []

    ["-stroke", "none", "-fill", color, "-draw", frame] ++ icon ++ stars(unit.stars, x, y)
  end

  defp stars(count, x, y) do
    left = x + div(@tile, 2) - (count - 1) * div(@star_spacing, 2)
    middle = y + @tile + div(@tile_height - @tile, 2)
    polygons = Enum.map(0..(count - 1), &star(left + &1 * @star_spacing, middle))

    ["-fill", Map.get(@star_colors, count, "#7FE7FF"), "-stroke", "#000000", "-strokewidth", "1"] ++
      Enum.flat_map(polygons, &["-draw", &1])
  end

  defp star(center_x, center_y) do
    points =
      Enum.map_join(0..9, " ", fn point ->
        radius = if rem(point, 2) == 0, do: @star_radius, else: @star_radius * 0.42
        angle = :math.pi() * (point / 5 - 0.5)
        x = Float.round(center_x + radius * :math.cos(angle), 1)
        y = Float.round(center_y + radius * :math.sin(angle), 1)
        "#{x},#{y}"
      end)

    "polygon " <> points
  end

  defp safely(label, fallback, fun) do
    fun.()
  rescue
    error ->
      Logger.warning("#{label} failed: #{Exception.message(error)}")
      fallback
  end
end
