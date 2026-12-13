defmodule TftTracker.Riot.Champions do
  @moduledoc """
  Names, costs and icons of the champions, from Riot's public Data Dragon (no API key).
  Fetched once per game data version and kept: the data in memory, the icons on disk.
  """

  alias TftTracker.Riot.{Assets, Client}
  require Logger

  @url "https://ddragon.leagueoflegends.com/cdn"
  # A new patch brings new champions; look for it at most this often.
  @refresh_window :timer.hours(1)

  @type champion :: %{name: String.t(), cost: integer(), icon: String.t()}

  @doc "Champions by id. Ids that stay unknown are missing."
  @spec lookup([String.t()]) :: %{String.t() => champion()}
  def lookup(ids) do
    champions = load(Assets.version())

    if Enum.all?(ids, &is_map_key(champions, &1)),
      do: champions,
      else: refresh(champions)
  end

  @doc "Path of the champion's icon file, or nil if it cannot be fetched."
  @spec icon_file(champion()) :: Path.t() | nil
  def icon_file(%{icon: icon}) do
    version = Assets.version()
    path = Path.join([System.tmp_dir!(), "tft_tracker", version, Path.basename(icon)])

    if File.exists?(path),
      do: path,
      else: download("#{@url}/#{version}/img/tft-champion/#{URI.encode(icon)}", path)
  end

  defp refresh(champions) do
    with {:allow, _} <- Hammer.check_rate("champions:refresh", @refresh_window, 1),
         {:ok, version} <- Client.ddragon_version() do
      Assets.put_version(version)
      load(version)
    else
      _ -> champions
    end
  end

  defp load(version) do
    with nil <- :persistent_term.get({__MODULE__, version}, nil),
         {:ok, %{status: 200, body: %{"data" => data}}} <-
           Client.static("#{@url}/#{version}/data/en_US/tft-champion.json") do
      champions =
        for {_, %{"id" => id, "name" => name, "image" => %{"icon" => icon}} = entry} <- data,
            into: %{},
            do: {id, %{name: name, cost: entry["tier"], icon: icon}}

      :persistent_term.put({__MODULE__, version}, champions)
      champions
    else
      %{} = champions ->
        champions

      other ->
        Logger.warning("Champion data #{version} is not readable: #{inspect(other, limit: 5)}")
        %{}
    end
  end

  defp download(url, path) do
    case Client.static(url, decode_body: false) do
      {:ok, %{status: 200, body: body}} when is_binary(body) ->
        # Renamed into place, so another process never reads half a file.
        partial = "#{path}.#{System.unique_integer([:positive])}"
        File.mkdir_p!(Path.dirname(path))
        File.write!(partial, body)
        File.rename!(partial, path)
        path

      other ->
        Logger.warning("Icon #{url} is not available: #{inspect(other, limit: 5)}")
        nil
    end
  end
end
