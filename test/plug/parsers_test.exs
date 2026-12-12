defmodule Plug.ParsersTest do
  use ExUnit.Case, async: true

  import Plug.Test
  import Plug.Conn

  defmodule BodyReader do
    def read_body(conn, opts) do
      {:ok, body, conn} = Plug.Conn.read_body(conn, opts)
      {:ok, body <> "BAR", conn}
    end

    def read_body(conn, opts, "test", "read body") do
      {:ok, body, conn} = Plug.Conn.read_body(conn, opts)
      {:ok, body <> "BAZ", conn}
    end
  end

  defmodule StreamingMultipart do
    def decode_init(opts), do: {Keyword.fetch!(opts, :test_pid), []}

    def decode_each(part, {pid, parts}) do
      send(pid, {:multipart_part, part})
      {pid, [part | parts]}
    end

    def decode_done({_pid, parts}), do: %{"parts" => Enum.reverse(parts)}
  end

  defmodule NextParser do
    @behaviour Plug.Parsers
    def init(opts), do: opts
    def parse(conn, _type, _subtype, _params, _opts), do: {:next, conn}
  end

  def parse(conn, opts \\ []) do
    opts = Keyword.put_new(opts, :parsers, [Plug.Parsers.URLENCODED, Plug.Parsers.MULTIPART])
    Plug.Parsers.call(conn, Plug.Parsers.init(opts))
  end

  test "raises when no parsers is given" do
    assert_raise ArgumentError, fn ->
      parse(conn(:post, "/"), parsers: nil)
    end
  end

  test "parses query string information" do
    conn = parse(conn(:post, "/?foo=bar"))
    assert conn.params["foo"] == "bar"
    assert conn.body_params == %{}
    assert conn.query_params["foo"] == "bar"
  end

  test "parses query string information with limit" do
    assert_raise Plug.Conn.InvalidQueryError, fn ->
      parse(conn(:post, "/?foo=bar"), query_string_length: 5)
    end
  end

  test "keeps existing params" do
    conn = %{conn(:post, "/?query=foo", "body=bar") | params: %{"params" => "baz"}}

    conn =
      conn
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> parse()

    assert conn.params["query"] == "foo"
    assert conn.params["body"] == "bar"
    assert conn.params["params"] == "baz"
  end

  test "parsing prefers path params over body params" do
    conn =
      conn(:post, "/", "foo=body")
      |> Map.put(:params, %{"foo" => "bar"})
      |> Map.put(:path_params, %{"foo" => "path"})
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> parse()

    assert conn.params["foo"] == "path"
  end

  test "parsing prefers body params over query params with existing params" do
    conn =
      conn(:post, "/?foo=query", "foo=body")
      |> Map.put(:params, %{"foo" => "params"})
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> parse()

    assert conn.params["foo"] == "body"
  end

  test "keeps existing body params" do
    conn = conn(:post, "/?foo=bar")
    conn = parse(%{conn | body_params: %{"foo" => "baz"}, params: %{"foo" => "baz"}})
    assert conn.params["foo"] == "baz"
    assert conn.body_params["foo"] == "baz"
    assert conn.query_params["foo"] == "bar"
  end

  test "ignore bodies unless post/put/match/delete" do
    conn =
      conn(:get, "/?foo=bar", "foo=baz")
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> parse()

    assert conn.params["foo"] == "bar"
    assert conn.body_params == %{}
    assert conn.query_params["foo"] == "bar"
  end

  test "error on invalid utf-8 in query params when merging params" do
    conn = conn(:post, "/?foo=#{<<139>>}")

    assert_raise Plug.Conn.InvalidQueryError,
                 "invalid UTF-8 on urlencoded params, got byte 139",
                 fn ->
                   parse(%{conn | body_params: %{"foo" => "baz"}, params: %{"foo" => "baz"}})
                 end
  end

  test "errors on invalid utf-8 in body params when validate_utf8 true (by default)" do
    conn =
      conn(:post, "/", "foo=#{<<139>>}")
      |> put_req_header("content-type", "application/x-www-form-urlencoded")

    assert_raise(
      Plug.Parsers.BadEncodingError,
      "invalid UTF-8 on urlencoded params, got byte 139",
      fn ->
        parse(conn, validate_utf8: true)
      end
    )
  end

  test "errors on invalid utf-8 in body params with custom exception" do
    conn =
      conn(:post, "/", "foo=#{<<139>>}")
      |> put_req_header("content-type", "application/x-www-form-urlencoded")

    assert_raise(
      ArgumentError,
      "invalid UTF-8 on urlencoded params, got byte 139",
      fn ->
        parse(conn, validate_utf8: ArgumentError)
      end
    )
  end

  test "parses invalid utf-8 in body params when validate_utf8 false" do
    conn =
      conn(:post, "/", "foo=#{<<139>>}")
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> parse(validate_utf8: false)

    assert conn.params["foo"] == <<139>>
    assert conn.body_params["foo"] == <<139>>
  end

  test "parses url encoded bodies" do
    conn =
      conn(:post, "/?foo=bar", "foo=baz")
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> parse()

    assert conn.params["foo"] == "baz"
  end

  test "parses QUERY request bodies" do
    conn =
      conn(:query, "/?foo=bar", "foo=baz")
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> parse()

    assert conn.params["foo"] == "baz"
    assert conn.body_params["foo"] == "baz"
  end

  test "parses multipart bodies with test params" do
    conn = parse(conn(:post, "/?foo=bar"))
    assert conn.params == %{"foo" => "bar"}

    conn = parse(conn(:post, "/?foo=bar", foo: "baz"))
    assert conn.params == %{"foo" => "baz"}
  end

  test "parses multipart bodies with test body" do
    multipart = """
    ------w58EW1cEpjzydSCq\r
    Content-Disposition: form-data; name=\"name\"\r
    \r
    hello\r
    ------w58EW1cEpjzydSCq\r
    Content-Disposition: form-data; name=\"pic\"; filename=\"foo.txt\"\r
    Content-Type: text/plain\r
    \r
    hello

    \r
    ------w58EW1cEpjzydSCq\r
    Content-Disposition: form-data; name=\"doc\"; filename*=\"utf-8''%C5%BC%C3%B3%C5%82%C4%87.txt\"\r
    Content-Type: text/plain\r
    \r
    hello

    \r
    ------w58EW1cEpjzydSCq\r
    Content-Disposition: form-data\r
    \r
    skipped\r
    ------w58EW1cEpjzydSCq\r
    Content-Disposition: form-data; name=\"empty\"; filename=\"\"\r
    Content-Type: application/octet-stream\r
    \r
    \r
    ------w58EW1cEpjzydSCq\r
    Content-Disposition: form-data; name="status[]"\r
    \r
    choice1\r
    ------w58EW1cEpjzydSCq\r
    Content-Disposition: form-data; name="status[]"\r
    \r
    choice2\r
    ------w58EW1cEpjzydSCq\r
    Content-Disposition: form-data; name=\"commit\"\r
    \r
    Create User\r
    ------w58EW1cEpjzydSCq--\r
    """

    %{params: params} =
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/mixed; boundary=----w58EW1cEpjzydSCq")
      |> parse()

    assert params["name"] == "hello"
    assert params["status"] == ["choice1", "choice2"]
    assert params["empty"] == nil

    assert %Plug.Upload{} = file = params["pic"]
    assert File.read!(file.path) == "hello\n\n"
    assert file.content_type == "text/plain"
    assert file.filename == "foo.txt"

    assert %Plug.Upload{} = file = params["doc"]
    assert File.read!(file.path) == "hello\n\n"
    assert file.content_type == "text/plain"
    assert file.filename == "żółć.txt"
  end

  def multipart_to_params(acc, conn) do
    params =
      acc
      |> List.foldr(Plug.Conn.Query.decode_init(), fn {name, headers, body}, acc ->
        Plug.Conn.Query.decode_each({name || "_parts[]", %{headers: headers, body: body}}, acc)
      end)
      |> Plug.Conn.Query.decode_done()

    {:ok, params, conn}
  end

  test "multipart with custom parameter conversion" do
    multipart = """
    ------w58EW1cEpjzydSCq\r
    Content-Disposition: form-data; name=\"name\"\r
    \r
    hello\r
    ------w58EW1cEpjzydSCq\r
    Content-Type: application/json\r
    \r
    {"indisposed": "json"}\r
    ------w58EW1cEpjzydSCq\r
    Content-Type: application/octet-stream\r
    X-My-Foo: bar\r
    \r
    foo\r
    ------w58EW1cEpjzydSCq\r
    \r
    No content-type? No problem!\r
    ------w58EW1cEpjzydSCq--\r
    """

    output =
      ExUnit.CaptureIO.capture_io(:stderr, fn ->
        %{params: params} =
          conn(:post, "/", multipart)
          |> put_req_header("content-type", "multipart/mixed; boundary=----w58EW1cEpjzydSCq")
          |> parse(multipart_to_params: {__MODULE__, :multipart_to_params, []})

        send(self(), {:legacy_params, params})
      end)

    assert output =~ ":multipart_to_params as an MFA is deprecated"
    assert_received {:legacy_params, params}

    assert params["name"].headers == [{"content-disposition", "form-data; name=\"name\""}]
    assert params["name"].body == "hello"

    assert [part1, part2, part3] = params["_parts"]
    assert part1.body == "{\"indisposed\": \"json\"}"
    assert part1.headers == [{"content-type", "application/json"}]
    assert part2.body == "foo"
    assert part2.headers == [{"x-my-foo", "bar"}, {"content-type", "application/octet-stream"}]
    assert part3.body == "No content-type? No problem!"
    assert part3.headers == []
  end

  test "multipart passes parts and options to the streaming converter in request order" do
    body =
      "--b\r\ncontent-disposition: form-data; name=\"a\"\r\nx-test: yes\r\n\r\none\r\n--b\r\n\r\ntwo\r\n--b--\r\n"

    conn =
      conn(:post, "/", body)
      |> put_req_header("content-type", "multipart/mixed; boundary=b")
      |> parse(multipart_to_params: StreamingMultipart, test_pid: self())

    assert_received {:multipart_part, {"a", headers, "one"}}
    assert {"x-test", "yes"} in headers
    assert_received {:multipart_part, {nil, [], "two"}}
    assert [{"a", ^headers, "one"}, {nil, [], "two"}] = conn.body_params["parts"]
  end

  test "multipart limits headers per part and accepts infinity" do
    body = "--deadbeef\r\n" <> String.duplicate("x: y\r\n", 11) <> "\r\nbody\r\n--deadbeef--\r\n"

    make_conn = fn ->
      conn(:post, "/", body)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
    end

    assert_raise Plug.Parsers.RequestTooLargeError, fn -> parse(make_conn.()) end
    assert %Plug.Conn{} = parse(make_conn.(), max_headers: :infinity)
  end

  test "validates utf8 in multipart body" do
    latin1_binary = :unicode.characters_to_binary(~c"hello©", :utf8, :latin1)

    multipart = """
    ------w58EW1cEpjzydSCq\r
    Content-Disposition: form-data; name=\"name\"\r
    \r
    #{latin1_binary}\r
    ------w58EW1cEpjzydSCq--\r
    """

    assert_raise Plug.Parsers.BadEncodingError, fn ->
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/mixed; boundary=----w58EW1cEpjzydSCq")
      |> parse()
    end
  end

  test "does not validate utf8 in multipart body opt" do
    latin1_binary = :unicode.characters_to_binary(~c"hello©", :utf8, :latin1)

    multipart = """
    ------w58EW1cEpjzydSCq\r
    Content-Disposition: form-data; name=\"name\"\r
    \r
    #{latin1_binary}\r
    ------w58EW1cEpjzydSCq--\r
    """

    %{params: params} =
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/mixed; boundary=----w58EW1cEpjzydSCq")
      |> parse(validate_utf8: false)

    assert params["name"] == latin1_binary
  end

  test "parses empty multipart body" do
    %{params: params} =
      conn(:post, "/", "")
      |> put_req_header("content-type", "multipart/form-data")
      |> parse()

    assert params == %{}
  end

  test "parses with custom body reader" do
    conn = conn(:post, "/?query=elixir", "body=foo")

    conn =
      conn
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> parse(body_reader: {BodyReader, :read_body, []})

    assert conn.params["query"] == "elixir"
    assert conn.params["body"] == "fooBAR"
  end

  test "parses with custom body reader and extra args" do
    conn = conn(:post, "/?query=elixir", "body=foo")

    conn =
      conn
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> parse(body_reader: {BodyReader, :read_body, ["test", "read body"]})

    assert conn.params["query"] == "elixir"
    assert conn.params["body"] == "fooBAZ"
  end

  test "raises on invalid url encoded" do
    message = "invalid UTF-8 on urlencoded params, got byte 139"

    assert_raise Plug.Parsers.BadEncodingError, message, fn ->
      conn(:post, "/foo", "a=" <> <<139>>)
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> parse()
    end
  end

  test "does not raise when url contains invalid utf-8 and validate_utf8 is false" do
    conn(:post, "/foo", "a=" <> <<139>>)
    |> parse(validate_utf8: false)
  end

  test "raises on too large bodies with root option" do
    exception =
      assert_raise Plug.Parsers.RequestTooLargeError, ~r/the request is too large/, fn ->
        conn(:post, "/?foo=bar", "foo=baz")
        |> put_req_header("content-type", "application/x-www-form-urlencoded")
        |> parse(length: 5, file_length: 5)
      end

    assert Plug.Exception.status(exception) == 413
  end

  test "raises on too large bodies with parser option" do
    exception =
      assert_raise Plug.Parsers.RequestTooLargeError, ~r/the request is too large/, fn ->
        conn(:post, "/?foo=bar", "foo=baz")
        |> put_req_header("content-type", "application/x-www-form-urlencoded")
        |> parse(parsers: [urlencoded: [length: 5]])
      end

    assert Plug.Exception.status(exception) == 413
  end

  test "raises on too large bodies with parser specific defaults" do
    exception =
      assert_raise Plug.Parsers.RequestTooLargeError, ~r/the request is too large/, fn ->
        conn(:post, "/?foo=bar", String.duplicate("foo=baz", 200_000))
        |> put_req_header("content-type", "application/x-www-form-urlencoded")
        |> parse()
      end

    assert Plug.Exception.status(exception) == 413
  end

  test "raises on multipart headers larger than the parser length" do
    multipart =
      [
        "--deadbeef\r\ncontent-disposition: form-data; name=\"x\"\r\ncontent-type: ",
        String.duplicate("a", 2_000),
        "\r\n\r\nabc\r\n--deadbeef--\r\n"
      ]
      |> IO.iodata_to_binary()

    exception =
      assert_raise Plug.Parsers.RequestTooLargeError, ~r/the request is too large/, fn ->
        conn(:post, "/", multipart)
        |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
        |> parse(length: 1_000, file_length: 1_000)
      end

    assert Plug.Exception.status(exception) == 413
  end

  test "raises on multipart preambles larger than the parser length" do
    multipart =
      [
        String.duplicate("P", 5_000),
        "\r\n--deadbeef\r\ncontent-disposition: form-data; name=\"x\"\r\n\r\nabc\r\n--deadbeef--\r\n"
      ]
      |> IO.iodata_to_binary()

    exception =
      assert_raise Plug.Parsers.RequestTooLargeError, ~r/the request is too large/, fn ->
        conn(:post, "/", multipart)
        |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
        |> parse(length: 1_000, file_length: 1_000)
      end

    assert Plug.Exception.status(exception) == 413
  end

  test "raises on many multipart parts without headers" do
    multipart =
      "--deadbeef\r\n\r\n" <>
        String.duplicate("\r\n--deadbeef\r\n\r\n", 10_000) <> "\r\n--deadbeef--\r\n"

    assert_raise Plug.Parsers.RequestTooLargeError, fn ->
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
      |> parse(length: 10_000, file_length: 10_000)
    end
  end

  test "raises on many empty multipart headers" do
    multipart =
      String.duplicate("--deadbeef\r\n" <> String.duplicate(":\r\n", 1_000) <> "\r\n\r\n", 10) <>
        "--deadbeef--\r\n"

    assert_raise Plug.Parsers.RequestTooLargeError, fn ->
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
      |> parse(length: 10_000, file_length: 10_000)
    end
  end

  test "raises when cumulative multipart headers exceed the parser length" do
    multipart =
      [
        "--deadbeef\r\ncontent-disposition: form-data; name=\"x\"\r\n\r\n",
        "\r\n",
        "--deadbeef\r\ncontent-disposition: form-data; name=\"y\"\r\n\r\n",
        "\r\n--deadbeef--\r\n"
      ]
      |> IO.iodata_to_binary()

    exception =
      assert_raise Plug.Parsers.RequestTooLargeError, ~r/the request is too large/, fn ->
        conn(:post, "/", multipart)
        |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
        |> parse(length: 80, file_length: 80)
      end

    assert Plug.Exception.status(exception) == 413
  end

  test "raises when skipped multipart bodies exceed the parser length" do
    multipart =
      [
        "--deadbeef\r\ncontent-disposition: form-data; name=\"x\"; filename=\"\"\r\n\r\n",
        String.duplicate("a", 100),
        "\r\n--deadbeef--\r\n"
      ]
      |> IO.iodata_to_binary()

    exception =
      assert_raise Plug.Parsers.RequestTooLargeError, ~r/the request is too large/, fn ->
        conn(:post, "/", multipart)
        |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
        |> parse(length: 80, file_length: 80)
      end

    assert Plug.Exception.status(exception) == 413
  end

  test "raises when skipped multipart headers exceed the parser length" do
    multipart =
      [
        "--deadbeef\r\ncontent-disposition: form-data; name=\"x\"; filename=\"\"\r\n",
        "x-large: ",
        String.duplicate("a", 100),
        "\r\n\r\n",
        "\r\n--deadbeef--\r\n"
      ]
      |> IO.iodata_to_binary()

    exception =
      assert_raise Plug.Parsers.RequestTooLargeError, ~r/the request is too large/, fn ->
        conn(:post, "/", multipart)
        |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
        |> parse(length: 80, file_length: 80)
      end

    assert Plug.Exception.status(exception) == 413
  end

  test "raises when retained file headers exceed the parser length" do
    filename = "sample.txt"
    content_type = "text/plain"

    headers =
      "--deadbeef\r\ncontent-disposition: form-data; name=\"x\"; filename=\"" <>
        filename <> "\"\r\ncontent-type: " <> content_type <> "\r\n\r\n"

    multipart = headers <> "\r\n--deadbeef--\r\n"

    limit =
      byte_size("content-disposition") +
        byte_size("form-data; name=\"x\"; filename=\"" <> filename <> "\"") +
        byte_size("content-type") +
        byte_size(content_type) - 1

    exception =
      assert_raise Plug.Parsers.RequestTooLargeError, ~r/the request is too large/, fn ->
        conn(:post, "/", multipart)
        |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
        |> parse(length: limit, file_length: limit)
      end

    assert Plug.Exception.status(exception) == 413
  end

  test "raises when multipart bodies exceed the length despite the file length" do
    body = String.duplicate("a", 1_000)

    multipart =
      "--deadbeef\r\ncontent-disposition: form-data; name=\"x\"\r\n\r\n" <>
        body <> "\r\n--deadbeef--\r\n"

    conn =
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")

    assert parse(conn, length: 10_000, file_length: 10_000).params["x"] == body

    exception =
      assert_raise Plug.Parsers.RequestTooLargeError, ~r/the request is too large/, fn ->
        parse(conn, length: 500, file_length: 10_000)
      end

    assert Plug.Exception.status(exception) == 413
  end

  test "raises when multipart bodies and headers together exceed the length despite the file length" do
    body = String.duplicate("a", 480)

    multipart =
      "--deadbeef\r\ncontent-disposition: form-data; name=\"x\"\r\n\r\n" <>
        body <>
        "\r\n--deadbeef\r\ncontent-disposition: form-data; name=\"y\"\r\n\r\n" <>
        body <> "\r\n--deadbeef--\r\n"

    assert_raise Plug.Parsers.RequestTooLargeError, ~r/the request is too large/, fn ->
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
      |> parse(length: 1_000, file_length: 10_000)
    end
  end

  test "multipart files count only towards the file length" do
    contents = String.duplicate("a", 5_000)

    multipart =
      "--deadbeef\r\ncontent-disposition: form-data; name=\"file\"; filename=\"foo.txt\"\r\n\r\n" <>
        contents <>
        "\r\n--deadbeef\r\ncontent-disposition: form-data; name=\"x\"\r\n\r\nabc" <>
        "\r\n--deadbeef--\r\n"

    conn =
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")

    %{params: params} = parse(conn, length: 500, file_length: 10_000)
    assert File.read!(params["file"].path) == contents
    assert params["x"] == "abc"

    # Also when the file is read in many chunks
    %{params: params} = parse(conn, length: 500, file_length: 10_000, read_length: 100)
    assert File.read!(params["file"].path) == contents
    assert params["x"] == "abc"
  end

  test "raises when multipart file headers exceed the length despite the file length" do
    multipart =
      "--deadbeef\r\ncontent-disposition: form-data; name=\"file\"; filename=\"foo.txt\"\r\n" <>
        "x-large: " <> String.duplicate("a", 1_000) <> "\r\n\r\nabc\r\n--deadbeef--\r\n"

    assert_raise Plug.Parsers.RequestTooLargeError, ~r/the request is too large/, fn ->
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
      |> parse(length: 500, file_length: 10_000)
    end
  end

  test "multipart bodies count only towards the length" do
    body = String.duplicate("a", 5_000)

    multipart =
      "--deadbeef\r\ncontent-disposition: form-data; name=\"x\"\r\n\r\n" <>
        body <> "\r\n--deadbeef--\r\n"

    conn =
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")

    assert parse(conn, length: 10_000, file_length: 1_000).params["x"] == body
  end

  test "multipart bodies are limited to 1MB by default" do
    body = String.duplicate("a", 1_000_001)

    multipart =
      "--deadbeef\r\ncontent-disposition: form-data; name=\"x\"\r\n\r\n" <>
        body <> "\r\n--deadbeef--\r\n"

    assert_raise Plug.Parsers.RequestTooLargeError, fn ->
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
      |> parse()
    end
  end

  test "multipart files are limited to 8MB by default" do
    contents = String.duplicate("a", 2_000_000)

    multipart =
      "--deadbeef\r\ncontent-disposition: form-data; name=\"file\"; filename=\"foo.txt\"\r\n\r\n" <>
        contents <> "\r\n--deadbeef--\r\n"

    %{params: params} =
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
      |> parse()

    assert File.read!(params["file"].path) == contents

    multipart =
      "--deadbeef\r\ncontent-disposition: form-data; name=\"file\"; filename=\"foo.txt\"\r\n\r\n" <>
        String.duplicate("a", 8_000_001) <> "\r\n--deadbeef--\r\n"

    assert_raise Plug.Parsers.RequestTooLargeError, fn ->
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
      |> parse()
    end
  end

  test "multipart files are limited by the length when no file length is given" do
    multipart =
      "--deadbeef\r\ncontent-disposition: form-data; name=\"file\"; filename=\"foo.txt\"\r\n\r\n" <>
        String.duplicate("a", 5_000) <> "\r\n--deadbeef--\r\n"

    conn =
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")

    warning =
      ExUnit.CaptureIO.capture_io(:stderr, fn ->
        assert_raise Plug.Parsers.RequestTooLargeError, fn -> parse(conn, length: 1_000) end
        assert %Plug.Upload{} = parse(conn, length: 10_000).params["file"]
      end)

    assert warning =~ ":length was given to Plug.Parsers.MULTIPART without :file_length"
  end

  defmodule NotifyParams do
    def decode_init(opts), do: Keyword.fetch!(opts, :test_pid)

    def decode_each({name, _headers, _body}, pid) do
      send(pid, {:decoded, name})
      pid
    end

    def decode_done(_pid), do: %{}
  end

  test "does not read the body of a multipart part whose headers exceed the length" do
    multipart =
      "--deadbeef\r\ncontent-disposition: form-data; name=\"file\"; filename=\"foo.txt\"\r\n" <>
        "x-a: " <>
        String.duplicate("a", 100) <>
        "\r\n\r\n" <>
        String.duplicate("a", 5_000) <> "\r\n--deadbeef--\r\n"

    assert_raise Plug.Parsers.RequestTooLargeError, fn ->
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
      |> parse(
        length: 300,
        file_length: 10_000,
        multipart_to_params: NotifyParams,
        test_pid: self()
      )
    end

    refute_received {:decoded, _}
  end

  test "raises when multipart headers are padded with discarded whitespace" do
    part =
      "--deadbeef\r\ncontent-disposition:" <>
        String.duplicate(" ", 50_000) <> "form-data; name=\"x\"\r\n\r\nv\r\n"

    assert_raise Plug.Parsers.RequestTooLargeError, fn ->
      conn(:post, "/", String.duplicate(part, 100) <> "--deadbeef--\r\n")
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
      |> parse()
    end
  end

  test "raises when the headers of many multipart files exceed the length" do
    part =
      "--deadbeef\r\ncontent-disposition: form-data; name=\"file\"; filename=\"foo.txt\"\r\n\r\na\r\n"

    multipart = String.duplicate(part, 50) <> "--deadbeef--\r\n"

    assert_raise Plug.Parsers.RequestTooLargeError, fn ->
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
      |> parse(length: 2_000, file_length: 10_000)
    end
  end

  test "skipped multipart files count towards the file length" do
    multipart =
      "--deadbeef\r\ncontent-disposition: form-data; name=\"file\"; filename=\"\"\r\n\r\n" <>
        String.duplicate("a", 5_000) <> "\r\n--deadbeef--\r\n"

    conn =
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")

    assert parse(conn, length: 10_000, file_length: 10_000).params == %{}

    assert_raise Plug.Parsers.RequestTooLargeError, fn ->
      parse(conn, length: 10_000, file_length: 1_000)
    end
  end

  test "multipart files are limited by the per-parser length when no file length is given" do
    multipart =
      "--deadbeef\r\ncontent-disposition: form-data; name=\"file\"; filename=\"foo.txt\"\r\n\r\n" <>
        String.duplicate("a", 5_000) <> "\r\n--deadbeef--\r\n"

    warning =
      ExUnit.CaptureIO.capture_io(:stderr, fn ->
        assert_raise Plug.Parsers.RequestTooLargeError, fn ->
          conn(:post, "/", multipart)
          |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
          |> parse(parsers: [{:multipart, length: 1_000}])
        end
      end)

    assert warning =~ ":length was given to Plug.Parsers.MULTIPART without :file_length"
  end

  test "does not warn when both :length and :file_length are given to multipart" do
    assert ExUnit.CaptureIO.capture_io(:stderr, fn ->
             Plug.Parsers.MULTIPART.init(length: 1_000, file_length: 10_000)
             Plug.Parsers.MULTIPART.init([])
           end) == ""
  end

  test "raises when multipart files exceed the file length" do
    multipart =
      "--deadbeef\r\ncontent-disposition: form-data; name=\"file\"; filename=\"foo.txt\"\r\n\r\n" <>
        String.duplicate("a", 5_000) <> "\r\n--deadbeef--\r\n"

    assert_raise Plug.Parsers.RequestTooLargeError, ~r/the request is too large/, fn ->
      conn(:post, "/", multipart)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
      |> parse(file_length: 1_000)
    end
  end

  describe "multipart part headers" do
    defp multipart_part(disposition, content_type \\ "text/plain") do
      "--deadbeef\r\ncontent-disposition: form-data; #{disposition}\r\n" <>
        "content-type: #{content_type}\r\n\r\nhello\r\n--deadbeef--\r\n"
    end

    test "handles escaped quotes in content-disposition parameters" do
      conn = parse_multipart(multipart_part(~S[name="field"; filename="a\"; x=b"]), [])
      assert %Plug.Upload{filename: ~S[a"; x=b]} = conn.body_params["field"]

      conn = parse_multipart(multipart_part(~S[name="field"; x="a\"; filename=b; y="]), [])
      assert conn.body_params["field"] == "hello"
    end

    test "rejects line breaks in header values" do
      for body <- [
            multipart_part(~s[name="role\nadmin"]),
            multipart_part(~s[name="upload"; filename="safe.txt\nforged"]),
            multipart_part(~s[name="upload"; filename="safe.txt"], "text/plain\nforged")
          ] do
        exception = assert_raise Plug.Parsers.ParseError, fn -> parse_multipart(body, []) end
        assert Plug.Exception.status(exception) == 400
      end
    end
  end

  describe "max_params" do
    defp multipart_parts(names) do
      Enum.map_join(names, fn
        nil -> "--deadbeef\r\n\r\n\r\n"
        name -> "--deadbeef\r\ncontent-disposition: form-data; name=\"#{name}\"\r\n\r\nv\r\n"
      end) <> "--deadbeef--\r\n"
    end

    defp parse_multipart(body, opts) do
      conn(:post, "/", body)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
      |> parse(opts)
    end

    defp parse_urlencoded(body, opts) do
      conn(:post, "/", body)
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> parse(opts)
    end

    test "limits url encoded bodies to 10_000 params by default" do
      body = Enum.map_join(1..10_000, "&", &"k#{&1}=v")
      assert map_size(parse_urlencoded(body, []).body_params) == 10_000

      exception =
        assert_raise Plug.Conn.InvalidQueryError, ~r/maximum number of query params/, fn ->
          parse_urlencoded(body <> "&k=v", [])
        end

      assert Plug.Exception.status(exception) == 400
    end

    test "limits url encoded bodies with root and parser options" do
      assert parse_urlencoded("a[b]=1&c=2", max_params: 3).params == %{
               "a" => %{"b" => "1"},
               "c" => "2"
             }

      assert_raise Plug.Conn.InvalidQueryError, fn ->
        parse_urlencoded("a[b]=1&c=2", max_params: 2)
      end

      assert_raise Plug.Conn.InvalidQueryError, fn ->
        parse_urlencoded("a[b]=1&c=2",
          parsers: [{Plug.Parsers.URLENCODED, max_params: 2}],
          max_params: 3
        )
      end
    end

    test "limits query strings" do
      assert parse(conn(:post, "/?a=1&b=2"), max_params: 2).query_params == %{
               "a" => "1",
               "b" => "2"
             }

      assert_raise Plug.Conn.InvalidQueryError, fn ->
        parse(conn(:post, "/?a=1&b=2&c=3"), max_params: 2)
      end

      assert_raise Plug.Conn.InvalidQueryError, fn ->
        parse(conn(:get, "/?a=1&b=2&c=3"), max_params: 2)
      end
    end

    test "limits multipart bodies to 10_000 parts by default" do
      body = multipart_parts(Enum.map(1..10_000, &"k#{&1}"))

      assert map_size(
               parse_multipart(body, length: 8_000_000, file_length: 8_000_000).body_params
             ) == 10_000

      body = multipart_parts([nil | Enum.map(1..10_000, &"k#{&1}")])

      exception =
        assert_raise Plug.Parsers.ParseError,
                     ~r/maximum number of multipart parts is 10000/,
                     fn ->
                       parse_multipart(body, length: 8_000_000, file_length: 8_000_000)
                     end

      assert %Plug.Conn.InvalidQueryError{} = exception.exception
      assert Plug.Exception.status(exception) == 400
    end

    test "counts multipart parts without a name and skipped file parts" do
      skipped =
        "--deadbeef\r\ncontent-disposition: form-data; name=\"f\"; filename=\"\"\r\n\r\n\r\n"

      body = multipart_parts([nil, nil, "a"])
      assert parse_multipart(body, max_params: 3).body_params == %{"a" => "v"}

      assert_raise Plug.Parsers.ParseError, ~r/maximum number of multipart parts is 2/, fn ->
        parse_multipart(body, max_params: 2)
      end

      assert_raise Plug.Parsers.ParseError, ~r/maximum number of multipart parts is 1/, fn ->
        parse_multipart(skipped <> multipart_parts(["a"]), max_params: 1)
      end
    end

    test "limits params decoded from multipart names" do
      body = multipart_parts(["a[b][c]", "a[b][d]"])

      assert parse_multipart(body, max_params: 4).body_params == %{
               "a" => %{"b" => %{"c" => "v", "d" => "v"}}
             }

      assert_raise Plug.Parsers.ParseError, ~r/maximum number of query params is 3/, fn ->
        parse_multipart(body, max_params: 3)
      end
    end

    test "limits multipart bodies with parser options" do
      body = multipart_parts(["a", "b", "c"])

      assert_raise Plug.Parsers.ParseError, ~r/maximum number of multipart parts is 2/, fn ->
        parse_multipart(body, parsers: [{Plug.Parsers.MULTIPART, max_params: 2}], max_params: 3)
      end
    end

    test "accepts parser options in the atom form" do
      assert_raise Plug.Conn.InvalidQueryError, fn ->
        parse_urlencoded("a[b]=1&c=2", parsers: [{:urlencoded, max_params: 2}])
      end

      assert_raise Plug.Parsers.ParseError, ~r/maximum number of multipart parts is 2/, fn ->
        parse_multipart(multipart_parts(["a", "b", "c"]), parsers: [{:multipart, max_params: 2}])
      end
    end

    test "limits query strings with the Plug.Parsers option, not with parser options" do
      conn =
        conn(:post, "/?a=1&b=2&c=3", "x=1")
        |> put_req_header("content-type", "application/x-www-form-urlencoded")

      assert parse(conn, parsers: [{:urlencoded, max_params: 2}]).params ==
               %{"a" => "1", "b" => "2", "c" => "3", "x" => "1"}

      assert_raise Plug.Conn.InvalidQueryError, ~r/maximum number of query params is 2/, fn ->
        parse(conn, parsers: [{:urlencoded, max_params: 10}], max_params: 2)
      end
    end

    test "does not limit params with max_params: :infinity" do
      body = Enum.map_join(1..10_001, "&", &"k#{&1}=v")
      assert map_size(parse_urlencoded(body, max_params: :infinity).body_params) == 10_001

      body = multipart_parts(Enum.map(1..10_001, &"k#{&1}"))

      assert map_size(
               parse_multipart(body,
                 max_params: :infinity,
                 length: 8_000_000,
                 file_length: 8_000_000
               ).body_params
             ) ==
               10_001
    end
  end

  test "raises when request cannot be processed" do
    message = "unsupported media type text/plain"

    exception =
      assert_raise Plug.Parsers.UnsupportedMediaTypeError, message, fn ->
        conn(:post, "/?foo=bar", "foo=baz")
        |> put_req_header("content-type", "text/plain")
        |> parse()
      end

    assert Plug.Exception.status(exception) == 415
  end

  test "raises when request cannot be processed and if mime range not accepted" do
    exception =
      assert_raise Plug.Parsers.UnsupportedMediaTypeError, fn ->
        conn(:post, "/?foo=bar", "foo=baz")
        |> put_req_header("content-type", "application/json")
        |> parse(pass: ["text/plain", "text/*"])
      end

    assert Plug.Exception.status(exception) == 415
  end

  test "raises when request cannot be processed and if mime is invalid" do
    exception =
      assert_raise Plug.Parsers.UnsupportedMediaTypeError, fn ->
        conn(:post, "/?foo=bar", "foo=baz")
        |> put_req_header("content-type", "invalid")
        |> parse(pass: ["text/plain", "text/*"])
      end

    assert Plug.Exception.status(exception) == 415
  end

  test "does not raise when request cannot be processed if accepts all mimes" do
    conn =
      conn(:post, "/?foo=bar", "foo=baz")
      |> put_req_header("content-type", "text/plain")
      |> Map.put(:path_params, %{"bar" => "baz"})
      |> parse(pass: ["*/*"])

    assert conn.params["foo"] == "bar"
    assert conn.params["bar"] == "baz"
    assert conn.body_params == %Plug.Conn.Unfetched{aspect: :body_params}
  end

  test "does not raise when request cannot be processed if mime accepted" do
    conn =
      conn(:post, "/?foo=bar", "foo=baz")
      |> put_req_header("content-type", "text/plain")
      |> parse(pass: ["text/plain", "application/json"])

    assert conn.params["foo"] == "bar"
    assert conn.body_params == %Plug.Conn.Unfetched{aspect: :body_params}

    conn =
      conn(:post, "/?foo=bar", "foo=baz")
      |> put_req_header("content-type", "application/json")
      |> parse(pass: ["text/plain", "application/json"])

    assert conn.params["foo"] == "bar"
    assert conn.body_params == %Plug.Conn.Unfetched{aspect: :body_params}
  end

  test "does not raise when request cannot be processed if accepts mime range" do
    conn =
      conn(:post, "/?foo=bar", "foo=baz")
      |> put_req_header("content-type", "text/plain")
      |> parse(pass: ["text/plain", "text/*"])

    assert conn.params["foo"] == "bar"
    assert conn.body_params == %Plug.Conn.Unfetched{aspect: :body_params}
  end
end
