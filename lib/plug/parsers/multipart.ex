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
    if Keyword.has_key?(opts, :length) and not Keyword.has_key?(opts, :file_length) do
      IO.warn(
        ":length was given to Plug.Parsers.MULTIPART without :file_length. " <>
          ":length now limits only the multipart parts kept in memory (parts " <>
          "without a filename and the headers of all parts), while :file_length " <>
          "limits uploaded files. For backwards compatibility, :file_length " <>
          "defaults to :length when it is not given. To silence this warning, " <>
          "set :file_length to the maximum size of uploads and :length to the " <>
          "maximum size of the remaining parts, which typically can be lower, " <>
          "for example: {:multipart, length: 1_000_000, file_length: 20_000_000}"
      )
    end

    # Remove the length from options as it would attempt
    # to eagerly read the body on the limit value.
    #
    # If only :length is given, files are limited by it too,
    # as that was the behaviour before :file_length existed.
    {file_limit, opts} = Keyword.pop(opts, :file_length, Keyword.get(opts, :length, 8_000_000))
    {limit, opts} = Keyword.pop(opts, :length, 1_000_000)

    # The read length is now our effective length per call.
    {read_length, opts} = Keyword.pop(opts, :read_length, 1_000_000)
    opts = [length: read_length, read_length: read_length] ++ opts

    unless is_integer(limit) do
      raise ":length option for Plug.Parsers.MULTIPART must be an integer"
    end

    unless is_integer(file_limit) do
      raise ":file_length option for Plug.Parsers.MULTIPART must be an integer"
    end

    # Validates the :max_params option
    _ = Plug.Conn.Query.decode_init(Keyword.take(opts, [:max_params]))
    opts = Keyword.put_new(opts, :max_params, @max_params)
    m2p = opts[:multipart_to_params] || Plug.Conn.Query
    m2p = if is_tuple(m2p), do: DeprecatedToParams.init(opts), else: m2p
    {m2p, {file_limit, limit}, opts}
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
    {decoder, init_opts} = if is_tuple(m2p), do: m2p, else: {m2p, opts}
    acc = decoder.decode_init(init_opts)
    read_result = read_part_headers(conn, limits, opts)
    max_parts = Keyword.get(opts, :max_params, @max_params)

    case parse_multipart(read_result, limits, max_parts, {decoder, opts}, acc) do
      {:ok, limits, acc, conn} ->
        if within_limits?(limits) do
          finish_multipart(decoder, acc, conn)
        else
          {:error, :too_large, conn}
        end

      {:error, :too_large, conn} ->
        {:error, :too_large, conn}
    end
  end

  defp finish_multipart(DeprecatedToParams, acc, conn),
    do: DeprecatedToParams.decode_done(acc, conn)

  defp finish_multipart(decoder, acc, conn), do: {:ok, decoder.decode_done(acc), conn}

  defp within_limits?({file_limit, limit}), do: file_limit >= 0 and limit >= 0

  defp parse_multipart(
         {:ok, headers, conn},
         {file_limit, limit} = limits,
         parts_left,
         {decoder, opts} = state,
         acc
       )
       when file_limit >= 0 and limit >= 0 do
    # Count the part before reading it, so the parser stops
    # before it keeps the headers and body of too many parts.
    parts_left = count_part!(parts_left, opts)
    {conn, limits, acc} = parse_multipart_headers(headers, conn, limits, opts, decoder, acc)

    if within_limits?(limits) do
      read_result = read_part_headers(conn, limits, opts)
      parse_multipart(read_result, limits, parts_left, state, acc)
    else
      {:ok, limits, acc, conn}
    end
  end

  defp parse_multipart({:error, :too_large, conn}, _limits, _parts_left, _opts, _acc) do
    {:error, :too_large, conn}
  end

  defp parse_multipart({:ok, _headers, conn}, limits, _parts_left, _opts, acc) do
    {:ok, limits, acc, conn}
  end

  defp parse_multipart({:done, conn}, limits, _parts_left, _opts, acc) do
    {:ok, limits, acc, conn}
  end

  defp count_part!(:infinity, _opts), do: :infinity

  defp count_part!(0, opts) do
    max = Keyword.get(opts, :max_params, @max_params)

    message =
      "maximum number of multipart parts is #{max}, got a request with more parts. " <>
        "To accept more, increase the :max_params option"

    raise Plug.Conn.InvalidQueryError, message: message
  end

  defp count_part!(parts_left, _opts), do: parts_left - 1

  defp parse_multipart_headers(headers, conn, {file_limit, limit}, opts, decoder, acc) do
    # Headers are kept in memory, so they count towards the length.
    limit = limit - headers_size(headers)

    case multipart_type(headers) do
      {:binary, name} ->
        {:ok, limit, body, conn} =
          parse_multipart_body(Plug.Conn.read_part_body(conn, opts), limit, opts, "")

        case Keyword.get(opts, :validate_utf8, true) do
          true ->
            Plug.Conn.Utils.validate_utf8!(body, Plug.Parsers.BadEncodingError, "multipart body")

          false ->
            :ok

          module ->
            Plug.Conn.Utils.validate_utf8!(body, module, "multipart body")
        end

        {conn, {file_limit, limit}, decoder.decode_each({name, headers, body}, acc)}

      {:file, name, path, %Plug.Upload{} = uploaded} ->
        {:ok, file} = File.open(path, [:write, :binary, :delayed_write, :raw])

        {:ok, file_limit, conn} =
          parse_multipart_file(Plug.Conn.read_part_body(conn, opts), file_limit, opts, file)

        :ok = File.close(file)
        {conn, {file_limit, limit}, decoder.decode_each({name, headers, uploaded}, acc)}

      :skip ->
        {:ok, file_limit, conn} =
          parse_multipart_skip(Plug.Conn.read_part_body(conn, opts), file_limit, opts)

        {conn, {file_limit, limit}, acc}
    end
  end

  defp parse_multipart_body({:more, tail, conn}, limit, opts, body)
       when limit >= byte_size(tail) do
    read_result = Plug.Conn.read_part_body(conn, opts)
    parse_multipart_body(read_result, limit - byte_size(tail), opts, body <> tail)
  end

  defp parse_multipart_body({:more, tail, conn}, limit, _opts, body) do
    {:ok, limit - byte_size(tail), body, conn}
  end

  defp parse_multipart_body({:ok, tail, conn}, limit, _opts, body)
       when limit >= byte_size(tail) do
    {:ok, limit - byte_size(tail), body <> tail, conn}
  end

  defp parse_multipart_body({:ok, tail, conn}, limit, _opts, body) do
    {:ok, limit - byte_size(tail), body, conn}
  end

  defp parse_multipart_file({:more, tail, conn}, limit, opts, file)
       when limit >= byte_size(tail) do
    IO.binwrite(file, tail)
    read_result = Plug.Conn.read_part_body(conn, opts)
    parse_multipart_file(read_result, limit - byte_size(tail), opts, file)
  end

  defp parse_multipart_file({:more, tail, conn}, limit, _opts, _file) do
    {:ok, limit - byte_size(tail), conn}
  end

  defp parse_multipart_file({:ok, tail, conn}, limit, _opts, file)
       when limit >= byte_size(tail) do
    IO.binwrite(file, tail)
    {:ok, limit - byte_size(tail), conn}
  end

  defp parse_multipart_file({:ok, tail, conn}, limit, _opts, _file) do
    {:ok, limit - byte_size(tail), conn}
  end

  defp parse_multipart_skip({:more, tail, conn}, limit, opts)
       when limit >= byte_size(tail) do
    read_result = Plug.Conn.read_part_body(conn, opts)
    parse_multipart_skip(read_result, limit - byte_size(tail), opts)
  end

  defp parse_multipart_skip({:more, tail, conn}, limit, _opts) do
    {:ok, limit - byte_size(tail), conn}
  end

  defp parse_multipart_skip({:ok, tail, conn}, limit, _opts)
       when limit >= byte_size(tail) do
    {:ok, limit - byte_size(tail), conn}
  end

  defp parse_multipart_skip({:ok, tail, conn}, limit, _opts) do
    {:ok, limit - byte_size(tail), conn}
  end

  ## Helpers

  defp multipart_type(headers) do
    with {_, disposition} <- List.keyfind(headers, "content-disposition", 0),
         [_, params] <- :binary.split(disposition, ";"),
         %{"name" => name} = params <- Plug.Conn.Utils.params(params) do
      handle_disposition(params, name, headers)
    else
      _ -> {:binary, nil}
    end
  end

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
  defp headers_size(headers) do
    Enum.reduce(headers, 6 + 30, fn {key, value}, acc ->
      acc + byte_size(key) + byte_size(value) + 56
    end)
  end

  defp read_part_headers(conn, {_file_limit, limit}, opts) do
    headers_length = min(limit, Keyword.fetch!(opts, :length))
    Plug.Conn.read_part_headers(conn, Keyword.put(opts, :length, headers_length))
  end
end
