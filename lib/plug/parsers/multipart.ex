defmodule Plug.Parsers.MULTIPART do
  @moduledoc """
  Parses multipart request body.

  ## Options

  All options supported by `Plug.Conn.read_body/2` are also supported here.
  They are repeated here for convenience:

    * `:length` - sets the maximum number of bytes to read from the request,
      defaults to 8_000_000 bytes

    * `:read_length` - sets the amount of bytes to read at one time from the
      underlying socket to fill the chunk, defaults to 1_000_000 bytes

    * `:read_timeout` - sets the timeout for each socket read, defaults to
      15_000ms

  So by default, `Plug.Parsers` will read 1_000_000 bytes at a time from the
  socket with an overall limit of 8_000_000 bytes.

  Besides the options supported by `Plug.Conn.read_body/2`, the multipart parser
  also checks for:

    * `:binary_length` - sets the maximum number of bytes buffered in memory:
      the bodies of parts without a filename plus the headers of every part.
      Defaults to the value of `:length`. Parts with a filename are written to
      disk and count only towards `:length`, so setting this lower than `:length`
      accepts large file uploads without letting other parts buffer as much in
      memory

    * `:validate_utf8` - specifies whether multipart body parts should be validated
      as utf8 binaries. It is either a boolean or a custom exception to raise

    * `:multipart_to_params` - a MFA that receives the multipart headers and the
      connection and it must return a tuple of `{:ok, params, conn}`

  ## Multipart to params

  Once all multiparts are collected, they must be converted to params and this
  can be customized with an MFA. The default implementation of this function
  is equivalent to:

      def multipart_to_params(parts, conn) do
        acc =
          for {name, _headers, body} <- Enum.reverse(parts),
              name != nil,
              reduce: Plug.Conn.Query.decode_init() do
            acc -> Plug.Conn.Query.decode_each({name, body}, acc)
          end

        {:ok, Plug.Conn.Query.decode_done(acc), conn}
      end

  As you can notice, it discards all multiparts without a name. If you want
  to keep the unnamed parts, you can store all of them under a known prefix,
  such as:

      def multipart_to_params(parts, conn) do
        acc =
          for {name, _headers, body} <- Enum.reverse(parts),
              name != nil,
              reduce: Plug.Conn.Query.decode_init() do
            acc -> Plug.Conn.Query.decode_each({name || "_parts[]", body}, acc)
          end

        {:ok, Plug.Conn.Query.decode_done(acc), conn}
      end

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
          length = System.fetch_env!("UPLOAD_LIMIT") |> String.to_integer
          opts = @multipart.init([length: length] ++ opts)
          @multipart.parse(conn, "multipart", subtype, headers, opts)
        end

        def parse(conn, _type, _subtype, _headers, _opts) do
          {:next, conn}
        end
      end

  """

  @behaviour Plug.Parsers

  @impl true
  def init(opts) do
    # Remove the length from options as it would attempt
    # to eagerly read the body on the limit value.
    {limit, opts} = Keyword.pop(opts, :length, 8_000_000)
    {binary_limit, opts} = Keyword.pop(opts, :binary_length, limit)

    # The read length is now our effective length per call.
    {read_length, opts} = Keyword.pop(opts, :read_length, 1_000_000)
    opts = [length: read_length, read_length: read_length] ++ opts

    unless is_integer(limit) do
      raise ":length option for Plug.Parsers.MULTIPART must be an integer"
    end

    unless is_integer(binary_limit) do
      raise ":binary_length option for Plug.Parsers.MULTIPART must be an integer"
    end

    m2p = opts[:multipart_to_params] || {__MODULE__, :multipart_to_params, [opts]}
    {m2p, limit, binary_limit, opts}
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
  def multipart_to_params(acc, conn, _opts) do
    acc =
      List.foldr(acc, Plug.Conn.Query.decode_init(), fn
        {nil, _headers, _body}, acc -> acc
        {name, _headers, body}, acc -> Plug.Conn.Query.decode_each({name, body}, acc)
      end)

    {:ok, Plug.Conn.Query.decode_done(acc), conn}
  end

  ## Multipart

  defp parse_multipart(conn, {m2p, limit, binary_limit, opts}) do
    read_result = read_part_headers(conn, limit, binary_limit, opts)

    case parse_multipart(read_result, limit, binary_limit, opts, []) do
      {:ok, limit, binary_limit, acc, conn} ->
        if limit >= 0 and binary_limit >= 0 do
          {mod, fun, args} = m2p
          apply(mod, fun, [acc, conn | args])
        else
          {:error, :too_large, conn}
        end

      {:error, :too_large, conn} ->
        {:error, :too_large, conn}
    end
  end

  defp parse_multipart({:ok, headers, conn}, limit, binary_limit, opts, acc)
       when limit >= 0 and binary_limit >= 0 do
    {conn, limit, binary_limit, acc} =
      parse_multipart_headers(headers, conn, limit, binary_limit, opts, acc)

    if limit >= 0 and binary_limit >= 0 do
      read_result = read_part_headers(conn, limit, binary_limit, opts)
      parse_multipart(read_result, limit, binary_limit, opts, acc)
    else
      {:ok, limit, binary_limit, acc, conn}
    end
  end

  defp parse_multipart({:error, :too_large, conn}, _limit, _binary_limit, _opts, _acc) do
    {:error, :too_large, conn}
  end

  defp parse_multipart({:ok, _headers, conn}, limit, binary_limit, _opts, acc) do
    {:ok, limit, binary_limit, acc, conn}
  end

  defp parse_multipart({:done, conn}, limit, binary_limit, _opts, acc) do
    {:ok, limit, binary_limit, acc, conn}
  end

  defp parse_multipart_headers(headers, conn, limit, binary_limit, opts, acc) do
    # Headers are read into memory, so they count towards both limits.
    headers_size = headers_size(headers)
    limit = limit - headers_size
    binary_limit = binary_limit - headers_size

    case multipart_type(headers) do
      {:binary, name} ->
        budget = min(limit, binary_limit)

        {:ok, left, body, conn} =
          parse_multipart_body(Plug.Conn.read_part_body(conn, opts), budget, opts, "")

        case Keyword.get(opts, :validate_utf8, true) do
          true ->
            Plug.Conn.Utils.validate_utf8!(body, Plug.Parsers.BadEncodingError, "multipart body")

          false ->
            :ok

          module ->
            Plug.Conn.Utils.validate_utf8!(body, module, "multipart body")
        end

        used = budget - left
        {conn, limit - used, binary_limit - used, [{name, headers, body} | acc]}

      {:file, name, path, %Plug.Upload{} = uploaded} ->
        {:ok, file} = File.open(path, [:write, :binary, :delayed_write, :raw])

        {:ok, limit, conn} =
          parse_multipart_file(Plug.Conn.read_part_body(conn, opts), limit, opts, file)

        :ok = File.close(file)
        {conn, limit, binary_limit, [{name, headers, uploaded} | acc]}

      :skip ->
        {:ok, limit, conn} =
          parse_multipart_skip(Plug.Conn.read_part_body(conn, opts), limit, opts)

        {conn, limit, binary_limit, acc}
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

  defp read_part_headers(conn, limit, binary_limit, opts) do
    headers_length = limit |> min(binary_limit) |> min(Keyword.fetch!(opts, :length))
    Plug.Conn.read_part_headers(conn, Keyword.put(opts, :length, headers_length))
  end
end
