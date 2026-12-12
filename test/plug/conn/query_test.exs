defmodule Plug.Conn.QueryTest do
  use ExUnit.Case, async: true

  import Plug.Conn.Query, only: [decode: 1, decode: 3, encode: 1, encode: 2]
  doctest Plug.Conn.Query

  describe "decode" do
    test "queries" do
      params = decode("foo=bar&baz=bat")
      assert params["foo"] == "bar"
      assert params["baz"] == "bat"

      params = decode("users[name]=hello&users[age]=17&users[address][street]=foo")
      assert params["users"]["name"] == "hello"
      assert params["users"]["age"] == "17"
      assert params["users"]["address"] == %{"street" => "foo"}

      params = decode("my+weird+field=q1%212%22%27w%245%267%2Fz8%29%3F")
      assert params["my weird field"] == "q1!2\"'w$5&7/z8)?"

      assert decode("=")[""] == ""
      assert decode("key")["key"] == ""
      assert decode("key=")["key"] == ""
      assert decode("=value")[""] == "value"

      assert decode("foo[]")["foo"] == [""]
      assert decode("foo[]=")["foo"] == [""]
      assert decode("foo[]=bar&foo[]=baz")["foo"] == ["bar", "baz"]
      assert decode("foo[]=bar&foo[]=baz")["foo"] == ["bar", "baz"]

      params = decode("foo[]=bar&foo[]=baz&bat[]=1&bat[]=2")
      assert params["foo"] == ["bar", "baz"]
      assert params["bat"] == ["1", "2"]

      assert decode("x[y][z]=1")["x"]["y"]["z"] == "1"
      assert decode("x[y][z][]=1")["x"]["y"]["z"] == ["1"]
      assert decode("x[y][z]=1&x[y][z]=2")["x"]["y"]["z"] == "2"
      assert decode("x[y][z][]=1&x[y][z][]=2")["x"]["y"]["z"] == ["1", "2"]

      assert Enum.at(decode("x[y][][z]=1")["x"]["y"], 0)["z"] == "1"
      assert Enum.at(decode("x[y][][z][]=1")["x"]["y"], 0)["z"] |> Enum.at(0) == "1"
    end

    test "nested lists" do
      assert decode("x[][][]=1") == %{"x" => [[["1"]]]}
    end

    test "raises on queries nested more than 32 keys" do
      valid_key = "x" <> String.duplicate("[x]", 31)
      invalid_key = "x" <> String.duplicate("[x]", 32)
      message = "maximum query nesting is 32, got a query with 33 keys"

      assert get_in(decode("#{valid_key}=1"), List.duplicate("x", 32)) == "1"

      assert_raise Plug.Conn.InvalidQueryError, message, fn ->
        decode("#{invalid_key}=1")
      end
    end

    test "raises on mixed list and map queries nested more than 32 keys" do
      valid_key = mixed_key(31)
      invalid_key = mixed_key(32)
      message = "maximum query nesting is 32, got a query with 33 keys"

      assert get_in(decode("#{valid_key}=1"), mixed_path(31)) == "1"

      assert_raise Plug.Conn.InvalidQueryError, message, fn ->
        decode("#{invalid_key}=1")
      end
    end

    test "empty pairs" do
      assert decode("&x=1&&y=2&") == %{"x" => "1", "y" => "2"}
    end

    test "last always wins on bad queries" do
      assert decode("x[]=1&x[y]=1")["x"]["y"] == "1"
      assert decode("x[y][][w]=2&x[y]=1")["x"]["y"] == "1"
      assert decode("x=1&x[y]=1")["x"]["y"] == "1"
      assert decode("x[y][0][w]=2&x[y]=1")["x"]["y"] == "1"
    end

    test "raises exception on bad www-form" do
      assert_raise Plug.Conn.InvalidQueryError, fn ->
        decode("_utf8=%R2%9P%93")
      end
    end

    test "accepts options" do
      assert_raise Plug.Parsers.BadEncodingError, fn ->
        decode("_utf8=%R2%9P%93", %{}, invalid_exception: Plug.Parsers.BadEncodingError)
      end

      assert_raise Plug.Conn.InvalidQueryError, ~r/invalid UTF-8/, fn ->
        decode("foo=%FF", %{}, [])
      end

      assert decode("foo=%FF", %{}, validate_utf8: false) == %{"foo" => <<255>>}
      assert decode("foo=bar", [baz: "bat"], []) == %{"foo" => "bar", :baz => "bat"}
    end

    test "accepts the exception module as the third argument" do
      assert_raise Plug.Parsers.BadEncodingError, fn ->
        decode("_utf8=%R2%9P%93", %{}, Plug.Parsers.BadEncodingError)
      end
    end

    test "raises on more than 10_000 params by default" do
      query = Enum.map_join(1..10_000, "&", &"k#{&1}=v")
      assert map_size(decode(query)) == 10_000

      message =
        "maximum number of query params is 10000, got a query with more params. " <>
          "To accept more, increase the :max_params option"

      assert_raise Plug.Conn.InvalidQueryError, message, fn ->
        decode(query <> "&k=v")
      end
    end

    test "raises on more params than :max_params" do
      assert decode("a=1&b=2", %{}, max_params: 2) == %{"a" => "1", "b" => "2"}

      assert_raise Plug.Conn.InvalidQueryError, ~r/maximum number of query params is 2/, fn ->
        decode("a=1&b=2&c=3", %{}, max_params: 2)
      end
    end

    test "counts each new nested map or list as a param" do
      # The pair, a[b] and a
      assert decode("a[b][c]=1", %{}, max_params: 3) == %{"a" => %{"b" => %{"c" => "1"}}}

      assert_raise Plug.Conn.InvalidQueryError, fn ->
        decode("a[b][c]=1", %{}, max_params: 2)
      end

      # Two pairs and user
      query = "user[name]=jane&user[email]=jane@example.com"
      assert decode(query, %{}, max_params: 3)["user"]["email"] == "jane@example.com"

      assert_raise Plug.Conn.InvalidQueryError, fn ->
        decode(query, %{}, max_params: 2)
      end

      # Two pairs and foo
      assert decode("foo[]=1&foo[]=2", %{}, max_params: 3) == %{"foo" => ["1", "2"]}

      assert_raise Plug.Conn.InvalidQueryError, fn ->
        decode("foo[]=1&foo[]=2", %{}, max_params: 2)
      end
    end

    test "counts repeated keys" do
      assert_raise Plug.Conn.InvalidQueryError, fn ->
        decode("a=1&a=2&a=3", %{}, max_params: 2)
      end
    end

    test "does not count empty pairs or the empty query" do
      assert decode("&a=1&&", %{}, max_params: 1) == %{"a" => "1"}
      assert decode("", %{}, max_params: 0) == %{}
    end

    test "does not limit params with max_params: :infinity" do
      query = Enum.map_join(1..10_001, "&", &"k#{&1}=v")
      assert map_size(decode(query, %{}, max_params: :infinity)) == 10_001
    end

    test "raises on invalid :max_params" do
      for value <- [-1, 1.0, nil, "10"] do
        assert_raise ArgumentError, ~r/:max_params must be a non-negative integer/, fn ->
          decode("a=1", %{}, max_params: value)
        end
      end
    end

    test "transitions cleanly between flat and nested keys" do
      assert decode("a=1&user[name]=jane&b=2") == %{
               "a" => "1",
               "user" => %{"name" => "jane"},
               "b" => "2"
             }

      assert decode("a=1&user[name]=jane&a=2") == %{
               "a" => "2",
               "user" => %{"name" => "jane"}
             }

      assert decode("a[b]=2&a=1") == %{"a" => "1"}
      assert decode("user[name]") == %{"user" => %{"name" => ""}}
      assert decode("a=1&user[name]&b=2") == %{"a" => "1", "user" => %{"name" => ""}, "b" => "2"}

      assert decode("a=1&b[c]=2", %{}, max_params: 3) == %{"a" => "1", "b" => %{"c" => "2"}}

      assert_raise Plug.Conn.InvalidQueryError, fn ->
        decode("a=1&b[c]=2", %{}, max_params: 2)
      end

      assert_raise Plug.Conn.InvalidQueryError, fn ->
        decode("a&b", %{}, max_params: 1)
      end
    end

    test "handles encoded and malformed brackets" do
      assert decode("user%5Bname%5D=jane&b=2") == %{"user" => %{"name" => "jane"}, "b" => "2"}
      assert decode("a[b=1&c=2") == %{"a[b" => "1", "c" => "2"}
      assert decode("a[b") == %{"a[b" => ""}
      assert decode("[a]=1&b=2") == %{"[a]" => "1", "b" => "2"}
      assert decode("%5Ba%5D=1&b=2") == %{"[a]" => "1", "b" => "2"}
      assert decode("a=b=c&d=e+f&g=1%202&") == %{"a" => "b=c", "d" => "e f", "g" => "1 2"}
    end

    test "validates raw non-ASCII UTF-8 in flat keys and values" do
      assert decode("clé=café&plain=ok") == %{"clé" => "café", "plain" => "ok"}

      assert_raise Plug.Conn.InvalidQueryError, ~r/invalid UTF-8/, fn ->
        decode(<<"k", 255, "=v">>)
      end

      assert_raise Plug.Conn.InvalidQueryError, ~r/invalid UTF-8/, fn ->
        decode(<<"k=v", 255>>)
      end

      assert decode(<<"k", 255, "=v", 255>>, %{}, validate_utf8: false) ==
               %{<<"k", 255>> => <<"v", 255>>}
    end

    test "preserves initial accumulator precedence" do
      assert decode("", %{"a" => "1"}, []) == %{"a" => "1"}
      assert decode("", [a: "1"], []) == %{a: "1"}

      assert decode("a=1&a=2", %{"a" => "init", "b" => "init"}, []) == %{
               "a" => "init",
               "b" => "init"
             }

      assert decode("a=1&user[name]=jane", %{"a" => "init", "b" => "init"}, []) == %{
               "a" => "init",
               "b" => "init",
               "user" => %{"name" => "jane"}
             }
    end
  end

  describe "encode" do
    test "data" do
      assert encode(%{foo: "bar", baz: "bat"}) in ["baz=bat&foo=bar", "foo=bar&baz=bat"]

      assert encode(%{foo: nil}) == "foo="
      assert encode(%{foo: "bå®"}) == "foo=b%C3%A5%C2%AE"
      assert encode(%{foo: 1337}) == "foo=1337"
      assert encode(%{foo: ["bar", "baz"]}) == "foo[]=bar&foo[]=baz"

      assert encode(%{users: %{name: "hello", age: 17}}) in [
               "users[name]=hello&users[age]=17",
               "users[age]=17&users[name]=hello"
             ]

      assert encode(%{users: [name: "hello", age: 17]}) == "users[name]=hello&users[age]=17"

      assert encode(%{users: [name: "hello", age: 17, name: "goodbye"]}) ==
               "users[name]=hello&users[age]=17"

      assert encode(%{"my weird field": "q1!2\"'w$5&7/z8)?"}) ==
               "my+weird+field=q1%212%22%27w%245%267%2Fz8%29%3F"

      assert encode(%{foo: %{"my weird field": "q1!2\"'w$5&7/z8)?"}}) ==
               "foo[my+weird+field]=q1%212%22%27w%245%267%2Fz8%29%3F"

      assert encode(%{}) == ""
      assert encode([]) == ""

      assert encode(%{foo: [""]}) == "foo[]="

      assert encode(%{foo: ["bar", "baz"], bat: [1, 2]}) in [
               "bat[]=1&bat[]=2&foo[]=bar&foo[]=baz",
               "foo[]=bar&foo[]=baz&bat[]=1&bat[]=2"
             ]

      assert encode(%{x: %{y: %{z: 1}}}) == "x[y][z]=1"
      assert encode(%{x: %{y: %{z: [1]}}}) == "x[y][z][]=1"
      assert encode(%{x: %{y: %{z: [1, 2]}}}) == "x[y][z][]=1&x[y][z][]=2"
      assert encode(%{x: %{y: [%{z: 1}]}}) == "x[y][][z]=1"
      assert encode(%{x: %{y: [%{z: [1]}]}}) == "x[y][][z][]=1"
    end

    test "nested lists" do
      assert encode(%{"x" => [[[1]]]}) == "x[][][]=1"
    end

    test "with custom encoder" do
      encoder = &(&1 |> to_string |> String.duplicate(2))

      assert encode([foo: "bar", baz: "bat"], encoder) == "foo=barbar&baz=batbat"
      assert encode([foo: ["bar", "baz"]], encoder) == "foo[]=barbar&foo[]=bazbaz"
      assert encode([foo: URI.parse("/bar")], encoder) == "foo=%2Fbar%2Fbar"
    end

    test "ignores empty maps or lists" do
      assert encode(filter: %{}, foo: "bar", baz: "bat") == "foo=bar&baz=bat"
      assert encode(filter: [], foo: "bar", baz: "bat") == "foo=bar&baz=bat"
    end

    test "raises when there's a map with 0 or >1 elems in a list" do
      message = ~r/cannot encode maps inside lists/

      assert_raise ArgumentError, message, fn ->
        encode(%{foo: [%{a: 1, b: 2}]})
      end

      assert_raise ArgumentError, message, fn ->
        encode(%{foo: [%{valid: :map}, %{}]})
      end
    end
  end

  describe "decode_pair" do
    test "decodes multipart parts and skips unnamed parts" do
      pairs = [{nil, [{"x", "y"}], "ignored"}, {"a[]", [], "one"}, {"a[]", [], "two"}]
      assert decode_pair(pairs, max_params: 3) == %{"a" => ["one", "two"]}
      assert_raise Plug.Conn.InvalidQueryError, fn -> decode_pair(pairs, max_params: 2) end
    end

    test "simple queries" do
      params = decode_pair([{"foo", "bar"}, {"baz", "bat"}])
      assert params["foo"] == "bar"
      assert params["baz"] == "bat"
    end

    test "decode_pair one-level nested query" do
      params = decode_pair([{"users[name]", "hello"}])
      assert params["users"]["name"] == "hello"

      params = decode_pair([{"users[name]", "hello"}, {"users[age]", "17"}])
      assert params["users"]["name"] == "hello"
      assert params["users"]["age"] == "17"
    end

    test "query no override" do
      params = decode_pair([{"foo", "bar"}, {"foo", "baz"}])
      assert params["foo"] == "baz"

      params = decode_pair([{"users[name]", "bar"}, {"users[name]", "baz"}])
      assert params["users"]["name"] == "baz"
    end

    test "many-levels nested query" do
      params = decode_pair([{"users[name]", "hello"}])
      assert params["users"]["name"] == "hello"

      params =
        decode_pair([
          {"users[name]", "hello"},
          {"users[age]", "17"},
          {"users[address][street]", "Mourato"}
        ])

      assert params["users"]["name"] == "hello"
      assert params["users"]["age"] == "17"
      assert params["users"]["address"]["street"] == "Mourato"
    end

    test "list query" do
      params = decode_pair([{"foo[]", "bar"}, {"foo[]", "baz"}])
      assert params["foo"] == ["bar", "baz"]
    end

    test "raises on queries nested more than 32 keys" do
      valid_key = "x" <> String.duplicate("[x]", 31)
      invalid_key = "x" <> String.duplicate("[x]", 32)
      message = "maximum query nesting is 32, got a query with 33 keys"

      assert get_in(decode_pair([{valid_key, "1"}]), List.duplicate("x", 32)) == "1"

      assert_raise Plug.Conn.InvalidQueryError, message, fn ->
        decode_pair([{invalid_key, "1"}])
      end
    end

    test "raises on mixed list and map queries nested more than 32 keys" do
      valid_key = mixed_key(31)
      invalid_key = mixed_key(32)
      message = "maximum query nesting is 32, got a query with 33 keys"

      assert get_in(decode_pair([{valid_key, "1"}]), mixed_path(31)) == "1"

      assert_raise Plug.Conn.InvalidQueryError, message, fn ->
        decode_pair([{invalid_key, "1"}])
      end
    end

    test "raises on more params than :max_params" do
      pairs = [{"a", "1"}, {"b[c]", "2"}]
      assert decode_pair(pairs, max_params: 3) == %{"a" => "1", "b" => %{"c" => "2"}}

      assert_raise Plug.Conn.InvalidQueryError, ~r/maximum number of query params is 2/, fn ->
        decode_pair(pairs, max_params: 2)
      end

      assert_raise Plug.Conn.InvalidQueryError, ~r/maximum number of query params is 1/, fn ->
        decode_pair([{"", "1"}, {"", "2"}], max_params: 1)
      end
    end

    test "raises on more than 10_000 params by default" do
      pairs = for i <- 1..10_000, do: {"k#{i}", "v"}
      assert map_size(decode_pair(pairs)) == 10_000

      assert_raise Plug.Conn.InvalidQueryError, fn ->
        decode_pair([{"k", "v"} | pairs])
      end
    end

    test "raises on invalid :max_params" do
      assert_raise ArgumentError, ~r/:max_params must be a non-negative integer/, fn ->
        Plug.Conn.Query.decode_init(max_params: :unlimited)
      end
    end

    defp decode_pair(pairs, opts \\ []) do
      pairs
      |> Enum.reduce(Plug.Conn.Query.decode_init(opts), &Plug.Conn.Query.decode_each/2)
      |> Plug.Conn.Query.decode_done()
    end
  end

  defp mixed_key(n) do
    Enum.reduce(1..n, "a", fn
      index, acc when rem(index, 2) == 1 -> acc <> "[]"
      _index, acc -> acc <> "[foo]"
    end)
  end

  defp mixed_path(n) do
    Enum.reduce(1..n, ["a"], fn
      index, acc when rem(index, 2) == 1 -> acc ++ [Access.at(0)]
      _index, acc -> acc ++ ["foo"]
    end)
  end
end
