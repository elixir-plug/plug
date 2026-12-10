defmodule Plug.Parsers.JSONTest do
  use ExUnit.Case, async: true
  import Plug.Test
  import Plug.Conn

  defmodule JSON do
    def decode!("[1, 2, 3]") do
      [1, 2, 3]
    end

    def decode!("{id: 1}") do
      %{"id" => 1}
    end

    def decode!(~s({query: "fooBAR"})) do
      %{"query" => "fooBAR"}
    end

    def decode!(~s({query: "fooBAZ"})) do
      %{"query" => "fooBAZ"}
    end

    def decode!(~s("str")) do
      "str"
    end

    def decode!(~s(1)) do
      1
    end

    def decode!(~s(false)) do
      false
    end

    def decode!(~s(null)) do
      nil
    end

    def decode!("[]") do
      []
    end

    def decode!("{_json: []}") do
      %{"_json" => []}
    end

    def decode!(_) do
      raise "oops"
    end

    def decode!("{id: 1}", capitalize_keys: true) do
      %{"ID" => 1}
    end
  end

  defmodule ProcessJSON do
    # Returns the process that decoded the body.
    def decode!(_body), do: %{"pid" => self()}

    def decode_list!(_body), do: [self()]

    # Allocates a list with one element per `bytes` body bytes.
    def allocate!(body, bytes),
      do: %{"list" => Enum.map(1..div(byte_size(body), bytes)//1, &{&1})}

    def raise!(_body), do: raise("oops")

    def throw!(_body), do: throw(:oops)

    def exit!(_body), do: exit(:oops)
  end

  defmodule BodyReader do
    def read_body(conn, opts) do
      {:ok, body, conn} = Plug.Conn.read_body(conn, opts)
      {:ok, String.replace(body, "foo", "fooBAR"), conn}
    end

    def read_body(conn, opts, "test", "read body") do
      {:ok, body, conn} = Plug.Conn.read_body(conn, opts)
      {:ok, String.replace(body, "foo", "fooBAZ"), conn}
    end
  end

  def json_conn(body, content_type \\ "application/json") do
    put_req_header(conn(:post, "/", body), "content-type", content_type)
  end

  def parse(conn, opts \\ []) do
    opts =
      opts
      |> Keyword.put_new(:parsers, [:json])
      |> Keyword.put_new(:json_decoder, JSON)

    Plug.Parsers.call(conn, Plug.Parsers.init(opts))
  end

  test "parses the request body" do
    conn = "{id: 1}" |> json_conn() |> parse()
    assert conn.params["id"] == 1
  end

  test "parses the request body when it is an array" do
    conn = "[1, 2, 3]" |> json_conn() |> parse()
    assert conn.params["_json"] == [1, 2, 3]
  end

  test "parses the request body when it is a scalar" do
    conn = ~s("str") |> json_conn() |> parse()
    assert conn.params["_json"] == "str"
  end

  test "parses the request body when it is a number" do
    conn = ~s(1) |> json_conn() |> parse()
    assert conn.params["_json"] == 1
  end

  test "parses the request body when it is a boolean" do
    conn = ~s(false) |> json_conn() |> parse()
    assert conn.params["_json"] == false
  end

  test "parses the request body when it is null" do
    conn = ~s(null) |> json_conn() |> parse()
    assert conn.params["_json"] == nil
  end

  test "parses json-parseable content types" do
    conn = "{id: 1}" |> json_conn("application/vnd.api+json") |> parse()
    assert conn.params["id"] == 1
  end

  test "parses with decoder as a MFA argument" do
    conn =
      "{id: 1}"
      |> json_conn()
      |> parse(json_decoder: {JSON, :decode!, [[capitalize_keys: true]]})

    assert conn.params["ID"] == 1
  end

  test "parses with custom body reader" do
    conn =
      ~s({query: "foo"})
      |> json_conn()
      |> parse(body_reader: {BodyReader, :read_body, []})

    assert conn.params["query"] == "fooBAR"
  end

  test "parses with custom body reader and extra args" do
    conn =
      ~s({query: "foo"})
      |> json_conn()
      |> parse(body_reader: {BodyReader, :read_body, ["test", "read body"]})

    assert conn.params["query"] == "fooBAZ"
  end

  test "expects a json decoder" do
    assert_raise ArgumentError, "JSON parser expects a :json_decoder option", fn ->
      nil |> json_conn() |> parse(json_decoder: nil)
    end
  end

  test "validates the json decoder (expressed as a MFA tuple)" do
    message =
      "invalid :json_decoder option. The module Plug.Parsers.JSONTest.JSON must implement test/2"

    assert_raise ArgumentError, message, fn ->
      nil |> json_conn() |> parse(json_decoder: {JSON, :test, [[capitalize_keys: true]]})
    end
  end

  test "validates the json decoder (expressed as a module)" do
    message =
      "invalid :json_decoder option. The module InexistentJSONDecoder is not loaded " <>
        "and could not be found"

    assert_raise ArgumentError, message, fn ->
      nil |> json_conn() |> parse(json_decoder: InexistentJSONDecoder)
    end

    defmodule InvalidJSONDecoder do
    end

    message =
      "invalid :json_decoder option. The module Plug.Parsers.JSONTest.InvalidJSONDecoder " <>
        "must implement decode!/1"

    assert_raise ArgumentError, message, fn ->
      nil |> json_conn() |> parse(json_decoder: InvalidJSONDecoder)
    end
  end

  test "raises on too large bodies" do
    exception =
      assert_raise Plug.Parsers.RequestTooLargeError, fn ->
        "foo=baz" |> json_conn() |> parse(length: 5)
      end

    assert Plug.Exception.status(exception) == 413
  end

  test "limits bodies to 1MB by default" do
    body = "\"" <> String.duplicate("a", 1_000_000) <> "\""

    assert_raise Plug.Parsers.RequestTooLargeError, fn ->
      body |> json_conn() |> parse()
    end

    "[1, 2, 3]"
    |> json_conn()
    |> parse(body_reader: {__MODULE__, :read_body_with_length, [self()]})

    assert_received {:length, 1_000_000}
  end

  def read_body_with_length(conn, opts, pid) do
    send(pid, {:length, opts[:length]})
    {:ok, "[1, 2, 3]", conn}
  end

  test "raises ParseError with malformed JSON" do
    message = ~s(malformed request, a RuntimeError exception was raised with message "oops")

    exception =
      assert_raise Plug.Parsers.ParseError, message, fn ->
        "invalid json" |> json_conn() |> parse()
      end

    assert Plug.Exception.status(exception) == 400
  end

  test "nests all json when nest_all_json is true" do
    conn_object = "{_json: []}" |> json_conn() |> parse(nest_all_json: true)
    conn_array = "[]" |> json_conn() |> parse(nest_all_json: true)
    assert conn_object.params == %{"_json" => %{"_json" => []}}
    assert conn_array.params == %{"_json" => []}
  end

  describe "max_parse_heap_size" do
    # With max_parse_heap_size: 16_000, bodies over 1_000 bytes are decoded in a separate process.
    @small String.duplicate(" ", 1_000)
    @large String.duplicate(" ", 1_001)

    defp parse_with(body, decoder, opts \\ []) do
      {decoder, args} = if is_tuple(decoder), do: decoder, else: {decoder, []}

      body
      |> json_conn()
      |> parse(opts ++ [json_decoder: {ProcessJSON, decoder, args}, max_parse_heap_size: 16_000])
    end

    test "decodes small bodies in the request process" do
      assert parse_with(@small, :decode!).params["pid"] == self()
    end

    test "defaults to 4_000_000 words, decoding bodies up to 250_000 bytes in the request process" do
      decode = fn size ->
        String.duplicate(" ", size)
        |> json_conn()
        |> parse(json_decoder: {ProcessJSON, :decode!, []})
      end

      assert decode.(250_000).params["pid"] == self()
      assert decode.(250_001).params["pid"] != self()
    end

    test "decodes large bodies in a separate process" do
      pid = parse_with(@large, :decode!).params["pid"]
      assert is_pid(pid) and pid != self()
      refute Process.alive?(pid)
    end

    test "applies nest_all_json to bodies decoded in a separate process" do
      [pid] = parse_with(@large, :decode_list!).params["_json"]
      assert pid != self()

      %{"_json" => %{"pid" => pid}} = parse_with(@large, :decode!, nest_all_json: true).params
      assert pid != self()
    end

    test "decodes all bodies in the request process when :infinity" do
      assert parse_with(@large, :decode!, max_parse_heap_size: :infinity).params["pid"] == self()
    end

    test "raises RequestTooLargeError when decoding exceeds the limit" do
      exception =
        assert_raise Plug.Parsers.RequestTooLargeError,
                     ~r/:max_parse_heap_size option allows \(16000 words\)/,
                     fn ->
                       parse_with(String.duplicate(" ", 50_000), {:allocate!, [1]})
                     end

      assert Plug.Exception.status(exception) == 413
    end

    test "can be set on Plug.Parsers or on the JSON parser" do
      body = String.duplicate(" ", 50_000)
      decoder = {ProcessJSON, :allocate!, [1]}

      assert_raise Plug.Parsers.RequestTooLargeError, fn ->
        body |> json_conn() |> parse(json_decoder: decoder, max_parse_heap_size: 16_000)
      end

      assert_raise Plug.Parsers.RequestTooLargeError, fn ->
        body
        |> json_conn()
        |> parse(parsers: [{:json, json_decoder: decoder, max_parse_heap_size: 16_000}])
      end

      # The parser option takes precedence over the Plug.Parsers option.
      conn =
        body
        |> json_conn()
        |> parse(
          parsers: [{:json, json_decoder: decoder, max_parse_heap_size: :infinity}],
          max_parse_heap_size: 16_000
        )

      assert length(conn.params["list"]) == 50_000
    end

    test "decodes large bodies within the limit" do
      # 1_001 bytes go to a separate process; one element per 10 bytes stays well within the limit.
      conn = parse_with(@large, {:allocate!, [10]})
      assert length(conn.params["list"]) == 100
    end

    test "raises ParseError when the decoder raises in a separate process" do
      message = ~s(malformed request, a RuntimeError exception was raised with message "oops")

      exception =
        assert_raise Plug.Parsers.ParseError, message, fn ->
          parse_with(@large, :raise!)
        end

      assert Plug.Exception.status(exception) == 400
      assert %RuntimeError{} = exception.exception
    end

    test "propagates throws and exits from the decoder" do
      for body <- [@small, @large] do
        assert catch_throw(parse_with(body, :throw!)) == :oops
        assert catch_exit(parse_with(body, :exit!)) == :oops
      end
    end

    test "validates the option" do
      for value <- [0, -1, 1.5, :none] do
        message =
          "the :max_parse_heap_size option of Plug.Parsers.JSON expects a positive integer " <>
            "or :infinity, got: #{inspect(value)}"

        assert_raise ArgumentError, message, fn ->
          parse_with(@small, :decode!, max_parse_heap_size: value)
        end
      end
    end
  end
end
