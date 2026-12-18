defprotocol ExVirt.XDR.Encoding do
  @type error_reason :: atom()
  @type error_index :: non_neg_integer()
  @type error :: error_reason | {error_index, error_reason}

  @spec encode(t, value :: term()) :: {:ok, iodata()} | {:error, error}
  def encode(t, value)

  @spec decode(t, binary()) :: {:ok, value :: term(), binary()} | {:error, binary()}
  def decode(t, binary)
end
