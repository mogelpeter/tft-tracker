defmodule Tft_tracker.Database.Transfer do
  @moduledoc """
  Export and import of everything worth keeping when the bot moves to another server:
  tracked players, alert channels, owners and bot admins. Running games are left out.

  Only the keys listed here are ever read or written, so an import file cannot touch anything else.
  """

  alias Tft_tracker.Types.Platforms

  @format "tft-tracker"
  @version 1

  # {Redis pattern, exact key shape, type}
  @keys [
    {"summoners", ~r/\Asummoners\z/, :set},
    {"bot:admins", ~r/\Abot:admins\z/, :set},
    {"summoner:*:guilds", ~r/\Asummoner:[\w-]+:guilds\z/, :set},
    {"summoner:*:platform", ~r/\Asummoner:[\w-]+:platform\z/, :string},
    {"summoner:*:name", ~r/\Asummoner:[\w-]+:name\z/, :string},
    {"summoner:*:tag", ~r/\Asummoner:[\w-]+:tag\z/, :string},
    {"summoner:*:id", ~r/\Asummoner:[\w-]+:id\z/, :string},
    {"summoner:*:icon_id", ~r/\Asummoner:[\w-]+:icon_id\z/, :string},
    {"guild:*:channel", ~r/\Aguild:\d+:channel\z/, :string},
    {"guild:*:summoner:*:owner", ~r/\Aguild:\d+:summoner:[\w-]+:owner\z/, :string},
    {"guild:*:user:*:summoners", ~r/\Aguild:\d+:user:\d+:summoners\z/, :set}
  ]

  @spec export(GenServer.server()) :: {:ok, String.t()}
  def export(redis) do
    data =
      for {pattern, shape, type} <- @keys,
          key <- Redix.command!(redis, ["KEYS", pattern]),
          key =~ shape,
          into: %{} do
        {key, read(redis, type, key)}
      end

    {:ok, Jason.encode!(%{format: @format, version: @version, data: data}, pretty: true)}
  end

  defp read(redis, :set, key), do: Enum.sort(Redix.command!(redis, ["SMEMBERS", key]))
  defp read(redis, :string, key), do: Redix.command!(redis, ["GET", key])

  @doc """
  Merges a file into the database; imported values win. The whole file is checked first.
  """
  @spec import(GenServer.server(), String.t()) :: {:ok, map()} | {:error, String.t()}
  def import(redis, json) do
    with {:ok, data} <- decode(json),
         {:ok, entries} <- validate(data) do
      if entries != [] do
        Redix.transaction_pipeline!(redis, Enum.map(entries, &write_command/1))
        keep_one_owner(redis, data)
      end

      {:ok,
       %{
         summoners: length(Map.get(data, "summoners", [])),
         channels: Enum.count(Map.keys(data), &String.ends_with?(&1, ":channel")),
         admins: length(Map.get(data, "bot:admins", []))
       }}
    end
  end

  defp decode(json) do
    case Jason.decode(json) do
      {:ok, %{"format" => @format, "version" => @version, "data" => data}} when is_map(data) ->
        {:ok, data}

      _ ->
        {:error, "This is not a TFT Tracker export file."}
    end
  end

  defp validate(data) do
    entries = Enum.map(data, fn {key, value} -> {type_of(key), key, value} end)

    cond do
      not Enum.all?(entries, &valid_entry?/1) ->
        {:error, "The file contains unknown keys or invalid values."}

      not Enum.all?(Map.get(data, "summoners", []), &Map.has_key?(data, "summoner:#{&1}:platform")) ->
        {:error, "A tracked player has no platform."}

      true ->
        {:ok, Enum.reject(entries, &match?({:set, _, []}, &1))}
    end
  end

  defp type_of(key), do: Enum.find_value(@keys, fn {_, shape, type} -> key =~ shape && type end)

  defp valid_entry?({:set, _key, values}),
    do: is_list(values) and Enum.all?(values, &(is_binary(&1) and &1 =~ ~r/\A[\w-]+\z/))

  defp valid_entry?({:string, key, value}) do
    is_binary(value) and
      (not String.ends_with?(key, ":platform") or
         Enum.any?([:br1, :eun1, :euw1, :jp1, :kr, :la1, :la2, :na1, :oc1, :tr1, :ru], fn p ->
           Platforms.valid?(p) and Atom.to_string(p) == value
         end))
  end

  defp valid_entry?(_), do: false

  defp write_command({:set, key, values}), do: ["SADD", key | values]
  defp write_command({:string, key, value}), do: ["SET", key, value]

  # A summoner has one owner per server; drop it from everyone else's list.
  defp keep_one_owner(redis, data) do
    for {key, owner} <- data,
        [_, guild, puuid] <- [Regex.run(~r/\Aguild:(\d+):summoner:([\w-]+):owner\z/, key)],
        list <- Redix.command!(redis, ["KEYS", "guild:#{guild}:user:*:summoners"]),
        list != "guild:#{guild}:user:#{owner}:summoners" do
      Redix.command!(redis, ["SREM", list, puuid])
    end
  end
end
