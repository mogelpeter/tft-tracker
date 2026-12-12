defmodule TftTracker.Safely do
  @moduledoc """
  Runs one round of periodic work. A failure is logged and reported, and the worker simply
  tries again on its next round instead of crashing and losing its state.
  """

  alias TftTracker.Webhook
  require Logger

  @doc "Returns the result of `fun`, or `:failed` if it raised, exited or threw."
  @spec run(String.t(), (-> result)) :: result | :failed when result: term()
  def run(label, fun) do
    fun.()
  rescue
    error -> report(label, Exception.format(:error, error, __STACKTRACE__))
  catch
    kind, reason -> report(label, Exception.format(kind, reason, __STACKTRACE__))
  end

  defp report(label, details) do
    Logger.error("#{label} failed: #{details}")
    Webhook.error(label, details)
    :failed
  end
end
