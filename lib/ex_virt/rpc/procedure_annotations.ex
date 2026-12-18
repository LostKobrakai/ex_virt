defmodule ExVirt.RPC.ProcedureAnnotations do
  @moduledoc """
  Reads the annotations libvirt writes above each entry of
  `enum remote_procedure`.

  They are a convention of libvirt rather than a part of XDR, so
  `ExVirt.XDR.DataDescription` sees comments and drops them. A block looks like
  this:

      /**
       * @generate: both
       * @readstream: 2
       * @acl: domain:open_device
       */
      REMOTE_PROC_DOMAIN_OPEN_CONSOLE = 201,

  A key repeats whenever the source repeats it, which `@acl` often does, so the
  annotations of a procedure come back as a keyword list in the order of the
  source and `Keyword.get_values/2` reads every value of one key.

  Values stay strings. The number of a procedure is not here, because the
  enumeration itself carries it.
  """

  # A block counts only where an enumeration entry follows it.
  @block ~r{/\*\*(.*?)\*/\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*-?\d+}s

  # libvirt leaves the space out after the colon three times, so it is optional.
  @annotation ~r{^\s*\*\s*@([a-z]+):\s*(\S.*?)\s*$}m

  @doc """
  Reads every annotated entry of a data description, keyed by the name the
  block precedes.
  """
  def parse(source) when is_binary(source) do
    @block
    |> Regex.scan(source)
    |> Map.new(fn [_block, body, name] -> {String.to_atom(name), annotations(body)} end)
  end

  @doc """
  Reads the annotations in a file.
  """
  def parse_file(path) do
    with {:ok, source} <- File.read(path) do
      {:ok, parse(source)}
    end
  end

  defp annotations(body) do
    @annotation
    |> Regex.scan(body)
    |> Enum.map(fn [_line, key, value] -> {String.to_atom(key), value} end)
  end
end
