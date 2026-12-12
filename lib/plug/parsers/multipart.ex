defmodule Plug.Parsers.MULTIPART do
  @moduledoc """
  Parses multipart request body.

  ## Options

  All options supported by `Plug.Conn.read_body/2` are also supported here.
  They are repeated here for convenience:

    * `:length` - sets the maximum number of bytes kept in memory: the
      bodies of parts without a filename (such as form fields) plus the
      headers of every part. Defaults to 1_000_000 bytes (1MB)

    * `:read_length` - sets the amount of bytes to read at one time from the
      underlying socket to fill the chunk, defaults to 1_000_000 bytes

    * `:read_timeout` - sets the timeout for each socket read, defaults to
      15_000ms

  By default, `Plug.Parsers` will read 1_000_000 bytes at a time from the
  socket, keeping at most 1_000_000 bytes in memory and writing at most
  8_000_000 bytes of uploaded files to disk.

  Besides the options supported by `Plug.Conn.read_body/2`, the multipart parser
  also checks for:

    * `:file_length` - sets the maximum number of bytes of uploaded files,
      across all files in the request. Files are streamed to disk rather than
      kept in memory, so this limit is separate from `:length`. Defaults to
      8_000_000 bytes (8MB), or to `:length` when only `:length` is given

    * `:validate_utf8` - specifies whether multipart body parts should be validated
      as utf8 binaries. It is either a boolean or a custom exception to raise

    * `:max_headers` - maximum number of headers per part. Use `:infinity` to
      disable the limit. Defaults to `10`.

    * `:multipart_to_params` - a module implementing `decode_init/1`,
      `decode_each/2`, and `decode_done/1`. Defaults to `Plug.Conn.Query`

    * `:max_params` - the maximum number of params. While the body is read,
      each part counts as one, including parts without a name and skipped
      file parts. When the part names are decoded, they count as described
      in the "Limits" section of `Plug.Conn.Query`. Use `:infinity` to
      disable the limit. Defaults to `10_000`.

  ## Multipart to params

  The `:multipart_to_params` module receives the parser options in
  `decode_init/1`, then each part as `{name, headers, body_or_upload}` in
  `decode_each/2`, in request order. Its `decode_done/1` returns the params.
  Parts without a name have a `nil` name. The default, `Plug.Conn.Query`,
  ignores headers and unnamed parts and applies the `:max_params` option.

  For example, to keep unnamed parts and their headers:

      defmodule MyMultipartParams do
        def decode_init(opts), do: Plug.Conn.Query.decode_init(opts)

        def decode_each({name, headers, body}, acc) do
          Plug.Conn.Query.decode_each({name || "_parts[]", %{headers: headers, body: body}}, acc)
        end

        def decode_done(acc), do: Plug.Conn.Query.decode_done(acc)
      end

  The former MFA form is deprecated. It still receives the complete list of
  parts in reverse request order and the connection.

  ## Dynamic configuration

  If you need to dynamically configure how `Plug.Parsers.MULTIPART` behaves,
  for example, based on the connection or another system parameter, one option
  is to create your own parser that wraps it:

      defmodule MyMultipart do
        @multipart Plug.Parsers.MULTIPART

        def init(opts) do
          opts
        end

        def parse(conn, "multipart", subtype, headers, opts) do
          file_length = System.fetch_env!("UPLOAD_LIMIT") |> String.to_integer()
          opts = @multipart.init([file_length: file_length] ++ opts)
          @multipart.parse(conn, "multipart", subtype, headers, opts)
        end

        def parse(conn, _type, _subtype, _headers, _opts) do
          {:next, conn}
        end
      end

  """

  @behaviour Plug.Parsers
  alias Plug.Parsers.MULTIPART.DeprecatedToParams

  @max_params 10_000

  @impl true
  def init(opts) do
    # Remove the lengths from options as it would attempt
    # to eagerly read the body on the limit value.
    {limit, opts} = Keyword.pop(opts, :length)
    {file_limit, opts} = Keyword.pop(opts, :file_length)

    {limit, file_limit} =
      case {limit, file_limit} do
        {nil, file_limit} ->
          {1_000_000, file_limit || 8_000_000}

        # Before :file_length existed, :length limited files too
        {limit, nil} ->
          IO.warn(
            ":length was given to Plug.Parsers.MULTIPART without :file_length. " <>
              ":length now limits only the parts kept in memory and :file_length " <>
              "limits uploaded files, defaulting to :length. Set both, for example: " <>
              "{:multipart, length: 1_000_000, file_length: 20_000_000}"
          )

          {limit, limit}

        limits ->
          limits
      end

    # The read length is now our effective length per call.
    {read_length, opts} = Keyword.pop(opts, :read_length, 1_000_000)
    opts = [length: read_length, read_length: read_length] ++ opts

    unless is_integer(limit) do
      raise ":length option for Plug.Parsers.MULTIPART must be an integer"
    end

    unless is_integer(file_limit) do
      raise ":file_length option for Plug.Parsers.MULTIPART must be an integer"
    end

    m2p = opts[:multipart_to_params] || Plug.Conn.Query
    m2p = if is_tuple(m2p), do: DeprecatedToParams.init(opts), else: m2p
    validate_utf8 = Keyword.get(opts, :validate_utf8, true)
    max_parts = Keyword.get(opts, :max_params, @max_params)

    max_headers =
      case Keyword.get(opts, :max_headers, 10) do
        max when (is_integer(max) and max >= 0) or max == :infinity ->
          max

        other ->
          raise ArgumentError,
                ":max_headers must be a non-negative integer or :infinity, got: #{inspect(other)}"
      end

    {m2p, {file_limit, limit}, read_length, validate_utf8, max_parts, max_headers, opts}
  end

  @impl true
  def parse(conn, "multipart", subtype, _headers, opts_tuple)
      when subtype in ["form-data", "mixed"] do
    try do
      parse_multipart(conn, opts_tuple)
    rescue
      # Do not ignore upload errors
      e in [Plug.UploadError, Plug.Parsers.BadEncodingError, Plug.Parsers.RequestTooLargeError] ->
        reraise e, __STACKTRACE__

      # All others are wrapped
      e ->
        reraise Plug.Parsers.ParseError.exception(exception: e), __STACKTRACE__
    end
  end

  def parse(conn, _type, _subtype, _headers, _opts) do
    {:next, conn}
  end

  @doc false
  def multipart_to_params(parts, conn, opts) do
    decoder = Plug.Conn.Query.decode_init(opts)
    decoder = List.foldr(parts, decoder, &Plug.Conn.Query.decode_each/2)
    {:ok, Plug.Conn.Query.decode_done(decoder), conn}
  end

  ## Multipart

  defp parse_multipart(conn, {m2p, limits, opts}) do
    read_length = Keyword.fetch!(opts, :length)
    validate_utf8 = Keyword.get(opts, :validate_utf8, true)
    max_parts = Keyword.get(opts, :max_params, @max_params)
    max_headers = Keyword.get(opts, :max_headers, 10)
    parse_multipart(conn, {m2p, limits, read_length, validate_utf8, max_parts, max_headers, opts})
  end

  defp parse_multipart(
         %Plug.Conn{} = conn,
         {m2p, limits, read_length, validate_utf8, max_parts, max_headers, opts}
       ) do
    {decoder, init_opts} = if is_tuple(m2p), do: m2p, else: {m2p, opts}
    acc = decoder.decode_init(init_opts)

    case Plug.Conn.__init_multipart_cursor__(conn) do
      :done ->
        finish_multipart(decoder, acc, conn)

      cursor ->
        state = {decoder, read_length, validate_utf8, max_parts, max_headers, opts}
        read_result = read_part_headers(cursor, limits, read_length, max_headers, opts)

        case parse_multipart_loop(read_result, limits, max_parts, state, acc) do
          {:ok, limits, acc, cursor} ->
            conn = Plug.Conn.__commit_multipart_cursor__(conn, cursor)

            if within_limits?(limits) do
              finish_multipart(decoder, acc, conn)
            else
              {:error, :too_large, conn}
            end

          {:error, :too_large, cursor} ->
            {:error, :too_large, Plug.Conn.__commit_multipart_cursor__(conn, cursor)}
        end
    end
  end

  defp read_part_headers(cursor, {_file_limit, limit}, read_length, max_headers, opts) do
    length = min(limit, read_length)
    header_opts = if length < read_length, do: [{:length, length} | opts], else: opts
    Plug.Conn.__read_part_headers__(cursor, length, max_headers, header_opts)
  end

  defp finish_multipart(DeprecatedToParams, acc, conn),
    do: DeprecatedToParams.decode_done(acc, conn)

  defp finish_multipart(decoder, acc, conn), do: {:ok, decoder.decode_done(acc), conn}

  defp within_limits?({file_limit, limit}), do: file_limit >= 0 and limit >= 0

  defp parse_multipart_loop(
         {:ok, headers, cursor},
         {file_limit, limit} = limits,
         parts_left,
         {decoder, read_length, validate_utf8, max_parts, max_headers, opts} = state,
         acc
       )
       when file_limit >= 0 and limit >= 0 do
    # Count the part before reading it, so the parser stops
    # before it keeps the headers and body of too many parts.
    parts_left = count_part!(parts_left, max_parts)

    {cursor, limits, acc} =
      parse_multipart_headers(
        headers,
        cursor,
        limits,
        read_length,
        validate_utf8,
        opts,
        decoder,
        acc
      )

    if within_limits?(limits) do
      read_result = read_part_headers(cursor, limits, read_length, max_headers, opts)
      parse_multipart_loop(read_result, limits, parts_left, state, acc)
    else
      {:ok, limits, acc, cursor}
    end
  end

  defp parse_multipart_loop({:error, :too_large, cursor}, _limits, _parts_left, _state, _acc) do
    {:error, :too_large, cursor}
  end

  defp parse_multipart_loop({:ok, _headers, cursor}, limits, _parts_left, _state, acc) do
    {:ok, limits, acc, cursor}
  end

  defp parse_multipart_loop({:done, cursor}, limits, _parts_left, _state, acc) do
    {:ok, limits, acc, cursor}
  end

  defp count_part!(:infinity, _max), do: :infinity

  defp count_part!(0, max) do
    message =
      "maximum number of multipart parts is #{max}, got a request with more parts. " <>
        "To accept more, increase the :max_params option"

    raise Plug.Conn.InvalidQueryError, message: message
  end

  defp count_part!(parts_left, _max), do: parts_left - 1

  defp parse_multipart_headers(
         headers,
         cursor,
         {file_limit, limit},
         read_length,
         validate_utf8,
         opts,
         decoder,
         acc
       ) do
    # Headers are kept in memory, so they count towards the length.
    limit = limit - headers_size(headers, 6 + 30)

    # Stop before reading the body if the headers exhausted the length.
    if limit < 0 do
      {cursor, {file_limit, limit}, acc}
    else
      parse_multipart_part(
        headers,
        cursor,
        {file_limit, limit},
        read_length,
        validate_utf8,
        opts,
        decoder,
        acc
      )
    end
  end

  defp parse_multipart_part(
         headers,
         cursor,
         {file_limit, limit},
         read_length,
         validate_utf8,
         opts,
         decoder,
         acc
       ) do
    case multipart_type(headers) do
      {:binary, name} ->
        {:ok, limit, body, cursor} =
          parse_multipart_body(
            Plug.Conn.__read_part_body__(cursor, read_length, opts),
            limit,
            read_length,
            opts,
            ""
          )

        case validate_utf8 do
          true ->
            Plug.Conn.Utils.validate_utf8!(body, Plug.Parsers.BadEncodingError, "multipart body")

          false ->
            :ok

          module ->
            Plug.Conn.Utils.validate_utf8!(body, module, "multipart body")
        end

        {cursor, {file_limit, limit}, decoder.decode_each({name, headers, body}, acc)}

      {:file, name, path, %Plug.Upload{} = uploaded} ->
        {:ok, file} = File.open(path, [:write, :binary, :delayed_write, :raw])

        {:ok, file_limit, cursor} =
          parse_multipart_file(
            Plug.Conn.__read_part_body__(cursor, read_length, opts),
            file_limit,
            read_length,
            opts,
            file
          )

        :ok = File.close(file)
        {cursor, {file_limit, limit}, decoder.decode_each({name, headers, uploaded}, acc)}

      :skip ->
        {:ok, file_limit, cursor} =
          parse_multipart_skip(
            Plug.Conn.__read_part_body__(cursor, read_length, opts),
            file_limit,
            read_length,
            opts
          )

        {cursor, {file_limit, limit}, acc}
    end
  end

  defp parse_multipart_body({:more, tail, cursor}, limit, read_length, opts, body)
       when limit >= byte_size(tail) do
    read_result = Plug.Conn.__read_part_body__(cursor, read_length, opts)
    next_body = if body == "", do: tail, else: body <> tail
    parse_multipart_body(read_result, limit - byte_size(tail), read_length, opts, next_body)
  end

  defp parse_multipart_body({:more, tail, cursor}, limit, _read_length, _opts, body) do
    {:ok, limit - byte_size(tail), body, cursor}
  end

  defp parse_multipart_body({:ok, tail, cursor}, limit, _read_length, _opts, "")
       when limit >= byte_size(tail) do
    {:ok, limit - byte_size(tail), tail, cursor}
  end

  defp parse_multipart_body({:ok, tail, cursor}, limit, _read_length, _opts, body)
       when limit >= byte_size(tail) do
    {:ok, limit - byte_size(tail), body <> tail, cursor}
  end

  defp parse_multipart_body({:ok, tail, cursor}, limit, _read_length, _opts, body) do
    {:ok, limit - byte_size(tail), body, cursor}
  end

  defp parse_multipart_file({:more, tail, cursor}, limit, read_length, opts, file)
       when limit >= byte_size(tail) do
    IO.binwrite(file, tail)
    read_result = Plug.Conn.__read_part_body__(cursor, read_length, opts)
    parse_multipart_file(read_result, limit - byte_size(tail), read_length, opts, file)
  end

  defp parse_multipart_file({:more, tail, cursor}, limit, _read_length, _opts, _file) do
    {:ok, limit - byte_size(tail), cursor}
  end

  defp parse_multipart_file({:ok, tail, cursor}, limit, _read_length, _opts, file)
       when limit >= byte_size(tail) do
    IO.binwrite(file, tail)
    {:ok, limit - byte_size(tail), cursor}
  end

  defp parse_multipart_file({:ok, tail, cursor}, limit, _read_length, _opts, _file) do
    {:ok, limit - byte_size(tail), cursor}
  end

  defp parse_multipart_skip({:more, tail, cursor}, limit, read_length, opts)
       when limit >= byte_size(tail) do
    read_result = Plug.Conn.__read_part_body__(cursor, read_length, opts)
    parse_multipart_skip(read_result, limit - byte_size(tail), read_length, opts)
  end

  defp parse_multipart_skip({:more, tail, cursor}, limit, _read_length, _opts) do
    {:ok, limit - byte_size(tail), cursor}
  end

  defp parse_multipart_skip({:ok, tail, cursor}, limit, _read_length, _opts)
       when limit >= byte_size(tail) do
    {:ok, limit - byte_size(tail), cursor}
  end

  defp parse_multipart_skip({:ok, tail, cursor}, limit, _read_length, _opts) do
    {:ok, limit - byte_size(tail), cursor}
  end

  ## Helpers

  defp multipart_type(headers) do
    case List.keyfind(headers, "content-disposition", 0) do
      {_, "form-data; name=\"" <> rest} ->
        case fast_simple_name(rest, rest, 0) do
          {:ok, name} -> {:binary, name}
          :fallback -> parse_disposition_params("name=\"" <> rest, headers)
        end

      {_, disposition} ->
        case after_semicolon(disposition) do
          params when is_binary(params) -> parse_disposition_params(params, headers)
          nil -> {:binary, nil}
        end

      nil ->
        {:binary, nil}
    end
  end

  # Fast path for the common `form-data; name="field"` with no escapes and no trailing params.
  defp fast_simple_name(<<?\\, _::bits>>, _orig, _len), do: :fallback
  defp fast_simple_name(<<?">>, orig, len), do: {:ok, binary_part(orig, 0, len)}
  defp fast_simple_name(<<?", _::bits>>, _orig, _len), do: :fallback
  defp fast_simple_name(<<_, rest::bits>>, orig, len), do: fast_simple_name(rest, orig, len + 1)
  defp fast_simple_name(<<>>, _orig, _len), do: :fallback

  defp parse_disposition_params(params, headers) do
    case Plug.Conn.Utils.params(params) do
      %{"name" => name} = parsed -> handle_disposition(parsed, name, headers)
      _ -> {:binary, nil}
    end
  end

  defp after_semicolon(<<?;, rest::binary>>), do: rest
  defp after_semicolon(<<_, rest::binary>>), do: after_semicolon(rest)
  defp after_semicolon(<<>>), do: nil

  defp handle_disposition(params, name, headers) do
    case params do
      %{"filename" => ""} ->
        :skip

      %{"filename" => filename} ->
        path = Plug.Upload.random_file!("multipart")
        content_type = get_header(headers, "content-type")
        upload = %Plug.Upload{filename: filename, path: path, content_type: content_type}
        {:file, name, path, upload}

      %{"filename*" => ""} ->
        :skip

      %{"filename*" => "utf-8''" <> filename} ->
        filename = URI.decode(filename)

        Plug.Conn.Utils.validate_utf8!(
          filename,
          Plug.Parsers.BadEncodingError,
          "multipart filename"
        )

        path = Plug.Upload.random_file!("multipart")
        content_type = get_header(headers, "content-type")
        upload = %Plug.Upload{filename: filename, path: path, content_type: content_type}
        {:file, name, path, upload}

      %{} ->
        {:binary, name}
    end
  end

  defp get_header(headers, key) do
    case List.keyfind(headers, key, 0) do
      {^key, value} -> value
      nil -> nil
    end
  end

  # Charge the framing too, otherwise parts without headers and
  # headers without name or value would cost nothing.
  #
  # Each part has 6 bytes of framing, "--" and "\r\n\r\n", plus the
  # boundary, which we estimate at 30 bytes. Each header has at least
  # 3 bytes besides its name and value: ":" and "\r\n" but they are
  # represented as tuples of binaries, so count 7 words (56 bytes).
  defp headers_size([{key, value} | tail], acc) do
    headers_size(tail, acc + byte_size(key) + byte_size(value) + 56)
  end

  defp headers_size([], acc), do: acc
end
