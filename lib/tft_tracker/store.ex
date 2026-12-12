defmodule TftTracker.Store do
  @moduledoc """
  Everything the bot remembers, kept in Redis.

  The functions raise if Redis fails. "Nothing stored" and "Redis is down" therefore never look
  the same, and nobody stops tracking a player because of a short outage. Redix reconnects on
  its own.

  Keys:

      summoners                                     set of tracked PUUIDs
      bot:admins                                    set of Discord user ids
      guild:<guild>:channel                         alert channel
      guild:<guild>:summoner:<puuid>:owner          member who tracks the player
      guild:<guild>:user:<user>:summoners           set of PUUIDs of a member
      summoner:<puuid>:{platform,name,tag,icon_id}  player data
      summoner:<puuid>:guilds                       set of servers that track the player
      summoner:<puuid>:history                      see `Tracking.MatchHistory`
      summoner:<puuid>:reported                     set of games the live alert finished
      summoner:<puuid>:game:<game>:{pregame,postgame}_rank
      game:<puuid>:<game>:{meta,messages}           announced games waiting for a result
  """

  alias TftTracker.Riot.Platform
  alias TftTracker.Store.Transfer
  require Logger

  @conn TftTracker.Redis
  @day 86_400

  @type puuid :: String.t()
  @type snowflake :: integer() | String.t()
  @type player :: %{
          puuid: puuid(),
          platform: Platform.t(),
          name: String.t() | nil,
          tag: String.t() | nil,
          icon_id: String.t() | nil
        }

  def child_spec(_), do: %{id: __MODULE__, start: {__MODULE__, :start_link, []}}

  def start_link do
    options = [
      host: Application.fetch_env!(:tft_tracker, :redis_host),
      port: String.to_integer(Application.fetch_env!(:tft_tracker, :redis_port)),
      name: @conn,
      sync_connect: true
    ]

    with {:ok, pid} <- Redix.start_link(options) do
      # A read-only replica accepts the connection but none of our data.
      case Redix.command(pid, ["SET", "tft_tracker:write_test", "1", "EX", "1"]) do
        {:ok, "OK"} ->
          {:ok, pid}

        {:error, reason} ->
          Logger.error("Redis cannot be written to, check REDIS_HOST: #{inspect(reason)}")
          Redix.stop(pid)
          {:error, reason}
      end
    end
  end

  # -- Players

  @spec players() :: [puuid()]
  def players, do: command(["SMEMBERS", "summoners"])

  @doc "Data of a tracked player, nil if nobody tracks them."
  @spec player(puuid()) :: player() | nil
  def player(puuid) do
    [platform, name, tag, icon_id] =
      command([
        "MGET" | for(field <- ~w(platform name tag icon_id), do: player_key(puuid, field))
      ])

    if platform = Platform.parse(platform),
      do: %{puuid: puuid, platform: platform, name: name, tag: tag, icon_id: icon_id}
  end

  @doc """
  Starts tracking a player for a member of a server.

  Options: `:transfer` takes the player from another member, `:limit` is the number of players
  the member may have.
  """
  @spec register(player(), snowflake(), snowflake(), keyword()) ::
          :ok | {:error, :owned_by_other | :limit_reached}
  def register(player, guild_id, user_id, opts \\ []) do
    user_id = to_string(user_id)
    puuid = player.puuid

    # Checks and writes belong together, otherwise two members can claim the same player.
    locked(fn ->
      owner = owner(puuid, guild_id)
      others = user_players(user_id, guild_id) -- [puuid]

      cond do
        owner not in [nil, user_id] and not Keyword.get(opts, :transfer, false) ->
          {:error, :owned_by_other}

        length(others) >= Keyword.get(opts, :limit, :infinity) ->
          {:error, :limit_reached}

        true ->
          transaction([
            ["SET", player_key(puuid, "platform"), player.platform],
            ["SET", player_key(puuid, "name"), player.name],
            ["SET", player_key(puuid, "tag"), player.tag],
            ["SET", player_key(puuid, "icon_id"), player.icon_id],
            ["SADD", player_key(puuid, "guilds"), guild_id],
            ["SREM", user_key(guild_id, owner), puuid],
            ["SET", owner_key(guild_id, puuid), user_id],
            ["SADD", user_key(guild_id, user_id), puuid],
            ["SADD", "summoners", puuid]
          ])

          :ok
      end
    end)
  end

  @doc "Stops tracking on one server. `:removed` means no other server tracks the player."
  @spec unregister(puuid(), snowflake()) :: :ok | :removed | {:error, :not_tracked}
  def unregister(puuid, guild_id) do
    locked(fn ->
      if command(["SREM", player_key(puuid, "guilds"), guild_id]) == 0 do
        {:error, :not_tracked}
      else
        transaction([
          ["SREM", user_key(guild_id, owner(puuid, guild_id)), puuid],
          ["DEL", owner_key(guild_id, puuid)]
        ])

        if guilds(puuid) == [] do
          command(["SREM", "summoners", puuid])
          delete_player_keys(puuid)
          :removed
        else
          :ok
        end
      end
    end)
  end

  @doc "Removes what a worker may have written while its player was being removed."
  @spec forget(puuid()) :: :ok
  def forget(puuid) do
    locked(fn ->
      if command(["SISMEMBER", "summoners", puuid]) == 0, do: delete_player_keys(puuid)
      :ok
    end)
  end

  @spec update_profile(puuid(), keyword()) :: :ok
  def update_profile(puuid, fields) do
    for {field, value} <- fields,
        field in [:name, :tag, :icon_id],
        # XX: never bring back a player who was removed meanwhile.
        do: command(["SET", player_key(puuid, field), value, "XX"])

    :ok
  end

  @spec guilds(puuid()) :: [String.t()]
  def guilds(puuid), do: command(["SMEMBERS", player_key(puuid, "guilds")])

  @spec guild_players(snowflake()) :: [puuid()]
  def guild_players(guild_id),
    do: Enum.filter(players(), &(to_string(guild_id) in guilds(&1)))

  @spec user_players(snowflake(), snowflake()) :: [puuid()]
  def user_players(user_id, guild_id), do: command(["SMEMBERS", user_key(guild_id, user_id)])

  @spec owner(puuid(), snowflake()) :: String.t() | nil
  def owner(puuid, guild_id), do: command(["GET", owner_key(guild_id, puuid)])

  # -- Alert channels

  @spec set_channel(snowflake(), snowflake()) :: :ok
  def set_channel(guild_id, channel_id) do
    command(["SET", "guild:#{guild_id}:channel", channel_id])
    :ok
  end

  @spec channel(snowflake()) :: integer() | nil
  def channel(guild_id), do: List.first(read_channels(["guild:#{guild_id}:channel"]))

  @doc "Alert channels of all servers that track a player."
  @spec channels(puuid()) :: [integer()]
  def channels(puuid),
    do: puuid |> guilds() |> Enum.map(&"guild:#{&1}:channel") |> read_channels()

  @spec all_channels() :: [integer()]
  def all_channels, do: read_channels(command(["KEYS", "guild:*:channel"]))

  defp read_channels([]), do: []

  defp read_channels(keys),
    do: for(id when is_binary(id) <- command(["MGET" | keys]), do: String.to_integer(id))

  # -- Bot admins

  @spec add_admin(snowflake()) :: boolean()
  def add_admin(user_id), do: command(["SADD", "bot:admins", user_id]) == 1

  @spec remove_admin(snowflake()) :: boolean()
  def remove_admin(user_id), do: command(["SREM", "bot:admins", user_id]) == 1

  @spec admin?(snowflake()) :: boolean()
  def admin?(user_id), do: command(["SISMEMBER", "bot:admins", user_id]) == 1

  # -- Announced games

  @doc "Remembers an announced game until its result is delivered, also across restarts."
  def open_game(puuid, game_id, meta),
    do: put_json(game_key(puuid, game_id, "meta"), meta, @day)

  @spec open_games(puuid()) :: [{String.t(), map()}]
  def open_games(puuid) do
    prefix = "game:#{puuid}:"

    for key <- command(["KEYS", prefix <> "*:meta"]), meta = get_json(key) do
      {key |> String.replace_prefix(prefix, "") |> String.replace_suffix(":meta", ""), meta}
    end
  end

  @doc "The result was delivered. The game stays marked, so the match history skips it."
  @spec close_game(puuid(), String.t()) :: :ok
  def close_game(puuid, game_id) do
    transaction([
      ["SADD", player_key(puuid, "reported"), game_id],
      ["EXPIRE", player_key(puuid, "reported"), @day],
      ["DEL", game_key(puuid, game_id, "messages"), game_key(puuid, game_id, "meta")]
    ])

    :ok
  end

  @spec reported?(puuid(), String.t()) :: boolean()
  def reported?(puuid, game_id),
    do: command(["SISMEMBER", player_key(puuid, "reported"), game_id]) == 1

  @doc "The Discord messages that announce a game."
  @spec put_messages(puuid(), String.t(), [{integer(), integer()}]) :: :ok
  def put_messages(puuid, game_id, messages) do
    put_json(game_key(puuid, game_id, "messages"), Enum.map(messages, &Tuple.to_list/1), @day)
  end

  @spec messages(puuid(), String.t()) :: [{integer(), integer()}]
  def messages(puuid, game_id) do
    for [channel_id, message_id] <- get_json(game_key(puuid, game_id, "messages")) || [],
        do: {to_integer(channel_id), message_id}
  end

  # Older versions stored the channel as text.
  defp to_integer(id) when is_binary(id), do: String.to_integer(id)
  defp to_integer(id), do: id

  @doc "League entry right before (`:pregame`) or after (`:postgame`) a game."
  def put_rank(puuid, game_id, moment, entry) when moment in [:pregame, :postgame],
    do: put_json(rank_key(puuid, game_id, moment), entry, @day)

  def rank(puuid, game_id, moment) when moment in [:pregame, :postgame],
    do: get_json(rank_key(puuid, game_id, moment))

  # -- Match history

  def history(puuid), do: get_json(player_key(puuid, "history"))
  def put_history(puuid, history), do: put_json(player_key(puuid, "history"), history, nil)

  # -- Export and import

  def export, do: Transfer.export(@conn)
  def import(json), do: locked(fn -> Transfer.import(@conn, json) end)

  # -- Helpers

  defp player_key(puuid, field), do: "summoner:#{puuid}:#{field}"
  defp owner_key(guild_id, puuid), do: "guild:#{guild_id}:summoner:#{puuid}:owner"
  defp user_key(guild_id, user_id), do: "guild:#{guild_id}:user:#{user_id}:summoners"
  defp game_key(puuid, game_id, field), do: "game:#{puuid}:#{game_id}:#{field}"
  defp rank_key(puuid, game_id, moment), do: "summoner:#{puuid}:game:#{game_id}:#{moment}_rank"

  defp delete_player_keys(puuid) do
    case command(["KEYS", "summoner:#{puuid}:*"]) ++ command(["KEYS", "game:#{puuid}:*"]) do
      [] -> :ok
      keys -> command(["DEL" | keys])
    end
  end

  defp put_json(key, value, seconds) do
    expiry = if seconds, do: ["EX", seconds], else: []
    command(["SET", key, Jason.encode!(value)] ++ expiry)
    :ok
  end

  defp get_json(key) do
    json = command(["GET", key])
    json && Jason.decode!(json)
  end

  defp locked(fun), do: :global.trans({__MODULE__, self()}, fun)
  defp command(command), do: Redix.command!(@conn, command)
  defp transaction(commands), do: Redix.transaction_pipeline!(@conn, commands)
end
