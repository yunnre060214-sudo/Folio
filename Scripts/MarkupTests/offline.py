"""Real DOM, layout, MathML and offline transport tests against the release HTML.
Development only: python -m pip install playwright; set FOLIO_CHROMIUM if necessary.
"""
from pathlib import Path
import os
from playwright.sync_api import sync_playwright
asset = Path(__file__).resolve().parents[2]/"Folio/Reader/Rich/FolioMarkup.html"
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
    assert requests==[asset.as_uri()],requests
    page.evaluate("""() => {let t=document.querySelector('strong span').firstChild; let r=new Range();r.setStart(t,1);r.setEnd(t,3);getSelection().removeAllRanges();getSelection().addRange(r)}""")
    page.wait_for_function("events.some(x=>x.kind==='selection'&&x.b>x.a)")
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
    print("offline DOM verified: blocks, tables, math, code, literals, no external requests, source selection and paging")
    browser.close()

