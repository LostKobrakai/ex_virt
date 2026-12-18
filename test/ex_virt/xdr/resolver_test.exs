defmodule ExVirt.XDR.ResolverTest do
  use ExUnit.Case, async: true

  alias ExVirt.XDR.DataDescription
  alias ExVirt.XDR.DataType
  alias ExVirt.XDR.Encoding
  alias ExVirt.XDR.Resolver

  @protocol_x Path.expand("../../../priv/rpc/remote_protocol.x", __DIR__)

  # `remote_protocol.x` reads these without defining them. They come from
  # libvirt's public headers, and three of them are C expressions rather than
  # literals, so no parser of the data description reaches them.
  @vir_consts [
    {:const, :VIR_UUID_BUFLEN, 16},
    {:const, :VIR_SECURITY_LABEL_BUFLEN, 4097},
    {:const, :VIR_SECURITY_MODEL_BUFLEN, 257},
    {:const, :VIR_SECURITY_DOI_BUFLEN, 257},
    {:const, :VIR_TYPED_PARAM_INT, 1},
    {:const, :VIR_TYPED_PARAM_UINT, 2},
    {:const, :VIR_TYPED_PARAM_LLONG, 3},
    {:const, :VIR_TYPED_PARAM_ULLONG, 4},
    {:const, :VIR_TYPED_PARAM_DOUBLE, 5},
    {:const, :VIR_TYPED_PARAM_BOOLEAN, 6},
    {:const, :VIR_TYPED_PARAM_STRING, 7}
  ]

  # The payload of the CONNECT_OPEN call in `ExVirt.WireTest`, which a running
  # libvirtd answers with status 0.
  @connect_open_args Base.decode16!("000000010000000F746573743A2F2F2F64656661756C740000000000")

  setup_all do
    {:ok, description} = DataDescription.parse_file(@protocol_x)
    %{description: description}
  end

  test "resolves remote_connect_open_args to an encoder for the bytes libvirtd accepts", %{
    description: description
  } do
    assert {:ok, type} = Resolver.resolve(complete(description), :remote_connect_open_args)

    assert {:ok, iodata} = Encoding.encode(type, %{name: "test:///default", flags: 0})

    assert IO.iodata_to_binary(iodata) == @connect_open_args
  end

  test "follows a chain of typedefs down to a concrete type", %{description: description} do
    # remote_string -> *remote_nonnull_string -> string<REMOTE_STRING_MAX>
    assert {:ok, type} = Resolver.resolve(complete(description), :remote_string)

    assert %DataType.Optional{subtype: %DataType.String{max_length: 4_194_304}} = type
  end

  test "resolves an identifier only a prepended constant defines", %{description: description} do
    assert {:ok, type} = Resolver.resolve(complete(description), :remote_uuid)

    assert %DataType.FixedLengthOpaque{length: 16} = type
  end

  test "resolves every named entry of the description", %{description: description} do
    description = complete(description)
    names = for entry <- description, name = named(entry), do: name

    # Guards the assertion below against a change that stops finding names.
    assert length(names) > 700

    unresolved =
      for name <- names,
          match?({:error, _reason}, Resolver.resolve(description, name)),
          do: name

    assert unresolved == []
  end

  test "reports an identifier no constant defines", %{description: description} do
    assert {:error, {:unknown_const, :VIR_UUID_BUFLEN}} =
             Resolver.resolve(description, :remote_uuid)
  end

  test "reports a name the description does not define", %{description: description} do
    assert {:error, {:unknown_type, :remote_nope}} =
             Resolver.resolve(complete(description), :remote_nope)
  end

  defp complete(description), do: @vir_consts ++ description

  defp named({:typedef, {:declaration, name, _subtype}}), do: name
  defp named({kind, name, _body}) when kind in [:struct, :enum, :union], do: name
  defp named(_entry), do: nil
end
