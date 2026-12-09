defmodule Plug.Parsers.MULTIPART.DeprecatedToParams do
  @moduledoc false

  def init(opts) do
    {module, function, args} = Keyword.fetch!(opts, :multipart_to_params)
    true = is_atom(module) and is_atom(function) and is_list(args)

    IO.warn(
      ":multipart_to_params as an MFA is deprecated; use a module implementing decode_init/1, decode_each/2, and decode_done/1"
    )

    {__MODULE__, opts}
  end

  def decode_init(opts), do: {Keyword.fetch!(opts, :multipart_to_params), []}
  def decode_each(part, {mfa, parts}), do: {mfa, [part | parts]}

  def decode_done({{module, function, args}, parts}, conn) do
    apply(module, function, [parts, conn | args])
  end
end
