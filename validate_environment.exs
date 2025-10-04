#!/usr/bin/env elixir

# TFT Tracker Environment Validation Script
# Run this script to validate your environment before starting the bot

defmodule EnvironmentValidator do
  @required_vars ["DISCORD_BOT_TOKEN", "RIOT_API_KEY", "BOT_OWNER_ID", "REDIS_HOST", "REDIS_PORT"]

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
        IO.puts("\n📖 See DEPLOYMENT_TROUBLESHOOTING.md for solutions")
        {:error, reason}
    end
  end

  defp validate_env_vars do
    IO.puts("1️⃣ Checking environment variables...")

    missing_vars = @required_vars
    |> Enum.filter(fn var ->
      case System.get_env(var) do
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

    host = System.get_env("REDIS_HOST")
    port = System.get_env("REDIS_PORT", "6379") |> String.to_integer()

    try do
      case Redix.start_link(host: host, port: port, timeout: 5000) do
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
      {:error, %Redix.Error{message: message}} when message =~ "READONLY" ->
        IO.puts("   ❌ Redis is READ-ONLY! This will prevent the bot from working.")
        IO.puts("   📝 Solution: Update REDIS_HOST to point to the master Redis instance")
        IO.puts("   🔗 Current REDIS_HOST: #{System.get_env("REDIS_HOST")}")
        Redix.stop(conn)
        {:error, "Redis is read-only"}
      {:error, reason} ->
        IO.puts("   ❌ Redis write test failed: #{inspect(reason)}")
        Redix.stop(conn)
        {:error, "Redis write permissions failed"}
    end
  end
end

# Add Redix dependency check
try do
  # Try to use Redix
  Code.ensure_loaded?(Redix)
rescue
  _ ->
    IO.puts("❌ Redix dependency not available. Run this from the application directory with: mix run validate_environment.exs")
    System.halt(1)
end

# Run validation
case EnvironmentValidator.validate_all() do
  :ok -> System.halt(0)
  {:error, _} -> System.halt(1)
end