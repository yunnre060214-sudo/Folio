"""Real DOM, layout, MathML and offline transport tests against the release HTML.
Development only: python -m pip install playwright; set FOLIO_CHROMIUM if necessary.
"""
from pathlib import Path
import os
from playwright.sync_api import sync_playwright
asset = Path(__file__).resolve().parents[2]/"Folio/Reader/Rich/FolioMarkup.html"
local_typeface = "folio-typeface://design/reading-serif.ttf"
assert "connect-src 'none'; font-src folio-typeface:;" in asset.read_text(encoding="utf-8")
with sync_playwright() as pw:
    browser = pw.chromium.launch(executable_path=os.environ.get("FOLIO_CHROMIUM","/usr/bin/chromium"), args=["--no-sandbox","--disable-gpu"])
    page = browser.new_page(viewport={"width":360,"height":470})
    page.add_init_script("window.events=[]; window.webkit={messageHandlers:{folio:{postMessage:e=>events.push(e)}}}")
    requests=[]
    page.on("request",lambda r: requests.append(r.url))
    page.goto(asset.as_uri())
    def load(text,prefix=""):
        page.evaluate("(o) => window.folio.load(o)",{"text":text,"prefix":prefix,"token":"test","style":{"left":"14px","right":"14px","size":"22px"}})
    source=r"""# 研究筆記 · α

> **双重强调**，和 *斜体*，及 ~~删除~~。
>
> > 嵌套引用

- [x] 核验
  - 子项

| 左栏 | 数值 |
| :--- | ---: |
| A\|B | 23 |

行内：$\frac{a_1}{\sqrt{b}}$；另一个 \(\sum_{i=1}^n i\)。

$$
\begin{pmatrix}a&b\\c&d\end{pmatrix}
$$

单反引号：§$a$§。双反引号：§§a § b§§。

§§§swift
# 不是标题
let price = "$x$"
§§§

普通 3 > 2、票价 $10 和 $20、变量 foo_bar 依旧存在。

[示例](https://example.com/a) ![远程未加载](https://example.com/img.png)

公式错误 $\UnknownFolioCommand{x}$。 👩🏽‍🚀末尾。""".replace("§",chr(96))
    load(source)
    assert page.locator("article h1").count()==1 and page.locator("blockquote blockquote").count()==1
    assert page.locator("strong").inner_text()=="双重强调"
    assert page.locator("li[data-task]").get_attribute("data-task")=="☑"
    assert page.locator("th").all_inner_texts()==["左栏","数值"] and page.locator("td").first.inner_text()=="A|B"
    assert page.locator("math mfrac").count()==1 and page.locator("math msqrt").count()==1
    assert page.locator("math mtable").count()==1 and page.locator("math").count()==3
    assert "# 不是标题" in page.locator("pre code").inner_text()
    assert page.get_by_text("$a$",exact=True).count()==1
    visible = page.locator("article").inner_text()
    assert "$10 和 $20" in visible and "foo_bar" in visible and r"\UnknownFolioCommand" in visible
    assert page.locator("img").count()==0 and page.locator("a").get_attribute("href")=="https://example.com/a"
    # Chromium has no WKURLSchemeHandler: the exact immutable font address may be
    # attempted by CSS but must not follow a remote URL or access another local file.
    assert requests[0] == asset.as_uri() and all(url == local_typeface for url in requests[1:]),requests
    page.evaluate("""() => {let t=document.querySelector('strong span').firstChild; let r=new Range();r.setStart(t,1);r.setEnd(t,3);getSelection().removeAllRanges();getSelection().addRange(r);document.dispatchEvent(new Event('selectionchange'))}""")
    selected=page.evaluate("events.filter(x=>x.kind==='selection'&&x.b>x.a).at(-1)")
    assert source.encode("utf-16-le")[selected["a"]*2:selected["b"]*2].decode("utf-16-le")=="重强"
    load(("第一行：👩🏽‍🚀正文重复，供重排与翻页。\n\n"*200)+"最后一行")
    before=page.evaluate("events.filter(e=>e.kind==='page').at(-1)")
    assert before["total"]>4
    page.evaluate("folio.step(1)")
    after=page.evaluate("events.filter(e=>e.kind==='page').at(-1)")
    assert after["page"]==2 and after["a"]>before["a"] and after["b"]>=after["a"]
    page.evaluate("folio.jump(0)");assert page.evaluate("events.filter(e=>e.kind==='page').at(-1).page")==1
    load("# fenced\n$x$\n"+chr(96)*3+"\n恢复正文",chr(96)*3+"\n")
    assert page.locator("h1,math").count()==0 and "$x$" in page.locator("pre code").inner_text()
    # A partial selection in a leaf containing escaped syntax still maps to the exact raw letters.
    escaped=r"ABC\*DEF &amp; G"
    load(escaped)
    page.evaluate("""() => {const n=[...document.querySelectorAll('[data-leaf]')].find(e=>e.textContent.includes('DEF')).firstChild;const p=n.textContent.indexOf('DEF'),r=new Range();r.setStart(n,p);r.setEnd(n,p+3);getSelection().removeAllRanges();getSelection().addRange(r);document.dispatchEvent(new Event('selectionchange'))}""")
    sel=page.evaluate("events.filter(e=>e.kind==='selection').at(-1)");assert escaped[sel["a"]:sel["b"]]=="DEF"
    load(r"票价 $10，另有 $20；公式 $5$、$2+3$ 和 $x$。")
    assert page.locator("math").count()==3 and "$10" in page.locator("article").inner_text()
    load(r"这是一个未结束的块。"+"\n$$\n"+r"\frac{1}{2}")
    assert page.locator("math").count()==0 and "$$" in page.locator("article").inner_text()
    load("~~~math\n"+r"\sqrt{x}"+"\n~~~")
    assert page.locator("math msqrt").count()==1
    png="iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO5YjRsAAAAASUVORK5CYII="
    load("![内嵌图片](data:image/png;base64,"+png+")")
    assert page.locator("img").count()==1 and page.locator("img").get_attribute("alt")=="内嵌图片"
    # The actual SE-height WebView (not the whole phone screen) should leave
    # room for both rows in an ordinary short section. Keep text size authored
    # by native preferences and leave every UTF-16 offset to the existing pager.
    short_sample = r"""# 等差数列求和

> 先观察首尾两项的和。

把前 **n 项** 正写、倒写，再将两行相加。每一列的和都相同。

$$
S_n = \frac{n(n+1)}{2}
$$

## 前四项

| 项数 | 1 | 2 | 3 | 4 |
| ---- | - | - | - | - |
| 和 | 1 | 3 | 6 | 10 |

[更多例题](https://example.org)

"""
    many_pages = short_sample + ("📖 后续内容仍正常编排，不能在分页边界丢掉文字。\n\n" * 130)
    for width, height in ((320, 450), (375, 520), (402, 725)):
        page.set_viewport_size({"width":width,"height":height})
        page.evaluate("(input)=>folio.load(input)", {"text":many_pages,"token":str(width),
                      "style":{"left":"22px","right":"22px","size":"19px","line":"1.783","para":"15px",
                               "paper":"#172322","ink":"#e1e1d6"}})
        stats=lambda:page.evaluate("events.filter(x=>x.kind==='page').at(-1)")
        first=stats()
        row=page.locator("tbody tr").first.bounding_box()
        assert row and row["y"] >= 0 and row["y"]+row["height"] <= height-2, (width,height,row)
        assert page.locator("table tr").count()==2 and page.locator("math mfrac").count()==1
        assert first["page"]==1 and first["total"]>2
        page.evaluate("folio.step(1)")
        second=stats()
        assert second["page"]==2 and first["a"] < second["a"] <= first["b"] < second["b"], (width,first,second)
        page.evaluate("folio.step(-1)")
        assert stats()["a"]==first["a"] and stats()["page"]==1
        target=page.evaluate("(s)=>s.lastIndexOf('仍正常编排')",many_pages)
        page.evaluate("(offset)=>folio.jump(offset)",target)
        jumped=stats()
        assert jumped["a"] <= target < jumped["b"], (width,target,jumped)
        page.evaluate("folio.style({size:'28px'}); folio.jump(0)")
        assert page.locator("article").evaluate("e=>getComputedStyle(e).fontSize")=="28px"
    print("short WebView verified: all specimen table rows, scroll paging and UTF-16 jump at three widths")
    def compact_load(text,width=375,height=524):
        page.set_viewport_size({"width":width,"height":height})
        page.evaluate("(input)=>folio.load(input)",{"text":text,"token":"tail",
          "style":{"size":"19px","line":"1.47","para":"15px","left":"25px","right":"25px"}})
        return page.evaluate("events.at(-1)")

    # Regression: a short source whose last link fits must not acquire a second
    # page from CSS margin or chrome alone. Still report a real chapter action.
    utf16=lambda text:len(text.encode("utf-16-le"))//2
    for width,height in ((375,524),(402,731)):
        one=compact_load(short_sample,width,height)
        last=page.locator("article a").last.bounding_box()
        assert last and last["y"]+last["height"] <= height, (width,height,last)
        assert one["page"]==one["total"]==1 and one["a"]==0 and one["b"]==utf16(short_sample), one
        page.evaluate("folio.step(1)")
        assert page.evaluate("events.at(-1)")=={"kind":"chapter","token":"tail","direction":1}
        page.evaluate("folio.step(-1)")
        assert page.evaluate("events.at(-1)")=={"kind":"chapter","token":"tail","direction":-1}

    for ending, selector in (("## 最末章节","h2"),
            ("| 名称 | 结果 |\n| --- | --- |\n| 完整 | 可见 |","table"),
            ("~~~swift\nlet end = \"完整末行\"\n~~~","pre")):
        text="起点含 Emoji 📚，其原始偏移不能被截尾改变。\n\n"+ending
        one=compact_load(text)
        last=page.locator("article "+selector).bounding_box()
        assert last and last["y"]+last["height"] <= 524
        assert one["total"]==1 and one["b"]==utf16(text), (selector,one)

    overflowing=short_sample+"\n\n"+("📚额外文字必须进入后续正文，不能假装全在首屏。"*12)
    first=compact_load(overflowing)
    assert first["total"]>1 and first["b"]<utf16(overflowing), first
    page.evaluate("folio.step(1)")
    following=page.evaluate("events.at(-1)")
    assert following["page"]==2 and first["a"]<following["a"]<=first["b"]<following["b"], (first,following)
    page.evaluate("folio.step(-1)")
    assert page.evaluate("events.at(-1).a")==0
    last_word=page.evaluate("(s)=>s.lastIndexOf('后续正文')",overflowing)
    page.evaluate("(offset)=>folio.jump(offset)",last_word)
    jumped=page.evaluate("events.at(-1)")
    assert jumped["a"]<=last_word<jumped["b"]==utf16(overflowing), jumped
    print("tail spacing verified: no empty last page, real overflow and UTF-16 navigation intact")
    # Safe link/image fallback. No remote subresource was fetched; the only optional image URL was local data.
    assert all(url in (asset.as_uri(), local_typeface) or url.startswith("data:image/") for url in requests)
    print("offline DOM verified: blocks, tables, math, code, literals, no external requests, source selection and paging")
    browser.close()

