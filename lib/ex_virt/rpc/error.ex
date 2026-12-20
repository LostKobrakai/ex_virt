defmodule ExVirt.RPC.Error do
  @moduledoc """
  The error a reply carries where its status is `VIR_NET_ERROR`.

  A reply holds one of these whatever the procedure, so its shape comes from
  `virNetMessageError` of `virnetprotocol.x` rather than from the procedure.

  `code`, `domain` and `level` arrive as the numbers libvirt sends.
  `code_name/1`, `domain_name/1` and `level_name/1` read them through the
  enumerations of `virterror.h`.
  """

  alias ExVirt.Constants
  alias ExVirt.RPC.Description
  alias ExVirt.XDR.Encoding
  alias ExVirt.XDR.Resolver

  @type_definition (case Resolver.resolve(Description.net(), :virNetMessageError) do
                      {:ok, type} -> type
                      {:error, reason} -> raise "cannot resolve the error: #{inspect(reason)}"
                    end)

  defexception [:code, :domain, :level, :message, :str1, :str2, :str3, :int1, :int2]

  @type t :: %__MODULE__{
          code: integer(),
          domain: integer(),
          level: integer(),
          message: String.t() | nil,
          str1: String.t() | nil,
          str2: String.t() | nil,
          str3: String.t() | nil,
          int1: integer(),
          int2: integer()
        }

  @doc """
  Reads the payload of a reply whose status is `VIR_NET_ERROR`.
  """
  @spec decode(binary()) :: {:ok, t()} | {:error, binary()}
  def decode(payload) do
    with {:ok, fields, _rest} <- Encoding.decode(@type_definition, payload) do
      {:ok, from_payload(fields)}
    end
  end

  defp from_payload(fields) do
    %__MODULE__{
      code: fields.code,
      domain: fields.domain,
      level: fields.level,
      message: fields.message,
      str1: fields.str1,
      str2: fields.str2,
      str3: fields.str3,
      int1: fields.int1,
      int2: fields.int2
    }
  end

  @doc """
  The name of the error, such as `:err_no_domain` for 42.
  """
  @spec code_name(t()) :: atom()
  def code_name(%__MODULE__{code: code}), do: Constants.ErrorNumber.member(code)

  @doc """
  The part of libvirt the error came from, such as `:qemu` for 10.
  """
  @spec domain_name(t()) :: atom()
  def domain_name(%__MODULE__{domain: domain}), do: Constants.ErrorDomain.member(domain)

  @doc """
  How bad it is: `:none`, `:warning` or `:error`.
  """
  @spec level_name(t()) :: atom()
  def level_name(%__MODULE__{level: level}), do: Constants.ErrorLevel.member(level)

  @impl true
  def message(%__MODULE__{message: nil, code: code}), do: "libvirt error #{code}"
  def message(%__MODULE__{message: message}), do: message
end
