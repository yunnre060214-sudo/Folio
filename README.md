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
- 点正文中间显示工具栏。「目录」「搜索」「排版」「书签」「进度」均可直接打开；书签页也收录划线和笔记。点左上角「书架」返回。左右滑动或轻点正文两侧可翻页。
- 点「排版」会在屏幕下方打开小面板，调整时可看见上方的当前书页实时重排。「文字」含字号、字体、系统粗体和字距；「段落」含行距、段距、缩进、对齐和收起段间单空行；「页边距」可分别调四边留白。点「完成」回到工具栏，点上方正文直接继续读。
- 排版面板顶部会标明「通用排版」或「仅本书」。先选「仅为本书调整」，以后的修改就不会影响其他书。改回通用排版时需要确认舍弃本书排版；恢复出厂值只影响所选范围。书架上的「阅读设置 → 通用排版」可编辑同一套通用参数。
- 全文搜索按章节分组，可继续加载结果，打开命中项后会在正文中高亮。跳转到另一页后，点正文底部「返回正在读」可回到第一次跳转前的位置，点 × 可关闭入口。
- 在正文向下拖动，出现「松手添加书签」后松手，即可为本页加书签。
- 长按正文选字后可复制、划线或写笔记。要复制多页文字，点「跨页选择」，翻页后长按另一端，再点「复制所选文字」。TXT 和 Markdown 也可以从选择处拆分章节，在目录中改标题或合并。
- 右上角「阅读偏好」只管翻页行为和颜色，对所有书生效。正文可跟随界面、使用白纸或切到纯黑夜间模式；界面可独立跟随系统或固定浅色、深色。
- 字体默认使用 iPhone 系统字体。在「排版 → 文字 → 字体」可导入 TTF 或 OTF，有已导入字体时也可从这里管理。删除后，使用该字体的书籍会切回系统字体。

## 发版

修改 `VERSION` 和 `RELEASE_NOTES.md` 后提交到 `main`。GitHub Actions 会运行 iPhone 模拟器测试、构建并检查 arm64 IPA，再发布 Release 和固定地址的 SideStore 更新源。

如需在 macOS 上构建，安装并打开过 Xcode 后，在项目根目录执行 `bash Scripts/build-ipa.sh --test`。构建产物位于 `dist/`，IPA 由 SideStore 完成安装签名。

## 参考

- [KRead](https://github.com/Mac-XK/KRead) 的本地小说、章节与字体功能组织。
- [Readium Swift Toolkit](https://github.com/readium/swift-toolkit) 的位置与导航设计。
- [vreader](https://github.com/lllyys/vreader) 的 TextKit 文字偏移及电子书分格式导入思路。
- [Readest](https://github.com/readest/readest) 的阅读设置和内容位置策略。
