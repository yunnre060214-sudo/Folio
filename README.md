# Folio

Folio 是 iPhone 本地小说阅读器，支持 iOS 17 及以上版本。

## 安装与更新

1. 在 [GitHub Releases](https://github.com/yunnre060214-sudo/Folio/releases/latest) 下载 `Folio-版本号.ipa`。也可以在 SideStore 的来源页面添加下面的固定地址，然后从来源安装。
2. 后续在 SideStore 的「我的 App」更新。安装和更新请始终使用同一签名帐号和方式，直接覆盖旧版本，以保留书架和批注。定期刷新签名与发布新版是两件事。

```text
https://github.com/yunnre060214-sudo/Folio/releases/latest/download/Folio-Source.json
```

## 阅读

- 文件可从「文件」中批量选取。TXT 支持 UTF-8、UTF-16、GB18030、Big5，Markdown 适合以文字为主的小说，EPUB 支持无 DRM 的流式正文与章节目录。EPUB 的插图和原书样式暂不渲染。
- 阅读时左右滑动或点左右侧翻页，点中间显示工具栏。点「A」展开排版面板，正文会实时重排。可通过「仅本书」为当前书籍保存独立排版。
- 长按正文选字后可划线或写笔记。TXT 和 Markdown 也可以从选择处拆分章节，在目录中改标题或合并。
- 在「A → 字体 → 导入字体文件」选择仓耳玄三粗体 TTF 或 OTF，即可在 Folio 内使用。安装包采用系统宋体作为初始字体。

## 发版

修改 `VERSION` 和 `RELEASE_NOTES.md` 后提交到 `main`。GitHub Actions 会运行 iPhone 模拟器测试、构建并检查 arm64 IPA，再发布 Release 和固定地址的 SideStore 更新源。

如需在 macOS 上构建，安装并打开过 Xcode 后，在项目根目录执行 `bash Scripts/build-ipa.sh --test`。构建产物位于 `dist/`，IPA 由 SideStore 完成安装签名。

## 参考

- [KRead](https://github.com/Mac-XK/KRead) 的本地小说、章节与字体功能组织。
- [Readium Swift Toolkit](https://github.com/readium/swift-toolkit) 的位置与导航设计。
- [vreader](https://github.com/lllyys/vreader) 的 TextKit 文字偏移及电子书分格式导入思路。
- [Readest](https://github.com/readest/readest) 的阅读设置和内容位置策略。
