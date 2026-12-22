defmodule Plug.ConnTest do
  use ExUnit.Case, async: true
  import Plug.Test
  import Plug.Conn

  alias Plug.Conn
  alias Plug.ProcessStore

  test "test adapter builds on connection" do
    conn =
      Plug.Adapters.Test.Conn.conn(%Plug.Conn{private: %{hello: :world}}, :post, "/hello", nil)

    assert conn.method == "POST"
    assert conn.path_info == ["hello"]
    assert conn.private.hello == :world
  end

  test "test adapter stores body in process before sending" do
    # The order of the lines below matters since we are testing if sent_body/1
    # is returning the correct body even if they have the same owner process
    conn = send_resp(conn(:get, "/foo"), 200, "HELLO")
    another_conn = send_resp(conn(:get, "/foo"), 404, "TEST")

    {status, _headers, body} = sent_resp(another_conn)
    assert status == 404
    assert body == "TEST"

    {status, _headers, body} = sent_resp(conn)
    assert status == 200
    assert body == "HELLO"
  end

  test "twice sending a response" do
    conn = conn(:get, "/foo")
    send_resp(conn, 204, "")
    send_resp(conn, 200, "HELLO")

    assert_raise RuntimeError, ~r/sent more than once/, fn ->
      sent_resp(conn)
    end
  end

  describe "inspect/2" do
    test "trims adapter payload" do
      assert inspect(conn(:get, "/")) =~ "{Plug.Adapters.Test.Conn, :...}"
      refute inspect(conn(:get, "/"), limit: :infinity) =~ "{Plug.Adapters.Test.Conn, :...}"
    end

    test "removes secret_key_base" do
      conn = conn(:get, "/")
      assert inspect(conn) =~ "secret_key_base: nil"
      assert inspect(%{conn | secret_key_base: "secret"}) =~ "secret_key_base: :..."
    end
  end

  test "assign/3" do
    conn = conn(:get, "/")
    assert conn.assigns[:hello] == nil
    conn = assign(conn, :hello, :world)
    assert conn.assigns[:hello] == :world
  end

  test "merge_assigns/2" do
    conn = conn(:get, "/")
    assert conn.assigns[:hello] == nil
    conn = merge_assigns(conn, hello: :world)
    assert conn.assigns[:hello] == :world
    conn = merge_assigns(conn, %{hello: :updated, foo: :bar})
    assert conn.assigns == %{hello: :updated, foo: :bar}

    assert_raise FunctionClauseError, fn ->
      merge_assigns(conn, URI.parse("https://example.com"))
    end
  end

  test "put_status/2" do
    conn = conn(:get, "/")
    assert put_status(conn, nil).status == nil
    assert put_status(conn, 200).status == 200
    assert put_status(conn, :ok).status == 200
  end

  test "put_status/2 raises when the connection had already been sent" do
    conn = send_resp(conn(:get, "/"), 200, "foo")

    assert_raise Plug.Conn.AlreadySentError, fn ->
      put_status(Process.get(:unused, conn), 200)
    end

    assert_raise Plug.Conn.AlreadySentError, fn ->
      put_status(Process.get(:unused, conn), nil)
    end
  end

  test "put_private/3" do
    conn = conn(:get, "/")
    assert conn.private[:hello] == nil
    conn = put_private(conn, :hello, :world)
    assert conn.private[:hello] == :world
  end

  test "merge_private/2" do
    conn = conn(:get, "/")
    assert conn.private[:hello] == nil
    conn = merge_private(conn, hello: :world)
    assert conn.private[:hello] == :world
    conn = merge_private(conn, %{hello: :updated, foo: :bar})
    assert conn.private[:hello] == :updated
    assert conn.private[:foo] == :bar

    assert_raise FunctionClauseError, fn ->
      merge_private(conn, URI.parse("https://example.com"))
    end
  end

  test "scheme, host and port fields" do
    conn = conn(:get, "/")
    assert conn.scheme == :http
    assert conn.host == "www.example.com"
    assert conn.port == 80

    conn = conn(:get, "https://127.0.0.1/")
    assert conn.scheme == :https
    assert conn.host == "127.0.0.1"
    assert conn.port == 443

    conn = conn(:get, "//example.com:8080/")
    assert conn.scheme == :http
    assert conn.host == "example.com"
    assert conn.port == 8080
  end

  test "peer_data and remote_ip fields" do
    conn = conn(:get, "/")
    assert conn.remote_ip == {127, 0, 0, 1}

    assert get_peer_data(conn) == %{
             address: {127, 0, 0, 1},
             port: 111_317,
             ssl_cert: nil
           }

    assert get_sock_data(conn) == %{
             address: {127, 0, 0, 1},
             port: 111_318
           }

    assert is_nil(get_ssl_data(conn))
  end

  test "path_info" do
    assert conn(:get, "/foo/bar").path_info == ~w(foo bar)s
    assert conn(:get, "/foo/bar/").path_info == ~w(foo bar)s
    assert conn(:get, "/foo//bar").path_info == ~w(foo bar)s
  end

  test "query_string" do
    assert conn(:get, "/").query_string == ""
    assert conn(:get, "/foo?barbat").query_string == "barbat"
    assert conn(:get, "/foo/bar?bar=bat").query_string == "bar=bat"
  end

  test "request_path" do
    assert conn(:get, "/").request_path == "/"
    assert conn(:get, "/foo?barbat").request_path == "/foo"
    assert conn(:get, "/foo/bar?bar=bat").request_path == "/foo/bar"
    assert conn(:get, "/foo/bar/?bar=bat").request_path == "/foo/bar/"
    assert conn(:get, "/foo//bar").request_path == "/foo//bar"
    assert conn(:get, "/foo//bar//").request_path == "/foo//bar//"
  end

  test "request_url/1" do
    conn = conn(:get, "http://example.com/foo?a=b&c=d")
    assert request_url(conn) == "http://example.com/foo?a=b&c=d"

    conn = conn(:get, "https://example.com/no_query_string")
    assert request_url(conn) == "https://example.com/no_query_string"
  end

  test "request_url/1 hides the default port number" do
    conn = conn(:get, "http://example.com:80/")
    assert request_url(conn) == "http://example.com/"

    conn = conn(:get, "http://example.com:1234/")
    assert request_url(conn) == "http://example.com:1234/"

    conn = conn(:get, "https://example.com:443/")
    assert request_url(conn) == "https://example.com/"

    conn = conn(:get, "https://example.com:1234/")
    assert request_url(conn) == "https://example.com:1234/"
  end

  test "status, resp_headers and resp_body" do
    conn = conn(:get, "/foo")
    assert conn.status == nil
    assert conn.resp_headers == [{"cache-control", "max-age=0, private, must-revalidate"}]
    assert conn.resp_body == nil
  end

  test "resp/3" do
    conn = conn(:get, "/foo")
    assert conn.state == :unset
    conn = resp(conn, 200, "HELLO")
    assert conn.state == :set
    assert conn.status == 200
    assert conn.resp_body == "HELLO"

    conn = resp(conn, :not_found, "WORLD")
    assert conn.state == :set
    assert conn.status == 404
    assert conn.resp_body == "WORLD"
  end

  test "resp/3 raises when connection was already sent" do
    conn = send_resp(conn(:head, "/foo"), 200, "HELLO")

    assert_raise Plug.Conn.AlreadySentError, fn ->
      resp(Process.get(:unused, conn), 200, "OTHER")
    end
  end

  test "send_resp/3" do
    conn = conn(:get, "/foo")
    assert conn.state == :unset
    assert conn.resp_body == nil
    conn = send_resp(conn, 200, "HELLO")
    assert conn.status == 200
    assert conn.resp_body == "HELLO"
    assert conn.state == :sent
  end

  test "send_resp/3 sends owner a message" do
    refute_received {:plug_conn, :sent}
    send_resp(conn(:get, "/foo"), 200, "HELLO")
    assert_received {:plug_conn, :sent}
    resp(conn(:get, "/foo"), 200, "HELLO")
    refute_received {:plug_conn, :sent}
  end

  test "send_resp/3 does not send on head" do
    conn = send_resp(conn(:head, "/foo"), 200, "HELLO")
    assert conn.resp_body == ""
  end

  test "send_resp/3 raises when connection was already sent" do
    conn = send_resp(conn(:head, "/foo"), 200, "HELLO")

    assert_raise Plug.Conn.AlreadySentError, fn ->
      send_resp(Process.get(:unused, conn), 200, "OTHER")
    end
  end

  test "send_resp/3 allows for iolist in the resp body" do
    refute_received {:plug_conn, :sent}
    conn = send_resp(conn(:get, "/foo"), 200, ["this ", ["is", " nested"]])
    assert_received {:plug_conn, :sent}
    assert conn.resp_body == "this is nested"
  end

  test "send_resp/3 runs before_send callbacks" do
    conn =
      conn(:get, "/foo")
      |> register_before_send(&put_resp_header(&1, "x-body", &1.resp_body))
      |> register_before_send(&put_resp_header(&1, "x-body", "default"))
      |> send_resp(200, "body")

    assert get_resp_header(conn, "x-body") == ["body"]
  end

  test "send_resp/3 uses the before_send status and body" do
    conn =
      conn(:get, "/foo")
      |> register_before_send(&resp(&1, 200, "new body"))
      |> send_resp(204, "")

    assert conn.status == 200
    assert conn.resp_body == "new body"
  end

  test "send_resp/3 uses the before_send cookies" do
    conn =
      conn(:get, "/foo")
      |> register_before_send(&put_resp_cookie(&1, "hello", "world"))
      |> send_resp(200, "")

    assert get_resp_cookies(conn)["hello"] == %{value: "world"}
  end

  test "send_resp/2 sets the body to empty string" do
    conn = conn(:get, "/foo")
    assert conn.state == :unset
    assert conn.resp_body == nil
    conn = send_resp(conn, 204)
    assert conn.status == 204
    assert conn.resp_body == ""
    assert conn.state == :sent
  end

  test "send_resp/1 raises if the connection was unset" do
    conn = conn(:get, "/goo")

    assert_raise ArgumentError, fn ->
      send_resp(conn)
    end
  end

  test "send_resp/1 raises if the connection was already sent" do
    conn = send_resp(conn(:get, "/boo"), 200, "ok")

    assert_raise Plug.Conn.AlreadySentError, fn ->
      send_resp(Process.get(:unused, conn))
    end
  end

  test "send_file/3" do
    conn = send_file(conn(:get, "/foo"), 200, __ENV__.file)
    assert conn.status == 200
    assert conn.resp_body =~ "send_file/3"
    assert conn.state == :file
  end

  test "send_file/3 raises on null-byte" do
    assert_raise ArgumentError, fn ->
      send_file(conn(:get, "/foo"), 200, "foo.md\0.html")
    end
  end

  test "send_file/3 sends self a message" do
    refute_received {:plug_conn, :sent}
    send_file(conn(:get, "/foo"), 200, __ENV__.file)
    assert_received {:plug_conn, :sent}
  end

  test "send_file/3 does not send on head" do
    conn = send_file(conn(:head, "/foo"), 200, __ENV__.file)
    assert conn.resp_body == ""
  end

  test "send_file/3 raises when connection was already sent" do
    conn = send_file(conn(:head, "/foo"), 200, __ENV__.file)

    assert_raise Plug.Conn.AlreadySentError, fn ->
      send_file(Process.get(:unused, conn), 200, __ENV__.file)
    end
  end

  test "send_file/3 runs before_send callbacks" do
    conn =
      conn(:get, "/foo")
      |> register_before_send(&put_resp_header(&1, "x-body", &1.resp_body || "FILE"))
      |> send_file(200, __ENV__.file)

    assert get_resp_header(conn, "x-body") == ["FILE"]
  end

  test "send_file/3 works with put_session/3 in a before_send callback" do
    opts = Plug.Session.init(store: ProcessStore, key: "foobar")
    conn = conn(:get, "/") |> Plug.Session.call(opts) |> fetch_session()

    conn =
      conn
      |> register_before_send(&put_session(&1, "foo", "bar"))
      |> send_file(200, __ENV__.file)

    assert conn.status == 200
    assert conn.resp_body =~ "send_file/3"
    assert conn.state == :file
    assert get_session(conn, "foo") == "bar"
  end

  test "send_file/5 limits on offset" do
    %File.Stat{type: :regular, size: size} = File.stat!(__ENV__.file)
    :rand.seed(:exs64)
    offset = round(:rand.uniform() * size)
    conn = send_file(conn(:get, "/foo"), 206, __ENV__.file, offset)
    assert conn.status == 206
    assert conn.state == :file
    assert byte_size(conn.resp_body) == size - offset
  end

  test "send_file/5 limits on offset and length" do
    %File.Stat{type: :regular, size: size} = File.stat!(__ENV__.file)
    :rand.seed(:exs64)
    offset = round(:rand.uniform() * size)
    length = round((size - offset) * 0.25)
    conn = send_file(conn(:get, "/foo"), 206, __ENV__.file, offset, length)
    assert conn.status == 206
    assert conn.state == :file
    assert byte_size(conn.resp_body) == length
  end

  test "send_chunked/3" do
    conn = send_chunked(conn(:get, "/foo"), 200)
    assert conn.status == 200
    assert conn.resp_body == ""
    {:ok, conn} = chunk(conn, "HELLO\n")
    assert conn.resp_body == "HELLO\n"
    {:ok, conn} = chunk(conn, ["WORLD", ["\n"]])
    assert conn.resp_body == "HELLO\nWORLD\n"
  end

  test "send_chunked/3 sends self a message" do
    refute_received {:plug_conn, :sent}
    send_chunked(conn(:get, "/foo"), 200)
    assert_received {:plug_conn, :sent}
  end

  test "send_chunked/3 does not send on head" do
    {:ok, conn} = conn(:head, "/foo") |> send_chunked(200) |> chunk("HELLO")
    assert conn.resp_body == ""
  end

  test "send_chunked/3 raises when connection was already sent" do
    conn = send_chunked(conn(:head, "/foo"), 200)

    assert_raise Plug.Conn.AlreadySentError, fn ->
      send_chunked(Process.get(:unused, conn), 200)
    end
  end

  test "send_chunked/3 runs before_send callbacks" do
    conn =
      conn(:get, "/foo")
      |> register_before_send(&put_resp_header(&1, "x-body", &1.resp_body || "CHUNK"))
      |> send_chunked(200)

    assert get_resp_header(conn, "x-body") == ["CHUNK"]
  end

  test "inform/3 performs an informational request" do
    conn = conn(:get, "/foo") |> inform(103, [{"link", "</style.css>; rel=preload; as=style"}])
    assert {103, [{"link", "</style.css>; rel=preload; as=style"}]} in sent_informs(conn)
  end

  test "inform/3 works with an atom or a status code" do
    conn =
      conn(:get, "/foo")
      |> inform(:early_hints, [{"link", "</style.css>; rel=preload; as=style"}])

    assert {103, [{"link", "</style.css>; rel=preload; as=style"}]} in sent_informs(conn)
  end

  test "inform/3 will raise if the response is sent before informing" do
    assert_raise(Plug.Conn.AlreadySentError, fn ->
      conn(:get, "/foo")
      |> send_chunked(200)
      |> inform(:early_hints, [{"link", "</style.css>; rel=preload; as=style"}])
    end)
  end

  test "inform/3 will raise if the status code is not valid based on rfc8297" do
    assert_raise(
      ArgumentError,
      "inform expects a status code between 100 and 199, got: 200",
      fn ->
        conn(:get, "/foo")
        |> inform(200, [{"link", "</style.css>; rel=preload; as=style"}])
        |> send_chunked(200)
      end
    )
  end

  test "inform/3 raises when invalid header value given" do
    value = "</style.css>\r\nBAR"

    message =
      ~S[value for header "link" contains control feed (\r), newline (\n) or null (\x00): ] <>
        inspect(value)

    assert_raise Plug.Conn.InvalidHeaderError, message, fn ->
      inform(conn(:get, "/foo"), 103, [{"link", value}])
    end

    value = "</style.css>\0BAR"

    message =
      ~S[value for header "link" contains control feed (\r), newline (\n) or null (\x00): ] <>
        inspect(value)

    assert_raise Plug.Conn.InvalidHeaderError, message, fn ->
      inform(conn(:get, "/foo"), 103, [{"link", value}])
    end
  end

  test "inform/3 accepts atom header keys (e.g. for websocket upgrades)" do
    conn = conn(:get, "/foo") |> inform(101, [{:upgrade, "websocket"}, {:connection, "Upgrade"}])
    assert {101, [{:upgrade, "websocket"}, {:connection, "Upgrade"}]} in sent_informs(conn)
  end

  test "inform!/3 performs an informational request" do
    conn = conn(:get, "/foo") |> inform!(103, [{"link", "</style.css>; rel=preload; as=style"}])
    assert {103, [{"link", "</style.css>; rel=preload; as=style"}]} in sent_informs(conn)
  end

  test "upgrade_adapter/3 requests an upgrade" do
    conn = conn(:get, "/foo") |> upgrade_adapter(:supported, opt: :supported)
    assert {:supported, [opt: :supported]} in sent_upgrades(conn)
  end

  test "upgrade_adapter/3 sets the connection to :upgraded for supported upgrades" do
    conn = conn(:get, "/foo") |> upgrade_adapter(:supported, opt: :supported)
    assert conn.state == :upgraded
  end

  test "upgrade_adapter/3 raises an error on unsupported upgrades" do
    assert_raise(
      ArgumentError,
      "upgrade to not_supported not supported by Plug.Adapters.Test.Conn",
      fn ->
        conn(:get, "/foo")
        |> upgrade_adapter(:not_supported, opt: :not_supported)
      end
    )
  end

  defmodule UpgradeErrorAdapter do
    def upgrade(_payload, _protocol, _args), do: {:error, :bad_args}
  end

  test "upgrade_adapter/3 raises an error on failed upgrades" do
    assert_raise(
      ArgumentError,
      "upgrade to websocket failed in Plug.ConnTest.UpgradeErrorAdapter: :bad_args",
      fn ->
        %{conn(:get, "/foo") | adapter: {UpgradeErrorAdapter, nil}}
        |> upgrade_adapter(:websocket, opt: :bad)
      end
    )
  end

  test "upgrade_adapter/3 will raise if the response is sent before upgrading" do
    conn = send_chunked(conn(:get, "/foo"), 200)

    assert_raise(Plug.Conn.AlreadySentError, fn ->
      upgrade_adapter(Process.get(:unused, conn), :supported, opt: :supported)
    end)
  end

  test "upgrade_adapter/3 runs before_send callbacks" do
    conn =
      conn(:get, "/foo")
      |> register_before_send(fn conn ->
        send(self(), {:state, conn.state})
        assert conn.status == 101

        conn
        |> put_resp_header("x-test", "UPGRADE")
        |> assign(:ran_before_send, true)
      end)
      |> upgrade_adapter(:supported, opt: :supported)

    assert_receive {:state, :set_upgrade}

    assert {"x-test", "UPGRADE"} in conn.resp_headers
    assert conn.assigns[:ran_before_send] == true
  end

  test "chunk/2 raises if send_chunked/3 hasn't been called yet" do
    conn = conn(:get, "/")

    assert_raise ArgumentError, fn ->
      chunk(conn, "foobar")
    end
  end

  test "put_resp_header/3" do
    conn1 = put_resp_header(conn(:head, "/foo"), "x-foo", "bar")
    assert get_resp_header(conn1, "x-foo") == ["bar"]
    conn2 = put_resp_header(conn1, "x-foo", "baz")
    assert get_resp_header(conn2, "x-foo") == ["baz"]
    assert length(conn1.resp_headers) == length(conn2.resp_headers)
  end

  test "put_resp_header/3 raises when the conn was already been sent" do
    conn = send_resp(conn(:get, "/foo"), 200, "ok")

    assert_raise Plug.Conn.AlreadySentError, fn ->
      put_resp_header(Process.get(:unused, conn), "x-foo", "bar")
    end
  end

  test "put_resp_header/3 raises when the conn is chunked" do
    conn = send_chunked(conn(:get, "/foo"), 200)

    assert_raise Plug.Conn.AlreadySentError, fn ->
      put_resp_header(Process.get(:unused, conn), "x-foo", "bar")
    end
  end

  test "put_resp_header/3 raises when non-normalized header key given" do
    Application.put_env(:plug, :validate_header_keys_during_test, true)
    conn = conn(:get, "/foo")

    assert_raise Plug.Conn.InvalidHeaderError, ~S[header key is not lowercase: "X-Foo"], fn ->
      put_resp_header(conn, "X-Foo", "bar")
    end
  end

  test "put_resp_header/3 doesn't raise with non-normalized header key given when :validate_header_keys_during_test is disabled" do
    Application.put_env(:plug, :validate_header_keys_during_test, false)
    conn = conn(:get, "/foo")
    put_resp_header(conn, "X-Foo", "bar")
  end

  test "put_resp_header/3 raises when invalid header key given" do
    Application.put_env(:plug, :validate_header_keys_during_test, true)
    conn = conn(:get, "/foo")

    assert_raise Plug.Conn.InvalidHeaderError,
                 ~S[header "foo\r" contains a control feed (\r), colon (:), newline (\n) or null (\x00)],
                 fn ->
                   put_resp_header(conn, "foo\r", "bar")
                 end
  end

  test "put_resp_header/3 raises when invalid header key given even when :validate_header_keys_during_test is disabled" do
    Application.put_env(:plug, :validate_header_keys_during_test, false)
    conn = conn(:get, "/foo")

    assert_raise Plug.Conn.InvalidHeaderError,
                 ~S[header "foo\r" contains a control feed (\r), colon (:), newline (\n) or null (\x00)],
                 fn ->
                   put_resp_header(conn, "foo\r", "bar")
                 end
  end

  test "put_resp_header/3 raises when invalid header value given" do
    message =
      ~S[value for header "x-sample" contains control feed (\r), newline (\n) or null (\x00): "value\rBAR"]

    assert_raise Plug.Conn.InvalidHeaderError, message, fn ->
      put_resp_header(conn(:get, "/foo"), "x-sample", "value\rBAR")
    end

    message =
      ~S[value for header "x-sample" contains control feed (\r), newline (\n) or null (\x00): "value\n\nBAR"]

    assert_raise Plug.Conn.InvalidHeaderError, message, fn ->
      put_resp_header(conn(:get, "/foo"), "x-sample", "value\n\nBAR")
    end
  end

  test "put_resp_header/3 validates keys and values across 7-byte chunk boundaries" do
    conn = conn(:get, "/foo")
    base = "abcdefghijklmnop"

    for pos <- 0..15 do
      prefix = binary_part(base, 0, pos)
      suffix = binary_part(base, pos + 1, 15 - pos)

      for bad <- [":", "\r", "\n", "\0"] do
        assert_raise Plug.Conn.InvalidHeaderError, fn ->
          put_resp_header(conn, prefix <> bad <> suffix, "ok")
        end
      end

      for bad <- ["\r", "\n", "\0"] do
        assert_raise Plug.Conn.InvalidHeaderError, fn ->
          put_resp_header(conn, "x-sample", prefix <> bad <> suffix)
        end
      end

      for ok_byte <- [1, 9, 15, 16, ?9, ?;, 127, 128, 255] do
        key = prefix <> <<ok_byte>> <> suffix
        val = prefix <> <<ok_byte>> <> suffix
        assert get_resp_header(put_resp_header(conn, key, val), key) == [val]
      end
    end
  end

  test "prepend_resp_headers/2" do
    conn1 = prepend_resp_headers(conn(:head, "/foo"), [{"x-foo", "bar"}])
    assert get_resp_header(conn1, "x-foo") == ["bar"]
    conn2 = prepend_resp_headers(conn1, [{"x-foo", "baz"}])
    assert get_resp_header(conn2, "x-foo") == ["baz", "bar"]
  end

  test "prepend_resp_headers/2 raises when the conn was already been sent" do
    conn = send_resp(conn(:get, "/foo"), 200, "ok")

    assert_raise Plug.Conn.AlreadySentError, fn ->
      prepend_resp_headers(Process.get(:unused, conn), [{"x-foo", "bar"}])
    end
  end

  test "prepend_resp_headers/2 raises when the conn is chunked" do
    conn = send_chunked(conn(:get, "/foo"), 200)

    assert_raise Plug.Conn.AlreadySentError, fn ->
      prepend_resp_headers(Process.get(:unused, conn), [{"x-foo", "bar"}])
    end
  end

  test "prepend_resp_headers/2 raises when non-normalized header key given" do
    Application.put_env(:plug, :validate_header_keys_during_test, true)
    conn = conn(:get, "/foo")

    assert_raise Plug.Conn.InvalidHeaderError, ~S[header key is not lowercase: "X-Foo"], fn ->
      prepend_resp_headers(conn, [{"X-Foo", "bar"}])
    end
  end

  test "prepend_resp_headers/2 doesn't raise with non-normalized header key given when :validate_header_keys_during_test is disabled" do
    Application.put_env(:plug, :validate_header_keys_during_test, false)
    conn = conn(:get, "/foo")
    prepend_resp_headers(conn, [{"X-Foo", "bar"}])
  end

  test "prepend_resp_headers/2 raises when invalid header value given" do
    message =
      ~S[value for header "x-sample" contains control feed (\r), newline (\n) or null (\x00): "value\rBAR"]

    assert_raise Plug.Conn.InvalidHeaderError, message, fn ->
      prepend_resp_headers(conn(:get, "/foo"), [{"x-sample", "value\rBAR"}])
    end

    message =
      ~S[value for header "x-sample" contains control feed (\r), newline (\n) or null (\x00): "value\n\nBAR"]

    assert_raise Plug.Conn.InvalidHeaderError, message, fn ->
      prepend_resp_headers(conn(:get, "/foo"), [{"x-sample", "value\n\nBAR"}])
    end
  end

  test "prepend_resp_headers/2 raises when invalid header key given" do
    Application.put_env(:plug, :validate_header_keys_during_test, true)
    conn = conn(:get, "/foo")

    assert_raise Plug.Conn.InvalidHeaderError,
                 ~S[header "foo\n" contains a control feed (\r), colon (:), newline (\n) or null (\x00)],
                 fn ->
                   prepend_resp_headers(conn, [{"foo\n", "bar"}])
                 end
  end

  test "prepend_resp_header/2 raises when invalid header key given even when :validate_header_keys_during_test is disabled" do
    Application.put_env(:plug, :validate_header_keys_during_test, false)
    conn = conn(:get, "/foo")

    assert_raise Plug.Conn.InvalidHeaderError,
                 ~S[header "foo\n" contains a control feed (\r), colon (:), newline (\n) or null (\x00)],
                 fn ->
                   prepend_resp_headers(conn, [{"foo\n", "bar"}])
                 end
  end

  test "merge_resp_headers/3 raises when invalid header value given" do
    message =
      ~S[value for header "x-sample" contains control feed (\r), newline (\n) or null (\x00): "value\rBAR"]

    assert_raise Plug.Conn.InvalidHeaderError, message, fn ->
      merge_resp_headers(conn(:get, "/foo"), [{"x-sample", "value\rBAR"}])
    end

    message =
      ~S[value for header "x-sample" contains control feed (\r), newline (\n) or null (\x00): "value\n\nBAR"]

    assert_raise Plug.Conn.InvalidHeaderError, message, fn ->
      merge_resp_headers(conn(:get, "/foo"), [{"x-sample", "value\n\nBAR"}])
    end
  end

  test "merge_resp_headers/3" do
    conn1 = merge_resp_headers(conn(:head, "/foo"), %{"x-foo" => "bar", "x-bar" => "baz"})
    assert get_resp_header(conn1, "x-foo") == ["bar"]
    assert get_resp_header(conn1, "x-bar") == ["baz"]
    conn2 = merge_resp_headers(conn1, %{"x-foo" => "new"})
    assert get_resp_header(conn2, "x-foo") == ["new"]
    assert get_resp_header(conn2, "x-bar") == ["baz"]
    assert length(conn1.resp_headers) == length(conn2.resp_headers)
  end

  test "delete_resp_header/2" do
    conn = put_resp_header(conn(:head, "/foo"), "x-foo", "bar")
    assert get_resp_header(conn, "x-foo") == ["bar"]
    conn = delete_resp_header(conn, "x-foo")
    assert get_resp_header(conn, "x-foo") == []
  end

  test "delete_resp_header/2 raises when the conn was already been sent" do
    conn = send_resp(conn(:head, "/foo"), 200, "ok")

    assert_raise Plug.Conn.AlreadySentError, fn ->
      delete_resp_header(Process.get(:unused, conn), "x-foo")
    end
  end

  test "update_resp_header/4" do
    conn1 = put_resp_header(conn(:head, "/foo"), "x-foo", "bar")
    conn2 = update_resp_header(conn1, "x-foo", "bong", &(&1 <> ", baz"))
    assert get_resp_header(conn2, "x-foo") == ["bar, baz"]
    assert length(conn1.resp_headers) == length(conn2.resp_headers)

    conn1 = conn(:head, "/foo")
    conn2 = update_resp_header(conn1, "x-foo", "bong", &(&1 <> ", baz"))
    assert get_resp_header(conn2, "x-foo") == ["bong"]

    conn1 = %{conn(:head, "/foo") | resp_headers: [{"x-foo", "foo"}, {"x-foo", "bar"}]}
    conn2 = update_resp_header(conn1, "x-foo", "in", &String.upcase/1)
    assert get_resp_header(conn2, "x-foo") == ["FOO", "bar"]
  end

  test "update_resp_header/4 raises when the conn was already been sent" do
    conn = send_resp(conn(:head, "/foo"), 200, "ok")

    assert_raise Plug.Conn.AlreadySentError, fn ->
      update_resp_header(Process.get(:unused, conn), "x-foo", "init", & &1)
    end
  end

  test "update_resp_header/4 raises when the conn is chunked" do
    conn = send_chunked(conn(:get, "/foo"), 200)

    assert_raise Plug.Conn.AlreadySentError, fn ->
      update_resp_header(Process.get(:unused, conn), "x-foo", "init", & &1)
    end
  end

  test "put_resp_content_type/3" do
    conn = conn(:head, "/foo")

    resp_headers = put_resp_content_type(conn, "text/html").resp_headers
    assert {"content-type", "text/html; charset=utf-8"} in resp_headers

    resp_headers = put_resp_content_type(conn, "text/html", "iso").resp_headers
    assert {"content-type", "text/html; charset=iso"} in resp_headers

    resp_headers = put_resp_content_type(conn, "text/html", nil).resp_headers
    assert {"content-type", "text/html"} in resp_headers
  end

  test "resp/3 and send_resp/1" do
    conn = resp(conn(:get, "/foo"), 200, "HELLO")
    assert conn.status == 200
    assert conn.resp_body == "HELLO"

    conn = send_resp(conn)
    assert conn.status == 200
    assert conn.resp_body == "HELLO"
  end

  test "get_req_header/2, put_req_header/3 and delete_req_header/2" do
    conn = conn(:get, "/")
    assert get_req_header(conn, "foo") == []

    conn = put_req_header(conn, "foo", "bar")
    assert get_req_header(conn, "foo") == ["bar"]

    conn = put_req_header(conn, "foo", "baz")
    assert get_req_header(conn, "foo") == ["baz"]

    conn = delete_req_header(conn, "foo")
    assert get_req_header(conn, "foo") == []
  end

  test "merge_req_headers/3" do
    conn1 = merge_req_headers(conn(:head, "/foo"), %{"x-foo" => "bar", "x-bar" => "baz"})
    assert get_req_header(conn1, "x-foo") == ["bar"]
    assert get_req_header(conn1, "x-bar") == ["baz"]
    conn2 = merge_req_headers(conn1, %{"x-foo" => "new"})
    assert get_req_header(conn2, "x-foo") == ["new"]
    assert get_req_header(conn2, "x-bar") == ["baz"]
    assert length(conn1.req_headers) == length(conn2.req_headers)
  end

  test "prepend_req_headers/2" do
    conn1 = prepend_req_headers(conn(:head, "/foo"), [{"x-foo", "bar"}])
    assert get_req_header(conn1, "x-foo") == ["bar"]
    conn2 = prepend_req_headers(conn1, [{"x-foo", "baz"}])
    assert get_req_header(conn2, "x-foo") == ["baz", "bar"]
  end

  test "prepend_req_headers/2 raises when the conn was already been sent" do
    conn = send_resp(conn(:get, "/foo"), 200, "ok")

    assert_raise Plug.Conn.AlreadySentError, fn ->
      prepend_req_headers(Process.get(:unused, conn), [{"x-foo", "bar"}])
    end
  end

  test "prepend_req_headers/2 raises when the conn is chunked" do
    conn = send_chunked(conn(:get, "/foo"), 200)

    assert_raise Plug.Conn.AlreadySentError, fn ->
      prepend_req_headers(Process.get(:unused, conn), [{"x-foo", "bar"}])
    end
  end

  test "prepend_req_headers/2 raises when non-normalized header key given" do
    Application.put_env(:plug, :validate_header_keys_during_test, true)
    conn = conn(:get, "/foo")

    assert_raise Plug.Conn.InvalidHeaderError, ~S[header key is not lowercase: "X-Foo"], fn ->
      prepend_req_headers(conn, [{"X-Foo", "bar"}])
    end
  end

  test "prepend_req_headers/2 doesn't raise with non-normalized header key given when :validate_header_keys_during_test is disabled" do
    Application.put_env(:plug, :validate_header_keys_during_test, false)
    conn = conn(:get, "/foo")
    prepend_req_headers(conn, [{"X-Foo", "bar"}])
  end

  test "put_req_header/3" do
    conn1 = put_req_header(conn(:head, "/foo"), "x-foo", "bar")
    assert get_req_header(conn1, "x-foo") == ["bar"]
    conn2 = put_req_header(conn1, "x-foo", "baz")
    assert get_req_header(conn2, "x-foo") == ["baz"]
    assert length(conn1.req_headers) == length(conn2.req_headers)
  end

  test "put_req_header/3 raises when the conn was already been sent" do
    conn = send_resp(conn(:get, "/foo"), 200, "ok")

    assert_raise Plug.Conn.AlreadySentError, fn ->
      put_req_header(Process.get(:unused, conn), "x-foo", "bar")
    end
  end

  test "put_req_header/3 raises when non-normalized header key given" do
    Application.put_env(:plug, :validate_header_keys_during_test, true)
    conn = conn(:get, "/foo")

    assert_raise Plug.Conn.InvalidHeaderError, ~S[header key is not lowercase: "X-Foo"], fn ->
      put_req_header(conn, "X-Foo", "bar")
    end
  end

  test "put_req_header/3 raises when trying to set the host header" do
    Application.put_env(:plug, :validate_header_keys_during_test, true)
    conn = conn(:get, "/foo")

    assert_raise Plug.Conn.InvalidHeaderError,
                 ~S[set the host header with %Plug.Conn{conn | host: "example.com"}],
                 fn ->
                   put_req_header(conn, "host", "bar")
                 end
  end

  test "put_req_header/3 raises when trying to set the host header even when :validate_header_keys_during_test is disabled" do
    Application.put_env(:plug, :validate_header_keys_during_test, false)
    conn = conn(:get, "/foo")

    assert_raise Plug.Conn.InvalidHeaderError,
                 ~S[set the host header with %Plug.Conn{conn | host: "example.com"}],
                 fn ->
                   put_req_header(conn, "host", "bar")
                 end
  end

  test "put_req_header/3 doesn't raise with non-normalized header key given when :validate_header_keys_during_test is disabled" do
    Application.put_env(:plug, :validate_header_keys_during_test, false)
    conn = conn(:get, "/foo")
    put_req_header(conn, "X-Foo", "bar")
  end

  test "delete_req_header/2" do
    conn = put_req_header(conn(:head, "/foo"), "x-foo", "bar")
    assert get_req_header(conn, "x-foo") == ["bar"]
    conn = delete_req_header(conn, "x-foo")
    assert get_req_header(conn, "x-foo") == []
  end

  test "delete_req_header/2 raises when the conn was already been sent" do
    conn = send_resp(conn(:head, "/foo"), 200, "ok")

    assert_raise Plug.Conn.AlreadySentError, fn ->
      delete_req_header(Process.get(:unused, conn), "x-foo")
    end
  end

  test "update_req_header/4" do
    conn1 = put_req_header(conn(:head, "/foo"), "x-foo", "bar")
    conn2 = update_req_header(conn1, "x-foo", "bong", &(&1 <> ", baz"))
    assert get_req_header(conn2, "x-foo") == ["bar, baz"]
    assert length(conn1.req_headers) == length(conn2.req_headers)

    conn1 = conn(:head, "/foo")
    conn2 = update_req_header(conn1, "x-foo", "bong", &(&1 <> ", baz"))
    assert get_req_header(conn2, "x-foo") == ["bong"]

    conn1 = %{conn(:head, "/foo") | req_headers: [{"x-foo", "foo"}, {"x-foo", "bar"}]}
    conn2 = update_req_header(conn1, "x-foo", "in", &String.upcase/1)
    assert get_req_header(conn2, "x-foo") == ["FOO", "bar"]
  end

  test "update_req_header/4 raises when the conn was already been sent" do
    conn = send_resp(conn(:head, "/foo"), 200, "ok")

    assert_raise Plug.Conn.AlreadySentError, fn ->
      update_req_header(Process.get(:unused, conn), "x-foo", "init", & &1)
    end
  end

  test "read_body/1" do
    body = :binary.copy("abcdefghij", 1000)
    conn = put_req_header(conn(:post, "/foo", body), "content-type", "text/plain")
    assert {:ok, ^body, conn} = read_body(conn)
    assert {:ok, "", _} = read_body(conn)
  end

  test "read_body/2 partial retrieval" do
    body = :binary.copy("abcdefghij", 100)
    conn = put_req_header(conn(:post, "/foo", body), "content-type", "text/plain")
    assert {:more, _, _} = read_body(conn, length: 100)
  end

  test "read_part_headers/2 returns too_large while accumulating multipart headers" do
    body =
      [
        "--deadbeef\r\ncontent-disposition: form-data; name=\"x\"\r\ncontent-type: ",
        String.duplicate("a", 2_000),
        "\r\n\r\nabc\r\n--deadbeef--\r\n"
      ]
      |> IO.iodata_to_binary()

    conn =
      conn(:post, "/", body)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")

    assert {:error, :too_large, _conn} = read_part_headers(conn, length: 1_000)
  end

  test "read_part_headers/2 rejects headers which discard more than they keep" do
    make_conn = fn headers ->
      body = "--deadbeef\r\n" <> headers <> "\r\n\r\nbody"

      conn(:post, "/", body)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
    end

    assert {:ok, [{"x", "a"}], _} =
             read_part_headers(make_conn.("x:" <> String.duplicate(" ", 9) <> "a"))

    assert {:ok, [{"x", "ab"}], _} = read_part_headers(make_conn.("x: a\r\n b"))

    padding = String.duplicate(" ", 1_000)
    assert {:error, :too_large, _} = read_part_headers(make_conn.("x:" <> padding <> "a"))
    assert {:error, :too_large, _} = read_part_headers(make_conn.("x" <> padding <> ": a"))
    assert {:error, :too_large, _} = read_part_headers(make_conn.(":" <> padding <> "\r\nx: a"))

    folds = String.duplicate("\r\n ", 1_000)
    assert {:error, :too_large, _} = read_part_headers(make_conn.("x: a" <> folds))
  end

  test "read_part_headers/2 limits the number of headers per part" do
    make_conn = fn headers ->
      body = "--deadbeef\r\n" <> headers <> "\r\nbody"

      conn(:post, "/", body)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")
    end

    ten = String.duplicate("x: y\r\n", 10)
    assert {:ok, headers, _} = read_part_headers(make_conn.(ten))
    assert length(headers) == 10
    assert {:error, :too_large, _} = read_part_headers(make_conn.(ten <> "x: y\r\n"))

    assert {:ok, headers, _} =
             read_part_headers(make_conn.(ten <> "x: y\r\n"), max_headers: :infinity)

    assert length(headers) == 11
    assert {:error, :too_large, _} = read_part_headers(make_conn.(ten), max_headers: 9)
    assert {:ok, [], _} = read_part_headers(make_conn.(""), max_headers: 0)
    assert {:error, :too_large, _} = read_part_headers(make_conn.("x: y\r\n"), max_headers: 0)

    assert {:ok, [{"x", "ab"}], _} =
             read_part_headers(make_conn.("x: a\r\n b\r\n"), max_headers: 1)

    assert_raise ArgumentError, ~r/:max_headers must be/, fn ->
      read_part_headers(make_conn.(ten), max_headers: -1)
    end
  end

  test "read_part_headers/2 discards empty names while counting them towards the limit" do
    body = "--deadbeef\r\n:\r\n: value\r\nx-empty:\r\nx-value: yes\r\n\r\nbody"

    conn =
      conn(:post, "/", body)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")

    assert {:ok, [{"x-value", "yes"}, {"x-empty", ""}], _} = read_part_headers(conn)
    assert {:error, :too_large, _} = read_part_headers(conn, max_headers: 3)
  end

  test "read_part_headers/2 returns too_large for buffered multipart headers over the limit" do
    buffer =
      [
        "--deadbeef\r\ncontent-disposition: form-data; name=\"x\"\r\ncontent-type: ",
        String.duplicate("a", 2_000),
        "\r\n\r\nabc\r\n--deadbeef--\r\n"
      ]
      |> IO.iodata_to_binary()

    conn =
      conn(:post, "/", "")
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")

    conn = %{
      conn
      | private:
          Map.put(
            conn.private,
            :plug_multipart,
            {"deadbeef", :binary.compile_pattern("\r\n--deadbeef"), buffer}
          )
    }

    assert {:error, :too_large, _conn} = read_part_headers(conn, length: 1_000)
  end

  test "read_part_headers/2 returns too_large for multipart preambles over the limit" do
    body =
      [
        String.duplicate("P", 5_000),
        "\r\n--deadbeef\r\ncontent-disposition: form-data; name=\"x\"\r\n\r\nabc\r\n--deadbeef--\r\n"
      ]
      |> IO.iodata_to_binary()

    conn =
      conn(:post, "/", body)
      |> put_req_header("content-type", "multipart/form-data; boundary=deadbeef")

    assert {:error, :too_large, _conn} = read_part_headers(conn, length: 1_000)
  end

  test "multipart preambles are skipped when split across reads" do
    part =
      "\r\n--deadbeef\r\ncontent-disposition: form-data; name=\"x\"\r\n\r\nabc\r\n--deadbeef--\r\n"

    for preamble <- ["PPPPPPPPPPPPPPPPPPPP", "P\r\n\r\nPPPPPPPPPPPPPPP"], size <- 1..40 do
      assert {:ok, [{"content-disposition", "form-data; name=\"x\""}], _rest} =
               parse_split_headers("", preamble <> part, size)
    end
  end

  test "multipart header names and values cannot contain line breaks" do
    for headers <- [
          "foo\nbar: baz",
          "foo\rbar: baz",
          "foo\r\nbar: baz",
          "x-no-colon\r\n\r\nbody: has-colon",
          "foo: bar\nbaz",
          "foo: bar\rbaz"
        ] do
      assert_raise ErlangError, ~r/invalid_header_(name|value)/, fn ->
        :plug_multipart.parse_headers(
          "--deadbeef\r\n#{headers}\r\n\r\n",
          "deadbeef",
          :binary.compile_pattern("\r\n--deadbeef"),
          10
        )
      end
    end
  end

  # Feeds the multipart parser the way read_part_headers/2 does
  defp parse_split_headers(data, body, size) do
    {chunk, body} = String.split_at(body, size)

    case :plug_multipart.parse_headers(
           data <> chunk,
           "deadbeef",
           :binary.compile_pattern("\r\n--deadbeef"),
           10
         ) do
      :more -> parse_split_headers(data <> chunk, body, size)
      {:more, rest} -> parse_split_headers(rest, body, size)
      other -> other
    end
  end

  test "query_params/1 and fetch_query_params/1" do
    conn = conn(:get, "/foo?a=b&c=d")
    assert conn.query_params == %Plug.Conn.Unfetched{aspect: :query_params}
    conn = fetch_query_params(conn)
    assert conn.query_params == %{"a" => "b", "c" => "d"}

    # Pluggable
    conn = fetch_query_params(conn(:get, "/foo"), [])
    assert conn.query_params == %{}
  end

  test "query_params/1, params/1 and fetch_query_params/1" do
    conn = conn(:get, "/foo?a=b&c=d")
    assert conn.params == %Plug.Conn.Unfetched{aspect: :params}
    conn = fetch_query_params(conn)
    assert conn.params == %{"a" => "b", "c" => "d"}

    conn = conn(:get, "/foo?a=b&c=d")
    conn = put_in(conn.params, %{"a" => "z"})
    conn = fetch_query_params(conn)
    assert conn.params == %{"a" => "z", "c" => "d"}

    conn = conn(:get, "/foo")
    conn = %{conn | params: %Plug.Conn.Unfetched{aspect: :params}}
    conn = fetch_query_params(conn)
    assert conn.query_params == %{}
    assert conn.params == %{}

    conn = conn(:get, "/foo")
    conn = put_in(conn.params, %{"a" => "z"})
    conn = fetch_query_params(conn)
    assert conn.query_params == %{}
    assert conn.params == %{"a" => "z"}
  end

  test "fetch_query_params/1 with invalid utf-8" do
    conn = conn(:get, "/foo?a=" <> <<139>>)

    assert_raise Plug.Conn.InvalidQueryError,
                 "invalid UTF-8 on urlencoded params, got byte 139",
                 fn ->
                   fetch_query_params(conn)
                 end

    conn = conn(:get, "/foo?a=" <> URI.encode_www_form(<<139>>))

    assert_raise Plug.Conn.InvalidQueryError,
                 "invalid UTF-8 on urlencoded params, got byte 139",
                 fn ->
                   fetch_query_params(conn)
                 end
  end

  test "fetch_query_params/2 with max_params" do
    conn = fetch_query_params(conn(:get, "/foo?a=1&b[c]=2"), max_params: 3)
    assert conn.query_params == %{"a" => "1", "b" => %{"c" => "2"}}

    assert_raise Plug.Conn.InvalidQueryError, ~r/maximum number of query params is 2/, fn ->
      fetch_query_params(conn(:get, "/foo?a=1&b[c]=2"), max_params: 2)
    end
  end

  test "fetch_query_params/1 with low length" do
    conn = conn(:get, "/foo?abc=123")

    assert_raise Plug.Conn.InvalidQueryError,
                 "maximum query string length is 5, got a query with 7 bytes",
                 fn ->
                   fetch_query_params(conn, length: 5)
                 end
  end

  test "req_cookies/1 and fetch_cookies/1" do
    conn = put_req_header(conn(:get, "/"), "cookie", "foo=bar; baz=bat")
    assert conn.req_cookies == %Plug.Conn.Unfetched{aspect: :cookies}
    conn = fetch_cookies(conn)
    assert conn.req_cookies == %{"foo" => "bar", "baz" => "bat"}

    # Pluggable
    conn = fetch_cookies(conn(:get, "/foo"), [])
    assert conn.req_cookies == %{}
  end

  test "put_req_cookie/3 and delete_req_cookie/2" do
    conn = conn(:get, "/")
    assert get_req_header(conn, "cookie") == []

    conn = put_req_cookie(conn, "foo", "bar")
    assert get_req_header(conn, "cookie") == ["foo=bar"]

    conn = delete_req_cookie(conn, "foo")
    assert get_req_header(conn, "cookie") == []

    conn = conn |> put_req_cookie("foo", "bar") |> put_req_cookie("baz", "bat") |> fetch_cookies
    assert conn.req_cookies["foo"] == "bar"
    assert conn.req_cookies["baz"] == "bat"

    assert_raise ArgumentError, fn ->
      put_req_cookie(conn, "foo", "bar")
    end
  end

  test "put_resp_cookie/4 and delete_resp_cookie/3" do
    conn = send_resp(conn(:get, "/"), 200, "ok")
    assert get_resp_header(conn, "set-cookie") == []

    conn = conn(:get, "/") |> put_resp_cookie("foo", "baz", path: "/baz") |> send_resp(200, "ok")

    assert get_resp_cookies(conn)["foo"] == %{value: "baz", path: "/baz"}
    assert get_resp_header(conn, "set-cookie") == ["foo=baz; path=/baz; HttpOnly"]

    conn =
      conn(:get, "/")
      |> put_resp_cookie("foo", "baz")
      |> delete_resp_cookie("foo", path: "/baz")
      |> send_resp(200, "ok")

    assert get_resp_cookies(conn)["foo"] ==
             %{max_age: 0, universal_time: {{1970, 1, 1}, {0, 0, 0}}, path: "/baz"}

    assert get_resp_header(conn, "set-cookie") ==
             ["foo=; path=/baz; expires=Thu, 01 Jan 1970 00:00:00 GMT; max-age=0; HttpOnly"]
  end

  test "put_resp_cookie/4 raises when over 4096 bytes" do
    assert_raise Plug.Conn.CookieOverflowError, fn ->
      conn(:get, "/")
      |> put_resp_cookie("foo", String.duplicate("a", 4095))
      |> send_resp(200, "OK")
    end
  end

  test "put_resp_cookie/4 raises on new line" do
    assert_raise Plug.Conn.InvalidHeaderError, fn ->
      conn(:get, "/")
      |> put_resp_cookie("foo", "bar\nbaz")
      |> send_resp(200, "OK")
    end

    assert_raise Plug.Conn.InvalidHeaderError, fn ->
      conn(:get, "/")
      |> put_resp_cookie("foo", "bar", domain: "example.com\n")
      |> send_resp(200, "OK")
    end

    assert_raise Plug.Conn.InvalidHeaderError, fn ->
      conn(:get, "/")
      |> put_resp_cookie("foo", "bar", extra: "SameSite=Lax\n")
      |> send_resp(200, "OK")
    end
  end

  test "put_resp_cookie/4 is secure on https" do
    conn =
      conn(:get, "https://example.com/")
      |> put_resp_cookie("foo", "baz", path: "/baz")
      |> send_resp(200, "ok")

    assert get_resp_cookies(conn)["foo"] == %{value: "baz", path: "/baz", secure: true}

    conn =
      conn(:get, "https://example.com/")
      |> put_resp_cookie("foo", "baz", path: "/baz", secure: false)
      |> send_resp(200, "ok")

    assert get_resp_cookies(conn)["foo"] == %{value: "baz", path: "/baz", secure: false}
  end

  test "delete_resp_cookie/3 ignores max_age and universal_time" do
    cookie_opts = [
      path: "/baz",
      max_age: 1000,
      universal_time: {{4000, 1, 1}, {0, 0, 0}}
    ]

    conn =
      conn(:get, "/")
      |> delete_resp_cookie("foo", cookie_opts)
      |> send_resp(200, "ok")

    assert get_resp_cookies(conn)["foo"].max_age == 0
    assert get_resp_cookies(conn)["foo"].universal_time == {{1970, 1, 1}, {0, 0, 0}}
  end

  test "delete_resp_cookie/3 uses connection scheme to detect secure" do
    cookie_opts = [
      path: "/baz",
      max_age: 1000,
      universal_time: {{4000, 1, 1}, {0, 0, 0}}
    ]

    conn =
      conn(:get, "https://example.com/")
      |> delete_resp_cookie("foo", cookie_opts)
      |> send_resp(200, "ok")

    assert get_resp_cookies(conn)["foo"].secure == true
    assert get_resp_cookies(conn)["foo"].max_age == 0
    assert get_resp_cookies(conn)["foo"].universal_time == {{1970, 1, 1}, {0, 0, 0}}
  end

  test "put_resp_cookie/4 and delete_resp_cookie/3 raise when the connection was already sent" do
    conn = send_resp(conn(:get, "/foo"), 200, "ok")

    assert_raise Plug.Conn.AlreadySentError, fn ->
      put_resp_cookie(conn, "foo", "bar")
    end

    assert_raise Plug.Conn.AlreadySentError, fn ->
      delete_resp_cookie(conn, "foo")
    end
  end

  test "put_resp_cookie/4 and delete_resp_cookie/3 raise when the connection is chunked" do
    conn = send_chunked(conn(:get, "/foo"), 200)

    assert_raise Plug.Conn.AlreadySentError, fn ->
      put_resp_cookie(conn, "foo", "bar")
    end

    assert_raise Plug.Conn.AlreadySentError, fn ->
      delete_resp_cookie(conn, "foo")
    end
  end

  test "recycle_cookies/2" do
    conn =
      conn(:get, "/foo", a: "b", c: [%{d: "e"}, "f"])
      |> put_req_cookie("req_cookie", "req_cookie")
      |> put_req_cookie("del_cookie", "del_cookie")
      |> put_req_cookie("over_cookie", "pre_cookie")
      |> put_resp_cookie("over_cookie", "pos_cookie")
      |> put_resp_cookie("resp_cookie", "resp_cookie")
      |> delete_resp_cookie("del_cookie")

    conn = conn(:get, "/") |> recycle_cookies(conn) |> fetch_cookies()

    assert get_cookies(conn) == %{
             "req_cookie" => "req_cookie",
             "over_cookie" => "pos_cookie",
             "resp_cookie" => "resp_cookie"
           }
  end

  test "fetch_cookies/2 loaded early" do
    conn = put_req_cookie(conn(:get, "/"), "foo", "bar")
    assert_raise ArgumentError, fn -> get_cookies(conn) end

    conn = fetch_cookies(conn)
    assert get_cookies(conn)["foo"] == "bar"

    conn = put_resp_cookie(conn, "bar", "baz")
    assert get_cookies(conn)["bar"] == "baz"

    conn = put_resp_cookie(conn, "foo", "baz")
    assert get_cookies(conn)["foo"] == "baz"

    conn = delete_resp_cookie(conn, "foo")
    refute get_cookies(conn)["foo"]
  end

  test "fetch_cookies/2 loaded late" do
    conn = conn(:get, "/") |> put_req_cookie("foo", "bar") |> put_req_cookie("bar", "baz")
    assert_raise ArgumentError, fn -> get_cookies(conn) end

    conn =
      conn
      |> put_resp_cookie("foo", "baz")
      |> put_resp_cookie("baz", "bat")
      |> delete_resp_cookie("bar")
      |> fetch_cookies

    assert get_cookies(conn)["foo"] == "baz"
    assert get_cookies(conn)["baz"] == "bat"
    refute get_cookies(conn)["bar"]
  end

  describe "signed and encrypted cookies" do
    defp secret_conn do
      %{conn(:get, "/") | secret_key_base: String.duplicate("abcdefgh", 8)}
    end

    test "put_resp_cookie/4 with sign: true" do
      conn =
        secret_conn()
        |> fetch_cookies()
        |> put_resp_cookie("foo", {:signed, :cookie}, sign: true)
        |> send_resp(200, "OK")

      # The non-signed value is stored in the get_cookies(conn) and
      # the signed value in get_resp_cookies(conn)
      assert get_cookies(conn)["foo"] == {:signed, :cookie}
      value = get_resp_cookies(conn)["foo"][:value]
      assert value =~ ~r"[\w\_\.]+"

      [set_cookie] = get_resp_header(conn, "set-cookie")
      assert set_cookie == "foo=#{value}; path=/; HttpOnly"

      # Recycling can handle signed cookies and they can be verified on demand
      new_conn = secret_conn() |> recycle_cookies(conn) |> fetch_cookies()
      assert new_conn.req_cookies["foo"] == value
      assert get_cookies(new_conn)["foo"] == value
      assert fetch_cookies(new_conn, signed: "foo").cookies["foo"] == {:signed, :cookie}

      # Recycling can handle signed cookies and they can be verified upfront
      new_conn = secret_conn() |> recycle_cookies(conn) |> fetch_cookies(signed: ~w(foo))
      assert new_conn.req_cookies["foo"] == value
      assert get_cookies(new_conn)["foo"] == {:signed, :cookie}
    end

    test "put_resp_cookie/4 with encrypt: true" do
      conn =
        secret_conn()
        |> fetch_cookies()
        |> put_resp_cookie("foo", {:encrypted, :cookie}, encrypt: true)
        |> send_resp(200, "OK")

      # The decrypted value is stored in the get_cookies(conn) and
      # the encrypted value in get_resp_cookies(conn)
      assert get_cookies(conn)["foo"] == {:encrypted, :cookie}
      value = get_resp_cookies(conn)["foo"][:value]
      assert value =~ ~r"[\w\_\.]+"

      [set_cookie] = get_resp_header(conn, "set-cookie")
      assert set_cookie == "foo=#{value}; path=/; HttpOnly"

      # Recycling can handle encrypted cookies and they can be decrypted on demand
      new_conn = secret_conn() |> recycle_cookies(conn) |> fetch_cookies()
      assert new_conn.req_cookies["foo"] == value
      assert get_cookies(new_conn)["foo"] == value
      assert fetch_cookies(new_conn, encrypted: "foo").cookies["foo"] == {:encrypted, :cookie}

      # Recycling can handle encrypted cookies and they can be decrypted upfront
      new_conn = secret_conn() |> recycle_cookies(conn) |> fetch_cookies(encrypted: ~w(foo))
      assert new_conn.req_cookies["foo"] == value
      assert get_cookies(new_conn)["foo"] == {:encrypted, :cookie}
    end

    test "put_resp_cookie/4 with sign: true and max_age: 0" do
      conn =
        secret_conn()
        |> fetch_cookies()
        |> put_resp_cookie("foo", {:signed, :cookie}, sign: true, max_age: 0)
        |> send_resp(200, "OK")

      assert get_cookies(conn)["foo"] == {:signed, :cookie}
      assert get_resp_cookies(conn)["foo"][:value] =~ ~r"[\w\_\.]+"

      new_conn = secret_conn() |> recycle_cookies(conn) |> fetch_cookies()
      assert new_conn.req_cookies["foo"] == get_resp_cookies(conn)["foo"][:value]
      assert get_cookies(new_conn)["foo"] == get_resp_cookies(conn)["foo"][:value]
      refute Map.has_key?(fetch_cookies(new_conn, signed: "foo").cookies, "foo")
    end

    test "put_resp_cookie/4 with sign: true and max_age: nil" do
      conn =
        secret_conn()
        |> fetch_cookies()
        |> put_resp_cookie("foo", {:signed, :cookie}, sign: true, max_age: nil)
        |> send_resp(200, "OK")

      new_conn = secret_conn() |> recycle_cookies(conn) |> fetch_cookies(signed: ~w(foo))
      assert Map.get(get_cookies(new_conn), "foo") == {:signed, :cookie}
    end

    test "put_resp_cookie/4 with encrypt: true and max_age: 0" do
      conn =
        secret_conn()
        |> fetch_cookies()
        |> put_resp_cookie("foo", {:encrypted, :cookie}, encrypt: true, max_age: 0)
        |> send_resp(200, "OK")

      assert get_cookies(conn)["foo"] == {:encrypted, :cookie}
      assert get_resp_cookies(conn)["foo"][:value] =~ ~r"[\w\_\.]+"

      new_conn = secret_conn() |> recycle_cookies(conn) |> fetch_cookies()
      assert new_conn.req_cookies["foo"] == get_resp_cookies(conn)["foo"][:value]
      assert get_cookies(new_conn)["foo"] == get_resp_cookies(conn)["foo"][:value]
      refute Map.has_key?(fetch_cookies(new_conn, encrypted: "foo").cookies, "foo")
    end

    test "put_req_cookie/4 with sign: true" do
      conn = secret_conn()
      assert get_req_header(conn, "cookie") == []

      conn = put_req_cookie(conn, "foo", "signed-bar", sign: true)
      assert [cookie] = get_req_header(conn, "cookie")
      assert cookie != "foo=signed-bar"
      assert cookie =~ ~r"foo=[\w\_\.]+"

      # indicates no options were set to the header, only the signed value
      refute cookie =~ ~r/;/
    end

    test "put_req_cookie/4 with encrypt: true" do
      conn = secret_conn()
      assert get_req_header(conn, "cookie") == []

      conn = put_req_cookie(conn, "foo", "encrypted-bar", encrypt: true)
      assert [cookie] = get_req_header(conn, "cookie")
      assert cookie != "foo=encrypted-bar"
      assert cookie =~ ~r"foo=[\w\_\.]+"

      # indicates no options were set to the header, only the encrypted value
      refute cookie =~ ~r/;/
    end
  end

  test "fetch_session/2 returns the same conn on subsequent calls" do
    opts = Plug.Session.init(store: ProcessStore, key: "foobar")
    conn = conn(:get, "/") |> Plug.Session.call(opts) |> fetch_session()

    assert fetch_session(conn) == conn
  end

  test "session not fetched" do
    conn = conn(:get, "/")

    assert_raise ArgumentError, "session not fetched, call fetch_session/2", fn ->
      get_session(conn, :foo)
    end

    assert_raise ArgumentError, "cannot fetch session without a configured session plug", fn ->
      fetch_session(conn)
    end

    opts = Plug.Session.init(store: ProcessStore, key: "foobar")
    conn = Plug.Session.call(conn, opts)

    assert_raise ArgumentError, "session not fetched, call fetch_session/2", fn ->
      get_session(conn, :foo)
    end

    # Pluggable
    conn = fetch_session(conn, [])
    get_session(conn, :foo)
  end

  test "get and put session" do
    opts = Plug.Session.init(store: ProcessStore, key: "foobar")
    conn = conn(:get, "/") |> Plug.Session.call(opts) |> fetch_session()

    conn = put_session(conn, "foo", :bar)
    conn = put_session(conn, :key, 42)
    conn = put_session(conn, "is_nil", nil)

    assert conn.private[:plug_session_info] == :write

    assert get_session(conn, :foo) == :bar
    assert get_session(conn, :key) == 42
    assert get_session(conn, :unknown) == nil
    assert get_session(conn, "foo") == :bar
    assert get_session(conn, "key") == 42
    assert get_session(conn, "unknown") == nil

    assert get_session(conn, "unknown", nil) == nil
    assert get_session(conn, "unknown", true) == true
    assert get_session(conn, :unknown, 42) == 42
    assert get_session(conn, "is_nil", 42) == nil

    conn = %{conn | state: :sent}

    assert_raise Plug.Conn.AlreadySentError, fn ->
      put_session(Process.get(:unused, conn), :key, 42)
    end

    conn = %{conn | state: :file}

    assert_raise Plug.Conn.AlreadySentError, fn ->
      put_session(Process.get(:unused, conn), :key, 42)
    end

    conn = %{conn | state: :chunked}

    assert_raise Plug.Conn.AlreadySentError, fn ->
      put_session(Process.get(:unused, conn), :key, 42)
    end
  end

  test "configure_session/2" do
    opts = Plug.Session.init(store: ProcessStore, key: "foobar")
    conn = conn(:get, "/") |> Plug.Session.call(opts) |> fetch_session()

    conn = configure_session(conn, drop: false, renew: false)
    assert conn.private[:plug_session_info] == nil

    conn = configure_session(conn, drop: true)
    assert conn.private[:plug_session_info] == :drop

    conn = configure_session(conn, renew: true)
    assert conn.private[:plug_session_info] == :renew

    conn = put_session(conn, "foo", "bar")
    assert conn.private[:plug_session_info] == :renew

    conn = %{conn | state: :sent}

    assert_raise Plug.Conn.AlreadySentError, fn ->
      configure_session(Process.get(:unused, conn), renew: true)
    end

    conn = %{conn | state: :file}

    assert_raise Plug.Conn.AlreadySentError, fn ->
      configure_session(Process.get(:unused, conn), renew: true)
    end

    conn = %{conn | state: :chunked}

    assert_raise Plug.Conn.AlreadySentError, fn ->
      configure_session(Process.get(:unused, conn), renew: true)
    end
  end

  test "configure_session/2 fails when there is no session" do
    conn = conn(:get, "/")

    assert_raise ArgumentError, fn ->
      configure_session(conn, drop: true)
    end
  end

  test "delete_session/2" do
    opts = Plug.Session.init(store: ProcessStore, key: "foobar")
    conn = conn(:get, "/") |> Plug.Session.call(opts) |> fetch_session()

    conn =
      conn
      |> put_session("foo", "bar")
      |> put_session("baz", "boom")
      |> delete_session("baz")

    assert get_session(conn, "foo") == "bar"
    assert get_session(conn, "baz") == nil

    conn = %{conn | state: :sent}

    assert_raise Plug.Conn.AlreadySentError, fn ->
      delete_session(Process.get(:unused, conn), "baz")
    end

    conn = %{conn | state: :file}

    assert_raise Plug.Conn.AlreadySentError, fn ->
      delete_session(Process.get(:unused, conn), "baz")
    end

    conn = %{conn | state: :chunked}

    assert_raise Plug.Conn.AlreadySentError, fn ->
      delete_session(Process.get(:unused, conn), "baz")
    end
  end

  test "get_http_protocol / put_http_protocol" do
    conn = conn(:get, "/")
    assert get_http_protocol(conn) == :"HTTP/1.1"
    conn = put_http_protocol(conn, :"HTTP/2")
    assert get_http_protocol(conn) == :"HTTP/2"
  end

  test "clear_session/1" do
    opts = Plug.Session.init(store: ProcessStore, key: "foobar")
    conn = conn(:get, "/") |> Plug.Session.call(opts) |> fetch_session()

    conn =
      conn
      |> put_session("foo", "bar")
      |> put_session("baz", "boom")
      |> clear_session

    assert get_session(conn, "foo") == nil
    assert get_session(conn, "baz") == nil
  end

  test "halt/1 updates halted to true" do
    conn = %Conn{}
    assert conn.halted == false
    conn = halt(conn)
    assert conn.halted == true
  end

  test "register_before_send/2 raises when a response has already been sent" do
    conn = send_resp(conn(:get, "/"), 200, "ok")

    assert_raise Plug.Conn.AlreadySentError, fn ->
      register_before_send(Process.get(:unused, conn), fn _ -> nil end)
    end
  end

  test "does not delegate to connections' adapter's chunk/2 when called with an empty chunk" do
    defmodule RaisesOnEmptyChunkAdapter do
      defdelegate send_chunked(state, status, headers), to: Plug.Adapters.Test.Conn

      def chunk(payload, chunk) do
        if IO.iodata_length(chunk) == 0 do
          flunk("empty chunk #{inspect(chunk)} was unexpectedly sent")
        else
          Plug.Adapters.Test.Conn.chunk(payload, chunk)
        end
      end
    end

    conn = %Conn{
      adapter: {RaisesOnEmptyChunkAdapter, %{chunks: "", owner: self()}},
      state: :unset
    }

    conn = Plug.Conn.send_chunked(conn, 200)

    assert {:ok, conn} == Plug.Conn.chunk(conn, "")
    assert {:ok, conn} == Plug.Conn.chunk(conn, [])
    assert {:ok, conn} == Plug.Conn.chunk(conn, [""])
    assert {:ok, conn} == Plug.Conn.chunk(conn, [[]])
    assert {:ok, conn} == Plug.Conn.chunk(conn, [["", ""]])
  end

  test "default adapter doesn't cause confusing errors for beginners" do
    assert_raise UndefinedFunctionError, ~r/Plug\.MissingAdapter\.send_resp\/4/, fn ->
      Conn.send_resp(%Plug.Conn{}, 200, "Hello World")
    end
  end

  test "dynamic access on unfetched fields" do
    assert_raise ArgumentError, ~r/cannot fetch key \"bar\"/, fn ->
      conn(:get, "/foo?bar=baz").query_params["bar"]
    end
  end
end
