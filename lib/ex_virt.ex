defmodule ExVirt do
  @moduledoc """
  Documentation for `ExVirt`.
  """

  def put_test_daemon(daemon) do
    :persistent_term.put({__MODULE__, :daemon}, daemon)
  end

  def fetch_test_daemon! do
    :persistent_term.get({__MODULE__, :daemon})
  end
end
