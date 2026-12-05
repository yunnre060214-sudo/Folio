# Folio

Folio 是 iPhone 本地小说阅读器，支持 iOS 17 及以上版本。

## 安装与更新

1. 在 [GitHub Releases](https://github.com/yunnre060214-sudo/Folio/releases/latest) 下载 `Folio-版本号.ipa`。也可以在 SideStore 的来源页面添加下面的固定地址，然后从来源安装。
2. 后续在 SideStore 的「我的 App」更新。安装和更新请始终使用同一签名帐号和方式，直接覆盖旧版本，以保留书架和批注。定期刷新签名与发布新版是两件事。

```text
https://github.com/yunnre060214-sudo/Folio/releases/latest/download/Folio-Source.json
```

## 阅读

- 可在 Folio 的书架中批量选取 TXT、EPUB、Markdown 或 ZIP，也可以在「文件」中打开。导入前可以预览正文和目录，批量导入后可从汇总重试可重试的失败项。TXT 和 Markdown 支持自动检测编码或手动选择 UTF-8、UTF-16、GB18030／GBK、Big5。长按书籍可导出已保存的原文件。
- TXT 可选章节识别规则和常见广告行过滤。在阅读目录的「目录管理」中可重新识别 TXT 目录或批量改名。EPUB 支持无 DRM 的流式正文、目录、封面与图注文字。正文以 Folio 的排版显示。
- 从书架打开书籍时，阅读页从右侧滑入，返回时向右退出。阅读时左右滑动或点左右侧翻页，点中间显示工具栏。点「大小」打开底部排版面板，点「更多」可展开。调整字号等参数时可以实时预览，也可通过「仅本书」保存独立排版。
- 字距支持 −1～5 pt，段距支持 0～32 pt。若小说每段之间自带一个空行，可在「大小 → 更多」开启「收起段间单空行」。
- 底部「导航」可打开目录、书签与笔记、阅读进度。全文搜索按章节分组，可继续加载结果，打开命中项后会在正文中高亮。跳转到另一页后，点正文底部「返回正在读」可回到第一次跳转前的位置，点 × 可关闭入口。
- 在正文向下拖动，出现「松手添加书签」后松手，即可为本页加书签。
- 长按正文选字后可复制、划线或写笔记。要复制多页文字，点「跨页选择」，翻页后长按另一端，再点「复制所选文字」。TXT 和 Markdown 也可以从选择处拆分章节，在目录中改标题或合并。
- 「阅读设置 → 外观」可分别设置界面颜色和正文颜色。界面可跟随 iPhone 系统或固定浅色、深色。正文可跟随界面，也可独立使用白纸或纯黑夜间模式。阅读时可从「大小 → 正文颜色」切换。
- 阅读字体默认使用 iPhone 系统字体。在「大小 → 字体」可导入 TTF 或 OTF，也可进入「管理已导入字体」删除本地字体。删除后，使用该字体的书籍会切回系统默认字体。

## 发版

修改 `VERSION` 和 `RELEASE_NOTES.md` 后提交到 `main`。GitHub Actions 会运行 iPhone 模拟器测试、构建并检查 arm64 IPA，再发布 Release 和固定地址的 SideStore 更新源。

如需在 macOS 上构建，安装并打开过 Xcode 后，在项目根目录执行 `bash Scripts/build-ipa.sh --test`。构建产物位于 `dist/`，IPA 由 SideStore 完成安装签名。

## 参考

- [KRead](https://github.com/Mac-XK/KRead) 的本地小说、章节与字体功能组织。
- [Readium Swift Toolkit](https://github.com/readium/swift-toolkit) 的位置与导航设计。
- [vreader](https://github.com/lllyys/vreader) 的 TextKit 文字偏移及电子书分格式导入思路。
- [Readest](https://github.com/readest/readest) 的阅读设置和内容位置策略。
