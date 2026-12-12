defmodule TftTracker.Riot.Platform do
  @moduledoc "Riot's game servers and the regional hosts that store their matches."

  @type t :: :br1 | :eun1 | :euw1 | :jp1 | :kr | :la1 | :la2 | :na1 | :oc1 | :tr1 | :ru

  # {id, region, short name (also used by lolchess.gg), description}
  @platforms [
    {:euw1, :europe, "EUW", "Europe West"},
    {:eun1, :europe, "EUNE", "Europe Nordic & East"},
    {:na1, :americas, "NA", "North America"},
    {:kr, :asia, "KR", "Korea"},
    {:jp1, :asia, "JP", "Japan"},
    {:br1, :americas, "BR", "Brazil"},
    {:la1, :americas, "LAN", "Latin America North"},
    {:la2, :americas, "LAS", "Latin America South"},
    {:oc1, :sea, "OCE", "Oceania"},
    {:tr1, :europe, "TR", "Turkey"},
    {:ru, :europe, "RU", "Russia"}
  ]

  @ids Enum.map(@platforms, &elem(&1, 0))
  @by_name Map.new(@ids, &{Atom.to_string(&1), &1})
  @regions Map.new(@platforms, fn {id, region, _, _} -> {id, region} end)
  @labels Map.new(@platforms, fn {id, _, label, _} -> {id, label} end)

  @spec ids() :: [t()]
  def ids, do: @ids

  @doc "Turns stored or user-supplied text into a platform, without creating atoms."
  @spec parse(String.t() | nil) :: t() | nil
  def parse(name), do: @by_name[name]

  @spec label(t()) :: String.t()
  def label(platform), do: Map.fetch!(@labels, platform)

  @spec url(t()) :: String.t()
  def url(platform) when platform in @ids, do: "https://#{platform}.api.riotgames.com"

  @doc "Host of the match history for this platform."
  @spec region_url(t()) :: String.t()
  def region_url(platform),
    do: "https://#{Map.fetch!(@regions, platform)}.api.riotgames.com"

  @doc "Choices for a slash command option."
  def choices do
    for {id, _, label, description} <- @platforms,
        do: %{name: "#{label} (#{description})", value: Atom.to_string(id)}
  end
end
