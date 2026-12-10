defmodule Plug.Parsers.JSON do
  @moduledoc """
  Parses JSON request body.

  JSON documents that aren't maps (arrays, strings, numbers, etc) are parsed
  into a `"_json"` key to allow proper param merging.

  An empty request body is parsed as an empty map.

  ## Options

  All options supported by `Plug.Conn.read_body/2` are also supported here.
  They are repeated here for convenience:

    * `:length` - sets the maximum number of bytes to read from the request,
      defaults to 1_000_000 bytes
    * `:read_length` - sets the amount of bytes to read at one time from the
      underlying socket to fill the chunk, defaults to 1_000_000 bytes
    * `:read_timeout` - sets the timeout for each socket read, defaults to
      15_000ms

  By default, `Plug.Parsers` will read 1_000_000 bytes at a time from the
  socket with an overall limit of 1_000_000 bytes.

  The option `:nest_all_json`, when true, specifies all parsed JSON (including maps)
  are parsed into a `"_json"` key.

  The option `:max_parse_heap_size` limits the memory used to decode large
  bodies, in addition to `:length`, see the next section.

  ## Limiting memory usage

  Decoded JSON can need much more memory than the body itself, as each value
  becomes a separate term in memory. How much depends on how dense the document
  is: a document made of long strings needs little more than its size, while
  one made of many small values, such as `[{"a":1},{"a":1},...]`, can need
  up to 50 times its size while it is decoded.

  To bound this memory, bodies larger than `:max_parse_heap_size` divided by
  16 bytes are decoded in a separate process. The heap of that process is
  limited to `:max_parse_heap_size` words. If decoding needs more, the process
  is killed and `Plug.Parsers.RequestTooLargeError` is raised. Smaller bodies
  are decoded in the request process, which avoids starting a process for each
  request.

  `:max_parse_heap_size` defaults to `4_000_000` words, which is 32MB on 64-bit
  systems. This is the limit of how much memory can be used during parsing,
  in line with the memory used by urlencoded and multipart bodies at their default
  `:max_params` limit. Dividing the default by 16 gives us `250kb`, which is the
  minimum value that triggers a separate decoder process. Typical JSON payloads
  up to the default `:length` of 1MB fit within it, but the densest documents are
  rejected from about 700KB.

  Note the separate process can also improve decoding time, as no garbage collection
  is necessary once the decoding is done.

  Use `:infinity` to decode all bodies in the request process without a limit.
  """

  @behaviour Plug.Parsers

  @max_parse_heap_size 4_000_000

  # The decoding process starts with a heap of 2 bytes per body byte (1 word
  # per 4 bytes), capped at an eighth of :max_parse_heap_size. This avoids most
  # garbage collections while the heap grows. Larger initial heaps raised the
  # peak heap of multi-megabyte bodies in benchmarks.
  @heap_hint_divisor 4

  @impl true
  def init(opts) do
    opts = Keyword.put_new(opts, :length, 1_000_000)
    {decoder, opts} = Keyword.pop(opts, :json_decoder)
    {body_reader, opts} = Keyword.pop(opts, :body_reader, nil)
    decoder = validate_decoder!(decoder)

    max_parse_heap_size =
      validate_max_parse_heap_size!(Keyword.get(opts, :max_parse_heap_size, @max_parse_heap_size))

    {body_reader, decoder, Keyword.put(opts, :max_parse_heap_size, max_parse_heap_size)}
  end

  defp validate_max_parse_heap_size!(:infinity), do: :infinity
  defp validate_max_parse_heap_size!(size) when is_integer(size) and size > 0, do: size

  defp validate_max_parse_heap_size!(other) do
    raise ArgumentError,
          "the :max_parse_heap_size option of Plug.Parsers.JSON expects a positive integer " <>
            "or :infinity, got: #{inspect(other)}"
  end

  defp validate_decoder!(nil) do
    raise ArgumentError, "JSON parser expects a :json_decoder option"
  end

  defp validate_decoder!({module, fun, args} = mfa)
       when is_atom(module) and is_atom(fun) and is_list(args) do
    arity = length(args) + 1

    if Code.ensure_compiled(module) != {:module, module} do
      raise ArgumentError,
            "invalid :json_decoder option. The module #{inspect(module)} is not " <>
              "loaded and could not be found"
    end

    if not function_exported?(module, fun, arity) do
      raise ArgumentError,
            "invalid :json_decoder option. The module #{inspect(module)} must " <>
              "implement #{fun}/#{arity}"
    end

    mfa
  end

  defp validate_decoder!(decoder) when is_atom(decoder) do
    validate_decoder!({decoder, :decode!, []})
  end

  defp validate_decoder!(decoder) do
    raise ArgumentError,
          "the :json_decoder option expects a module, or a three-element " <>
            "tuple in the form of {module, function, extra_args}, got: #{inspect(decoder)}"
  end

  @impl true
  def parse(conn, "application", subtype, _headers, {body_reader_or_nil, decoder, opts}) do
    if subtype == "json" or String.ends_with?(subtype, "+json") do
      read_body(body_reader_or_nil, conn, opts) |> decode(decoder, opts)
    else
      {:next, conn}
    end
  end

  def parse(conn, _type, _subtype, _headers, _opts) do
    {:next, conn}
  end

  defp read_body(nil, conn, opts), do: Plug.Conn.read_body(conn, opts)
  defp read_body({mod, fun, args}, conn, opts), do: apply(mod, fun, [conn, opts | args])

  defp decode({:ok, "", conn}, _decoder, _opts) do
    {:ok, %{}, conn}
  end

  defp decode({:ok, body, conn}, decoder, opts) do
    nest_all = Keyword.get(opts, :nest_all_json, false)
    max_parse_heap_size = Keyword.fetch!(opts, :max_parse_heap_size)

    case decode_body(body, decoder, max_parse_heap_size) do
      {:ok, terms} when is_map(terms) and not nest_all ->
        {:ok, terms, conn}

      {:ok, terms} ->
        {:ok, %{"_json" => terms}, conn}

      :too_large ->
        raise Plug.Parsers.RequestTooLargeError,
          message:
            "the JSON body needs more memory to decode than the :max_parse_heap_size option " <>
              "allows (#{max_parse_heap_size} words). If you are willing to process larger " <>
              "requests, increase :max_parse_heap_size"
    end
  end

  defp decode({:more, _, conn}, _decoder, _opts) do
    {:error, :too_large, conn}
  end

  defp decode({:error, :timeout}, _decoder, _opts) do
    raise Plug.TimeoutError
  end

  defp decode({:error, _}, _decoder, _opts) do
    raise Plug.BadRequestError
  end

  defp decode_body(body, decoder, max_parse_heap_size) do
    if max_parse_heap_size == :infinity or byte_size(body) <= div(max_parse_heap_size, 16) do
      {:ok, apply_decoder(decoder, body)}
    else
      decode_in_worker(body, decoder, max_parse_heap_size)
    end
  rescue
    e -> raise Plug.Parsers.ParseError, exception: e
  end

  # Decodes in a separate process with a limited heap. The process exits with
  # the result as its exit reason, so the result is copied to the caller once.
  defp decode_in_worker(body, decoder, max_parse_heap_size) do
    min_heap_size = min(div(byte_size(body), @heap_hint_divisor), div(max_parse_heap_size, 8))

    {pid, ref} =
      :erlang.spawn_opt(
        fn -> exit(run_decoder(decoder, body)) end,
        [
          :monitor,
          min_heap_size: min_heap_size,
          max_heap_size: %{size: max_parse_heap_size, kill: true, error_logger: false}
        ]
      )

    receive do
      {:DOWN, ^ref, :process, ^pid, {:ok, terms}} ->
        {:ok, terms}

      {:DOWN, ^ref, :process, ^pid, {:raise, kind, reason, stack}} ->
        :erlang.raise(kind, reason, stack)

      {:DOWN, ^ref, :process, ^pid, :killed} ->
        :too_large

      {:DOWN, ^ref, :process, ^pid, reason} ->
        exit(reason)
    end
  end

  defp run_decoder(decoder, body) do
    {:ok, apply_decoder(decoder, body)}
  catch
    kind, reason -> {:raise, kind, reason, __STACKTRACE__}
  end

  defp apply_decoder(module, body) when is_atom(module), do: module.decode!(body)
  defp apply_decoder({module, fun, args}, body), do: apply(module, fun, [body | args])
end
