defmodule Plug.HTMLTest do
  use ExUnit.Case, async: true
  doctest Plug.HTML

  import Plug.HTML, only: [html_escape: 1]

  test "escapes HTML" do
    assert html_escape("") == ""
    assert html_escape("<script>") == "&lt;script&gt;"
    assert html_escape("html&company") == "html&amp;company"
    assert html_escape("\"quoted\"") == "&quot;quoted&quot;"
    assert html_escape("html's test") == "html&#39;s test"
    assert html_escape("<>\"'&") == "&lt;&gt;&quot;&#39;&amp;"
    assert html_escape("a<") == "a&lt;"
    assert html_escape("<a") == "&lt;a"
  end

  test "escapes HTML to iodata" do
    assert Plug.HTML.html_escape_to_iodata("") == []
    assert Plug.HTML.html_escape_to_iodata("clean text 1234567890") == "clean text 1234567890"
    assert iodata_escape("<script>") == "&lt;script&gt;"
    assert iodata_escape("html&company") == "html&amp;company"
    assert iodata_escape("\"quoted\"") == "&quot;quoted&quot;"
    assert iodata_escape("html's test") == "html&#39;s test"
    assert iodata_escape("<>\"'&") == "&lt;&gt;&quot;&#39;&amp;"
    assert iodata_escape("a<") == "a&lt;"
    assert iodata_escape("<a") == "&lt;a"
  end

  test "escapes HTML with non-ASCII bytes and at various offsets" do
    base = "abcdefghijklmnop"

    for pos <- 0..15 do
      prefix = binary_part(base, 0, pos)
      suffix = binary_part(base, pos + 1, 15 - pos)

      for {char, escaped} <- [
            {"<", "&lt;"},
            {">", "&gt;"},
            {"&", "&amp;"},
            {"\"", "&quot;"},
            {"'", "&#39;"}
          ] do
        input = prefix <> char <> suffix
        expected = prefix <> escaped <> suffix
        assert html_escape(input) == expected
        assert iodata_escape(input) == expected
      end

      for clean <- [<<0>>, "!", "#", "%", "(", ";", "=", "?", <<127>>, <<128>>, <<255>>, "é", "🚀"] do
        input = prefix <> clean <> suffix
        assert html_escape(input) == input
        assert Plug.HTML.html_escape_to_iodata(input) == input
      end
    end

    utf8_dirty = "Héllo wörld 01234567890123456789 <b>ok</b>"
    utf8_expected = "Héllo wörld 01234567890123456789 &lt;b&gt;ok&lt;/b&gt;"
    assert html_escape(utf8_dirty) == utf8_expected
    assert iodata_escape(utf8_dirty) == utf8_expected
  end

  defp iodata_escape(data) do
    data |> Plug.HTML.html_escape_to_iodata() |> IO.iodata_to_binary()
  end
end
