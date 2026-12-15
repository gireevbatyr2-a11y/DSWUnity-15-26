from tg_agent.formatting import chunks, to_html, to_telegram_chunks


def test_escapes_html():
    assert to_html("a < b & c > d") == "a &lt; b &amp; c &gt; d"


def test_code_fence_becomes_pre():
    out = to_html("run:\n```bash\nls -la\n```\n")
    assert "<pre>ls -la</pre>" in out


def test_fence_content_is_escaped():
    assert "<pre>x = a &lt;b&gt;</pre>" in to_html("```\nx = a <b>\n```")


def test_inline_and_bold():
    assert to_html("`ls` and **now**") == "<code>ls</code> and <b>now</b>"


def test_heading_becomes_bold():
    assert to_html("## Title") == "<b>Title</b>"


def test_chunks_respect_limit():
    text = "\n".join(f"line {i} " + "x" * 50 for i in range(200))
    pieces = chunks(text, limit=1000)
    assert pieces
    assert all(len(p) <= 1000 for p in pieces)
    assert "".join(pieces).count("line ") == 200


def test_chunks_hard_split_long_line():
    pieces = chunks("y" * 2500, limit=1000)
    assert [len(p) for p in pieces] == [1000, 1000, 500]


def test_empty_text_gives_no_chunks():
    assert chunks("") == []
    assert to_telegram_chunks("") == []
