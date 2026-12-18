defmodule ExVirt.RPC.Remote do
  @moduledoc """
  The procedures of `REMOTE_PROGRAM`, generated from `remote_protocol.x`.

  Each procedure gets three functions, where `connect_open` stands for any of
  them:

    * `connect_open_proc/0` returns the number the header carries
    * `connect_open_req/1` encodes an argument map into a payload
    * `connect_open_resp/1` decodes a payload into a map

  A procedure that declares no arguments takes none, so its request function has
  no parameter: `connect_close_req/0`. A procedure that declares no return value
  still takes the payload, and hands it back untouched alongside `nil`, which
  leaves a caller able to check that the reply carried nothing.

  They cover the payload alone. `ExVirt.RPC.Message` wraps one in a packet,
  because the header needs a serial number that only a connection can hand out.

  A reply only carries a return value while its status is `VIR_NET_OK`. On
  `VIR_NET_ERROR` the payload holds a `virNetMessageError` instead, whatever the
  procedure, so decoding an error belongs to the connection rather than here.

  Nothing in a data description ties a procedure to its payloads. The link is
  libvirt's naming convention: `REMOTE_PROC_CONNECT_OPEN` takes
  `remote_connect_open_args` and returns `remote_connect_open_ret`. Of the 456
  procedures, 224 declare both, 149 only arguments, 25 only a return value, and
  58 neither.
  """

  alias ExVirt.RPC.Remote.Generator
  alias ExVirt.XDR.Encoding

  generated = Generator.build()

  @procedures Generator.table(generated.procedures)
  @names generated.procedures |> Enum.map(&elem(&1, 0)) |> Enum.sort()

  # A definition more than one payload names, and that holds a map or a union,
  # earns a type of its own. Three of libvirt's object references resolve to the
  # same term, so these keep a reader able to tell them apart.
  for {name, body, constructor} <- generated.types do
    if body do
      @type unquote(name)() :: unquote(body)
    end

    if constructor do
      defp unquote(name)(), do: unquote(constructor)
    end
  end

  @doc """
  Every procedure of the description, by the name its functions carry.
  """
  @doc group: "Procedure table"
  @spec procedures() :: [atom()]
  def procedures, do: @names

  @doc """
  The number and the annotations of one procedure.

  `args?` and `ret?` report whether the procedure declares each payload, and so
  whether its request function takes an argument. The types themselves belong to
  the generated functions.
  """
  @doc group: "Procedure table"
  @spec fetch(atom()) ::
          {:ok,
           %{
             constant: atom(),
             number: integer(),
             args?: boolean(),
             ret?: boolean(),
             stream: :read | :write | nil,
             generate: String.t() | nil
           }}
          | :error
  def fetch(name), do: Map.fetch(@procedures, name)

  for {name, procedure} <- generated.procedures do
    @doc """
    `#{procedure.constant} = #{procedure.number}`.
    """
    @doc group: procedure.group
    @spec unquote(:"#{name}_proc")() :: unquote(procedure.number)
    def unquote(:"#{name}_proc")(), do: unquote(procedure.number)

    @doc """
    Encodes the arguments of `#{procedure.constant}`.
    """
    @doc group: procedure.group
    if procedure.args do
      @spec unquote(:"#{name}_req")(unquote(procedure.args_spec)) ::
              {:ok, iodata()} | {:error, Encoding.error()}
      def unquote(:"#{name}_req")(args) do
        Encoding.encode(unquote(procedure.args), args)
      end
    else
      @spec unquote(:"#{name}_req")() :: {:ok, []}
      def unquote(:"#{name}_req")(), do: {:ok, []}
    end

    @doc """
    Decodes the return value of `#{procedure.constant}`.
    """
    @doc group: procedure.group
    if procedure.ret do
      @spec unquote(:"#{name}_resp")(binary()) ::
              {:ok, unquote(procedure.ret_spec), binary()} | {:error, binary()}
      def unquote(:"#{name}_resp")(payload) do
        Encoding.decode(unquote(procedure.ret), payload)
      end
    else
      @spec unquote(:"#{name}_resp")(binary()) :: {:ok, nil, binary()}
      def unquote(:"#{name}_resp")(payload), do: {:ok, nil, payload}
    end
  end
end
