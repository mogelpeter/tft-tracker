#!/usr/bin/env elixir

# TFT Tracker Environment Validation Script
# Run this script to validate your environment before starting the bot:
#   mix run --no-start validate_environment.exs

{:ok, _} = Application.ensure_all_started(:redix)

defmodule EnvironmentValidator do
  # Same sources as config/runtime.exs: .env, overridden by the process environment.
  defp env(name, default \\ nil) do
    Dotenvy.source!([".env", System.get_env()], side_effect: fn _ -> :ok end)
    |> Map.get(name, default)
  end

  @required_vars ["DISCORD_BOT_TOKEN", "RIOT_API_KEY"]

  def validate_all do
    IO.puts("\n🔍 TFT Tracker Environment Validation")
    IO.puts("=====================================\n")

    validate_env_vars()
    |> case do
      :ok -> validate_redis_connection()
      {:error, _} -> {:error, "Environment variables validation failed"}
    end
    |> case do
      :ok ->
        IO.puts("\n✅ All validations passed! The bot should start successfully.")
        :ok
      {:error, reason} ->
        IO.puts("\n❌ Validation failed: #{reason}")
        IO.puts("\nSee the Troubleshooting section of README.md")
        {:error, reason}
    end
  end

  defp validate_env_vars do
    IO.puts("1️⃣ Checking environment variables...")

    missing_vars = @required_vars
    |> Enum.filter(fn var ->
      case env(var) do
        nil -> true
        "" -> true
        _ -> false
      end
    end)

    case missing_vars do
      [] ->
        IO.puts("   ✅ All required environment variables are set")
        :ok
      vars ->
        IO.puts("   ❌ Missing environment variables: #{Enum.join(vars, ", ")}")
        {:error, "Missing environment variables"}
    end
  end

  defp validate_redis_connection do
    IO.puts("\n2️⃣ Checking Redis connection...")

    host = env("REDIS_HOST", "redis")
    port = env("REDIS_PORT", "6379") |> String.to_integer()

    try do
      case Redix.start_link(host: host, port: port, timeout: 5000, sync_connect: true, exit_on_disconnection: false) do
        {:ok, conn} ->
          validate_redis_operations(conn)
        {:error, reason} ->
          IO.puts("   ❌ Failed to connect to Redis: #{inspect(reason)}")
          {:error, "Redis connection failed"}
      end
    rescue
      e ->
        IO.puts("   ❌ Redis connection error: #{inspect(e)}")
        {:error, "Redis connection exception"}
    end
  end

  defp validate_redis_operations(conn) do
    IO.puts("   ✅ Connected to Redis successfully")
    IO.puts("\n3️⃣ Testing Redis operations...")

    # Test PING
    case Redix.command(conn, ["PING"]) do
      {:ok, "PONG"} ->
        IO.puts("   ✅ Redis PING successful")
        test_write_permissions(conn)
      {:error, reason} ->
        IO.puts("   ❌ Redis PING failed: #{inspect(reason)}")
        {:error, "Redis PING failed"}
    end
  end

  defp test_write_permissions(conn) do
    test_key = "tft_tracker_validation_test_#{System.system_time(:second)}"

    case Redix.command(conn, ["SET", test_key, "validation_test", "EX", "10"]) do
      {:ok, "OK"} ->
        IO.puts("   ✅ Redis write permissions confirmed")
        # Clean up test key
        Redix.command(conn, ["DEL", test_key])
        Redix.stop(conn)
        :ok
      {:error, %Redix.Error{message: "READONLY" <> _}} ->
        IO.puts("   ❌ Redis is READ-ONLY! This will prevent the bot from working.")
        IO.puts("   📝 Solution: Update REDIS_HOST to point to the master Redis instance")
        IO.puts("   🔗 Current REDIS_HOST: #{env("REDIS_HOST")}")
        Redix.stop(conn)
        {:error, "Redis is read-only"}
      {:error, reason} ->
        IO.puts("   ❌ Redis write test failed: #{inspect(reason)}")
        Redix.stop(conn)
        {:error, "Redis write permissions failed"}
    end
  end
end

# Run validation
case EnvironmentValidator.validate_all() do
  :ok -> System.halt(0)
  {:error, _} -> System.halt(1)
end