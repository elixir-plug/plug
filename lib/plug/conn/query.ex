defmodule Plug.Conn.Query do
  @moduledoc """
  Conveniences for decoding and encoding URL-encoded queries.

  Plug allows developers to build query strings that map to
  Elixir structures in order to make manipulation of such structures
  easier on the server side. Here are some examples:

      iex> decode("foo=bar")["foo"]
      "bar"

  If a value is given more than once, the last value takes precedence:

      iex> decode("foo=bar&foo=baz")["foo"]
      "baz"

  Nested structures can be created via `[key]`:

      iex> decode("foo[bar]=baz")["foo"]["bar"]
      "baz"

  Lists are created with `[]`:

      iex> decode("foo[]=bar&foo[]=baz")["foo"]
      ["bar", "baz"]

  > #### Nesting inside lists {: .error}
  >
  > Nesting inside lists is ambiguous and unspecified behaviour.
  > Therefore, you should not rely on the decoding behaviour of
  > `user[][foo]=1&user[][bar]=2`.
  >
  > As an alternative, you can explicitly specify the keys:
  >
  >     # If foo and bar belong to the same entry
  >     user[0][foo]=1&user[0][bar]=2
  >
  >     # If foo and bar are different entries
  >     user[0][foo]=1&user[1][bar]=2

  Keys without values are treated as empty strings,
  according to https://url.spec.whatwg.org/#application/x-www-form-urlencoded:

      iex> decode("foo")["foo"]
      ""

  Maps can be encoded:

      iex> encode(%{foo: "bar"})
      "foo=bar"

  Encoding keyword lists preserves the order of the fields:

      iex> encode([foo: "bar", baz: "bat"])
      "foo=bar&baz=bat"

  When encoding keyword lists with duplicate keys, the key that comes first
  takes precedence:

      iex> encode([foo: "bar", foo: "bat"])
      "foo=bar"

  Encoding named lists:

      iex> encode(%{foo: ["bar", "baz"]})
      "foo[]=bar&foo[]=baz"

  Encoding nested structures:

      iex> encode(%{foo: %{bar: "baz"}})
      "foo[bar]=baz"

  > #### Brackets in keys {: .warning}
  >
  > Avoid literal `[` and `]` characters in keys. Keys are percent-decoded
  > before nesting is parsed, so percent-encoded brackets (`%5B` and `%5D`)
  > are treated the same as unescaped brackets:
  >
  >     iex> decode("foo%5Bbar%5D=baz")
  >     %{"foo" => %{"bar" => "baz"}}
  >
  > Brackets in keys are preserved when encoding as percent-encoded
  > characters, so you can use `"foo[bar]"` as a key to build nested query
  > parameters:
  >
  >     iex> query = encode(%{"foo[bar]" => "baz"})
  >     "foo%5Bbar%5D=baz"
  >     iex> decode(query)
  >     %{"foo" => %{"bar" => "baz"}}
  >
  > However, encoding and then decoding keys containing brackets may change
  > the structure. For example, `][` in a nested key is interpreted as a
  > separator between nesting levels:
  >
  >     iex> decode(encode(%{"foo" => %{"bar][baz" => "bat"}}))
  >     %{"foo" => %{"bar" => %{"baz" => "bat"}}}

  It is only possible to encode maps inside lists if those maps have exactly one element.
  In this case it is possible to encode the parameters using maps instead of lists:

      iex> encode(%{"list" => [%{"a" => 1, "b" => 2}]})
      ** (ArgumentError) cannot encode maps inside lists when the map has 0 or more than 1 element, got: %{\"a\" => 1, \"b\" => 2}

      iex> encode(%{"list" => %{0 => %{"a" => 1, "b" => 2}}})
      "list[0][a]=1&list[0][b]=2"

  ## Limits

  Keys can be nested at most 32 levels deep. For example, `a[b][c]` has 3 levels.

  The number of params is limited by the `:max_params` option of `decode/3`
  and `decode_init/1`, which defaults to `10_000`. Each key-value pair counts
  as one param, and so does each nested map or list the first time a key
  creates it:

      iex> decode("user[name]=jane&user[email]=jane@example.com", %{}, max_params: 3)
      %{"user" => %{"email" => "jane@example.com", "name" => "jane"}}

      iex> decode("a[b][c]=1", %{}, max_params: 2)
      ** (Plug.Conn.InvalidQueryError) maximum number of query params is 2, got a query with more params. To accept more, increase the :max_params option

  The decoder stores an entry for each param, so its memory usage grows with
  the number of params rather than with the size of the query. A query with
  many short or deeply nested keys can use far more memory than its size.

  Exceeding either limit raises `Plug.Conn.InvalidQueryError`.

  For stateful decoding, see `decode_init/1`, `decode_each/2`, and `decode_done/2`.
  """

  @typedoc """
  Stateful decoder accumulator.

  See `decode_init/1`, `decode_each/2`, and `decode_done/2`.
  """
  @typedoc since: "1.16.0"
  @opaque decoder() :: {map(), non_neg_integer(), non_neg_integer() | :infinity}

  @max_nesting 32
  @max_params 10_000

  @doc """
  Decodes the given `query`.

  The `query` is assumed to be encoded in the "x-www-form-urlencoded" format.
  The format is decoded at first. Then, if `:validate_utf8` is `true`, the
  decoded result is validated for proper UTF-8 encoding.

  Percent-encoded brackets in keys are treated as nesting delimiters, just
  like unescaped brackets. See the module documentation for limitations.

  `initial` is the initial "accumulator" where decoded values will be added.

  ## Options

    * `:invalid_exception` - the exception module to raise on errors with
      decoding. Defaults to `Plug.Conn.InvalidQueryError`.

    * `:validate_utf8` - whether to validate that decoded keys and values are
      UTF-8 encoded. It may also be an atom with a custom exception to raise.
      Defaults to `true`.

    * `:max_params` - the maximum number of params, see "Limits" in the module
      documentation. Use `:infinity` to disable the limit. Defaults to `10_000`.

  The third argument may also be the exception module, as in `decode/4`.
  """
  @spec decode(String.t(), Enumerable.t(), keyword() | module()) ::
          %{optional(String.t()) => term()}
  def decode(query, initial \\ [], opts \\ [])

  def decode(query, initial, []) do
    decode_query(query, initial, Plug.Conn.InvalidQueryError, true, @max_params)
  end

  def decode(query, initial, opts) when is_list(opts) do
    invalid_exception = Keyword.get(opts, :invalid_exception, Plug.Conn.InvalidQueryError)
    validate_utf8 = Keyword.get(opts, :validate_utf8, true)
    max_params = validate_max_params!(Keyword.get(opts, :max_params, @max_params))
    decode_query(query, initial, invalid_exception, validate_utf8, max_params)
  end

  def decode(query, initial, invalid_exception) when is_atom(invalid_exception) do
    decode_query(query, initial, invalid_exception, true, @max_params)
  end

  @deprecated "Use decode/3 with options"
  def decode(query, initial, invalid_exception, validate_utf8) do
    decode_query(query, initial, invalid_exception, validate_utf8, @max_params)
  end

  defp decode_query("", initial, _invalid_exception, _validate_utf8, _max_params)
       when initial === [] or initial === %{},
       do: %{}

  defp decode_query("", initial, _invalid_exception, _validate_utf8, _max_params),
    do: Map.new(initial)

  defp decode_query(query, initial, invalid_exception, validate_utf8, max_params)
       when is_binary(query) do
    ctx = {max_params, invalid_exception, validate_utf8, initial}
    decode_flat_key(query, query, 0, 0, [], 0, ctx)
  end

  # Single-pass flat fast path: scans clean ASCII keys without brackets, `%`, or `+`.
  defp decode_flat_key(<<?&, rest::binary>>, orig, start, 0, acc, count, ctx) do
    decode_flat_key(rest, orig, start + 1, 0, acc, count, ctx)
  end

  defp decode_flat_key(<<?&, rest::binary>>, orig, start, len, acc, count, {max, _, _, _} = ctx) do
    count = count + 1
    check_params!(count, max)
    key = binary_part(orig, start, len)
    decode_flat_key(rest, orig, start + len + 1, 0, [{key, ""} | acc], count, ctx)
  end

  defp decode_flat_key(<<?=, rest::binary>>, orig, start, len, acc, count, ctx) do
    key = binary_part(orig, start, len)
    decode_flat_val(rest, orig, start + len + 1, 0, key, acc, count, ctx)
  end

  defp decode_flat_key(<<b, rest::binary>>, orig, start, len, acc, count, ctx)
       when b <= 127 and b != ?% and b != ?+ and b != ?[ do
    decode_flat_key(rest, orig, start, len + 1, acc, count, ctx)
  end

  defp decode_flat_key(
         <<?[, rest::binary>>,
         orig,
         start,
         len,
         acc,
         count,
         {_, exc, utf8, _} = ctx
       ) do
    {key, val, next_rest, next_pos} = scan_pair(rest, orig, start, len + 1, false, exc, utf8)
    finish_maybe_nested_pair(next_rest, orig, next_pos, key, val, acc, count, ctx)
  end

  defp decode_flat_key(<<_, rest::binary>>, orig, start, len, acc, count, {_, exc, utf8, _} = ctx) do
    {key, val, next_rest, next_pos} = scan_pair(rest, orig, start, len + 1, true, exc, utf8)
    finish_maybe_nested_pair(next_rest, orig, next_pos, key, val, acc, count, ctx)
  end

  defp decode_flat_key(<<>>, _orig, _start, 0, acc, _count, {_, _, _, init}) do
    finalize_flat(acc, init)
  end

  defp decode_flat_key(<<>>, orig, start, len, acc, count, {max, _, _, init}) do
    count = count + 1
    check_params!(count, max)
    key = binary_part(orig, start, len)
    finalize_flat([{key, ""} | acc], init)
  end

  # Clean ASCII value scan in flat mode.
  defp decode_flat_val(
         <<?&, rest::binary>>,
         orig,
         start,
         len,
         key,
         acc,
         count,
         {max, _, _, _} = ctx
       ) do
    count = count + 1
    check_params!(count, max)
    val = binary_part(orig, start, len)
    decode_flat_key(rest, orig, start + len + 1, 0, [{key, val} | acc], count, ctx)
  end

  defp decode_flat_val(<<b, rest::binary>>, orig, start, len, key, acc, count, ctx)
       when b <= 127 and b != ?% and b != ?+ do
    decode_flat_val(rest, orig, start, len + 1, key, acc, count, ctx)
  end

  defp decode_flat_val(
         <<_, rest::binary>>,
         orig,
         start,
         len,
         key,
         acc,
         count,
         {max, exc, utf8, init} = ctx
       ) do
    {val, next_rest, next_pos} = scan_value(rest, orig, start, len + 1, true, exc, utf8)
    count = count + 1
    check_params!(count, max)
    acc = [{key, val} | acc]

    case next_rest do
      <<>> -> finalize_flat(acc, init)
      _ -> decode_flat_key(next_rest, orig, next_pos, 0, acc, count, ctx)
    end
  end

  defp decode_flat_val(<<>>, orig, start, len, key, acc, count, {max, _, _, init}) do
    count = count + 1
    check_params!(count, max)
    val = binary_part(orig, start, len)
    finalize_flat([{key, val} | acc], init)
  end

  defp finish_maybe_nested_pair(
         rest,
         orig,
         pos,
         key,
         val,
         acc,
         count,
         {max, exc, utf8, init} = ctx
       ) do
    if nested_key?(key) do
      decoder = decode_each({key, val}, {%{root: acc}, count, max})
      decoder = decode_nested_loop(rest, orig, pos, decoder, exc, utf8)
      decode_done(decoder, init)
    else
      count = count + 1
      check_params!(count, max)
      acc = [{key, val} | acc]

      case rest do
        <<>> -> finalize_flat(acc, init)
        _ -> decode_flat_key(rest, orig, pos, 0, acc, count, ctx)
      end
    end
  end

  defp nested_key?(""), do: false
  defp nested_key?(key), do: :binary.last(key) == ?] and find_open_bracket(key, 0) > 0

  # Once a nested key is seen, continue single-pass scanning into the full decoder.
  defp decode_nested_loop(<<>>, _orig, _pos, decoder, _exc, _utf8), do: decoder

  defp decode_nested_loop(<<?&, rest::binary>>, orig, pos, decoder, exc, utf8) do
    decode_nested_loop(rest, orig, pos + 1, decoder, exc, utf8)
  end

  defp decode_nested_loop(rest, orig, pos, decoder, exc, utf8) do
    {key, val, next_rest, next_pos} = scan_pair(rest, orig, pos, 0, false, exc, utf8)
    decoder = decode_each({key, val}, decoder)
    decode_nested_loop(next_rest, orig, next_pos, decoder, exc, utf8)
  end

  defp scan_pair(<<?=, rest::binary>>, orig, start, len, dirty?, exc, utf8) do
    raw_key = binary_part(orig, start, len)
    key = if dirty?, do: decode_www_form(raw_key, exc, utf8), else: raw_key
    {val, next_rest, next_pos} = scan_value(rest, orig, start + len + 1, 0, false, exc, utf8)
    {key, val, next_rest, next_pos}
  end

  defp scan_pair(<<?&, rest::binary>>, orig, start, len, dirty?, exc, utf8) do
    raw_key = binary_part(orig, start, len)
    key = if dirty?, do: decode_www_form(raw_key, exc, utf8), else: raw_key
    {key, "", rest, start + len + 1}
  end

  defp scan_pair(<<b, rest::binary>>, orig, start, len, dirty?, exc, utf8)
       when b <= 127 and b != ?% and b != ?+ do
    scan_pair(rest, orig, start, len + 1, dirty?, exc, utf8)
  end

  defp scan_pair(<<_, rest::binary>>, orig, start, len, _dirty?, exc, utf8) do
    scan_pair(rest, orig, start, len + 1, true, exc, utf8)
  end

  defp scan_pair(<<>>, orig, start, len, dirty?, exc, utf8) do
    raw_key = binary_part(orig, start, len)
    key = if dirty?, do: decode_www_form(raw_key, exc, utf8), else: raw_key
    {key, "", <<>>, start + len}
  end

  defp scan_value(<<?&, rest::binary>>, orig, start, len, dirty?, exc, utf8) do
    raw = binary_part(orig, start, len)
    val = if dirty?, do: decode_www_form(raw, exc, utf8), else: raw
    {val, rest, start + len + 1}
  end

  defp scan_value(<<b, rest::binary>>, orig, start, len, dirty?, exc, utf8)
       when b <= 127 and b != ?% and b != ?+ do
    scan_value(rest, orig, start, len + 1, dirty?, exc, utf8)
  end

  defp scan_value(<<_, rest::binary>>, orig, start, len, _dirty?, exc, utf8) do
    scan_value(rest, orig, start, len + 1, true, exc, utf8)
  end

  defp scan_value(<<>>, orig, start, len, dirty?, exc, utf8) do
    raw = binary_part(orig, start, len)
    val = if dirty?, do: decode_www_form(raw, exc, utf8), else: raw
    {val, <<>>, start + len}
  end

  defp finalize_flat(acc, initial) when initial === [] or initial === %{},
    do: acc |> Enum.reverse() |> Map.new()

  defp finalize_flat(acc, initial),
    do: acc |> Enum.reverse(Enum.to_list(initial)) |> Map.new()

  defp decode_www_form(value, invalid_exception, validate_utf8) do
    binary = URI.decode_www_form(value)

    case validate_utf8 do
      true -> Plug.Conn.Utils.validate_utf8!(binary, invalid_exception, "urlencoded params")
      false -> :ok
      module -> Plug.Conn.Utils.validate_utf8!(binary, module, "urlencoded params")
    end

    binary
  end

  @doc """
  Starts a stateful decoder.

  Use `decode_each/2` and `decode_done/2` to decode and complete.
  See `decode_each/2` for examples.

  ## Options

    * `:max_params` - the maximum number of params, see "Limits" in the module
      documentation. Use `:infinity` to disable the limit. Defaults to `10_000`.

  """
  @spec decode_init(keyword()) :: decoder()
  def decode_init(opts \\ []) do
    max_params = validate_max_params!(Keyword.get(opts, :max_params, @max_params))
    {%{root: []}, 0, max_params}
  end

  defp validate_max_params!(max) when (is_integer(max) and max >= 0) or max == :infinity, do: max

  defp validate_max_params!(other) do
    raise ArgumentError,
          ":max_params must be a non-negative integer or :infinity, got: #{inspect(other)}"
  end

  @doc """
  Decodes the given `pair` tuple.

  It parses the key and stores the value into the current
  accumulator `decoder`. The keys and values are not assumed to be
  encoded in `"x-www-form-urlencoded"`.

  Multipart parts may be passed as `{key, headers, value}`. The headers are
  ignored, and parts with a `nil` key are skipped.

  ## Examples

      iex> decoder = Plug.Conn.Query.decode_init()
      iex> decoder = Plug.Conn.Query.decode_each({"foo", "bar"}, decoder)
      iex> decoder = Plug.Conn.Query.decode_each({"baz", "bat"}, decoder)
      iex> Plug.Conn.Query.decode_done(decoder)
      %{"baz" => "bat", "foo" => "bar"}

  """
  @spec decode_each({binary(), term()} | {binary() | nil, term(), term()}, decoder()) :: decoder()
  def decode_each(pair, decoder)

  def decode_each({key, value}, {%{root: root} = map, count, max}) do
    # Examples:
    #
    #     users
    #     #=> [{:root, "users"}]
    #
    #     users[foo]
    #     #=> [{"users", "foo"}, {:root, "users"}]
    #
    #     users[foo][bar]
    #     #=> [{"users[foo]", "bar"}, {"users", "foo"}, {:root, "users"}]
    #
    with true <- key != "",
         ?] <- :binary.last(key),
         pos when pos > 0 <- find_open_bracket(key, 0) do
      root_key = binary_part(key, 0, pos)
      next_pos = pos + 1
      rest = binary_part(key, next_pos, byte_size(key) - next_pos)
      keys = split_keys(rest, key, next_pos, next_pos, root_key, [{:root, root_key}], 1)
      insert_keys(keys, value, map, count, max)
    else
      _ ->
        count = count + 1
        check_params!(count, max)
        {%{map | root: [{key, value} | root]}, count, max}
    end
  end

  def decode_each({nil, _headers, _value}, decoder), do: decoder
  def decode_each({key, _headers, value}, decoder), do: decode_each({key, value}, decoder)

  defp find_open_bracket(<<?[, _::binary>>, pos), do: pos
  defp find_open_bracket(<<_, rest::binary>>, pos), do: find_open_bracket(rest, pos + 1)
  defp find_open_bracket(<<>>, _pos), do: -1

  defp split_keys(<<?], ?[, rest::binary>>, binary, current_pos, start_pos, level, acc, count) do
    count = count + 1
    check_nesting!(count)

    value = split_key(binary, current_pos, start_pos)
    next_level = binary_part(binary, 0, current_pos + 1)
    current_pos = current_pos + 2
    acc = [{level, value} | acc]
    split_keys(rest, binary, current_pos, current_pos, next_level, acc, count)
  end

  defp split_keys(<<?]>>, binary, current_pos, start_pos, level, acc, count) do
    count = count + 1
    check_nesting!(count)

    value = split_key(binary, current_pos, start_pos)
    [{level, value} | acc]
  end

  defp split_keys(<<_, rest::binary>>, binary, current_pos, start_pos, level, acc, count) do
    split_keys(rest, binary, current_pos + 1, start_pos, level, acc, count)
  end

  defp split_key(_binary, start, start), do: nil
  defp split_key(binary, current, start), do: binary_part(binary, start, current - start)

  defp check_nesting!(count) when count > @max_nesting do
    message = "maximum query nesting is #{@max_nesting}, got a query with #{count} keys"
    raise Plug.Conn.InvalidQueryError, message: message
  end

  defp check_nesting!(_count), do: :ok

  # Each insertion adds one entry to the decoder, so the count
  # bounds the memory used by the decoder.
  defp insert_keys([{level, key} | rest], value, map, count, max) do
    count = count + 1
    check_params!(count, max)

    case map do
      %{^level => entries} ->
        {%{map | level => [{key, value} | entries]}, count, max}

      %{} ->
        map = Map.put(map, level, [{key, value}])
        insert_keys(rest, [:pointer | level], map, count, max)
    end
  end

  defp insert_keys([], _value, map, count, max) do
    {map, count, max}
  end

  defp check_params!(count, max) when is_integer(max) and count > max do
    message =
      "maximum number of query params is #{max}, got a query with more params. " <>
        "To accept more, increase the :max_params option"

    raise Plug.Conn.InvalidQueryError, message: message
  end

  defp check_params!(_count, _max), do: :ok

  @doc """
  Finishes stateful decoding and returns a map with the decoded pairs.

  `decoder` is the stateful decoder returned by `decode_init/1` and `decode_each/2`.
  `initial` is an enumerable of key-value pairs that functions as the initial
  accumulator for the returned map (see examples below).

  ## Examples

      iex> decoder = Plug.Conn.Query.decode_init()
      iex> decoder = Plug.Conn.Query.decode_each({"foo", "bar"}, decoder)
      iex> Plug.Conn.Query.decode_done(decoder, %{"initial" => true})
      %{"foo" => "bar", "initial" => true}

  """
  @spec decode_done(decoder(), Enumerable.t()) :: %{optional(String.t()) => term()}
  def decode_done({%{root: root} = map, _count, _max}, initial \\ []) do
    initial = if initial === [] or initial === %{}, do: [], else: Enum.to_list(initial)
    finalize_map(root, initial, map)
  end

  defp finalize_pointer(key, map) do
    case Map.fetch!(map, key) do
      [{nil, _} | _] = entries -> finalize_list(entries, [], map)
      entries -> finalize_map(entries, [], map)
    end
  end

  defp finalize_map([{key, [:pointer | pointer]} | rest], acc, map),
    do: finalize_map(rest, [{key, finalize_pointer(pointer, map)} | acc], map)

  defp finalize_map([{nil, _} | rest], acc, map),
    do: finalize_map(rest, acc, map)

  defp finalize_map([{_, _} = kv | rest], acc, map),
    do: finalize_map(rest, [kv | acc], map)

  defp finalize_map([], acc, _map),
    do: Map.new(acc)

  defp finalize_list([{nil, [:pointer | pointer]} | rest], acc, map),
    do: finalize_list(rest, [finalize_pointer(pointer, map) | acc], map)

  defp finalize_list([{nil, value} | rest], acc, map),
    do: finalize_list(rest, [value | acc], map)

  defp finalize_list([{_, _} | rest], acc, map),
    do: finalize_list(rest, acc, map)

  defp finalize_list([], acc, _map),
    do: acc

  @doc """
  Decodes the given tuple and stores it in the given accumulator.

  It parses the key and stores the value into the current
  accumulator. The keys and values are not assumed to be
  encoded in "x-www-form-urlencoded".

  Parameter lists are added to the accumulator in reverse
  order, so be sure to pass the parameters in reverse order.
  """
  @deprecated "Use decode_init/0, decode_each/2, and decode_done/2 instead"
  def decode_pair({key, value} = _pair, acc) do
    if key != "" and :binary.last(key) == ?] do
      # Remove trailing ]
      subkey = :binary.part(key, 0, byte_size(key) - 1)

      # Split the first [ then we will split on remaining ][.
      #
      #     users[address][street #=> [ "users", "address][street" ]
      #
      pattern = :binary.compile_pattern("][")
      parts = :binary.split(subkey, "[")
      assign_split(parts, value, acc, pattern, 1)
    else
      assign_map(acc, key, value)
    end
  end

  defp assign_split(["", rest], value, acc, pattern, count) do
    check_nesting!(count)
    parts = :binary.split(rest, pattern)

    case acc do
      [_ | _] -> [assign_split(parts, value, :none, pattern, count + 1) | acc]
      :none -> [assign_split(parts, value, :none, pattern, count + 1)]
      _ -> acc
    end
  end

  defp assign_split([key, rest], value, acc, pattern, count) do
    check_nesting!(count)
    parts = :binary.split(rest, pattern)

    case acc do
      %{^key => current} when is_list(current) or is_map(current) ->
        value = assign_split(parts, value, current, pattern, count + 1)
        Map.put(acc, key, value)

      %{^key => _} ->
        acc

      %{} ->
        value = assign_split(parts, value, :none, pattern, count + 1)
        Map.put(acc, key, value)

      _ ->
        %{key => assign_split(parts, value, :none, pattern, count + 1)}
    end
  end

  defp assign_split([""], nil, acc, _pattern, count) do
    check_nesting!(count)

    case acc do
      [_ | _] -> acc
      _ -> []
    end
  end

  defp assign_split([""], value, acc, _pattern, count) do
    check_nesting!(count)

    case acc do
      [_ | _] -> [value | acc]
      :none -> [value]
      _ -> acc
    end
  end

  defp assign_split([key], value, acc, _pattern, count) do
    check_nesting!(count)
    assign_map(acc, key, value)
  end

  defp assign_map(acc, key, value) do
    case acc do
      %{^key => _} -> acc
      %{} -> Map.put(acc, key, value)
      _ -> %{key => value}
    end
  end

  @doc """
  Encodes the given map or list of tuples.

  Brackets in keys are preserved as percent-encoded characters, so keys such
  as `"foo[bar]"` can be used to build nested query parameters. See the module
  documentation for examples and limitations when decoding with `decode/4`.
  """
  @spec encode(Enumerable.t(), (term() -> binary())) :: binary()
  def encode(kv, encoder \\ &to_string/1) do
    IO.iodata_to_binary(encode_pair("", kv, encoder))
  end

  # covers structs
  defp encode_pair(field, %{__struct__: struct} = map, encoder) when is_atom(struct) do
    [field, ?= | encode_value(map, encoder)]
  end

  # covers maps
  defp encode_pair(parent_field, %{} = map, encoder) do
    encode_kv(map, parent_field, encoder)
  end

  # covers keyword lists
  defp encode_pair(parent_field, list, encoder) when is_list(list) and is_tuple(hd(list)) do
    encode_kv(Enum.uniq_by(list, &elem(&1, 0)), parent_field, encoder)
  end

  # covers non-keyword lists
  defp encode_pair(parent_field, list, encoder) when is_list(list) do
    field = parent_field <> "[]"

    Enum.map_intersperse(list, ?&, fn
      value when is_map(value) and map_size(value) != 1 ->
        raise ArgumentError,
              "cannot encode maps inside lists when the map has 0 or more than 1 element, " <>
                "got: #{inspect(value)}"

      value ->
        encode_pair(field, value, encoder)
    end)
  end

  # covers nil
  defp encode_pair(field, nil, _encoder) do
    [field, ?=]
  end

  # encoder fallback
  defp encode_pair(field, value, encoder) do
    [field, ?= | encode_value(value, encoder)]
  end

  defp encode_kv(kv, parent_field, encoder) do
    mapper = fn
      {_, value} when value in [%{}, []] ->
        []

      {field, value} ->
        field =
          if parent_field == "" do
            encode_key(field)
          else
            parent_field <> "[" <> encode_key(field) <> "]"
          end

        [?&, encode_pair(field, value, encoder)]
    end

    kv
    |> Enum.flat_map(mapper)
    |> prune()
  end

  defp encode_key(item) do
    item |> to_string |> URI.encode_www_form()
  end

  defp encode_value(item, encoder) do
    item |> encoder.() |> URI.encode_www_form()
  end

  defp prune([?& | t]), do: t
  defp prune([]), do: []
end
