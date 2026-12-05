# 水平翻页：实现与复测

## 改动

- 一次手势只在首次识别且页面就绪时立即平移；后续触摸合并，只用最近的一笔数据提交下一显示帧。用 `targetTimestamp` 计算不超过 6 pt、12 ms 的单次小预测，过时输入不做预测。同一个触点不重复预推、回拉。
- 缓存未准备好时停在完整画面，等所需页面全部挂载并完成布局后再驱动显示回调。静止拖动暂停回调，取消、页面销毁和落页结束释放显示链接。保留真实触摸速度、交互打断、单次一页落点和弹簧续接。
- 不在动画帧中改 TextKit 布局。只平移包含活文本的 UIKit 合成层；固定视口裁切，变换后的区间仍能命中真实文本，未改为失去选择能力的截图。合并相邻页准备过程的 SwiftUI 状态提交。
- 启动显示回调时给系统可变刷新率提示，保留已有 `CADisableMinimumFrameDurationOnPhone` 配置。低电量、温控、设备及系统渲染决定最终刷新率。减少动态效果时走既有无滑动分页路线。

## 复测

1. 在能跑 iOS 模拟器的 Mac 执行 `bash Scripts/build-ipa.sh --test-only`。回归覆盖快拖反向、落页进度、等齐页面后过渡、窗口坐标不遮断文字命中、书签拖动互斥等；模拟器适合功能回归，不用其数据宣称实体设备帧率。
2. 真机上用同一 iOS、同一编译方式、同一书/字体/布局设置分别安装改动前与改动后版本，至少选择一台 60 Hz 设备与一台 ProMotion 设备。关闭低电量模式后冷启动；再开启低电量模式复测。Instruments 录制 Animation Hitches（启用 Points of Interest、SwiftUI 和 Time Profiler），每个场景连续三次：准备好相邻页后的 20 次平均滑动和 20 次快速划动，取消拖动、反向接管、初次跨章、长章节跨章、图文 EPUB、加书签和长按选中。
3. 对照 `Horizontal Drag Recognized`、`Horizontal Drag First Submit`、`Horizontal Drag Released`、`Horizontal Page Settle`、`Page Settled`、`Readable Page Submitted` 事件。分别比较识别到首帧、松手到落页的 P50/P95，以及 hitch time ratio、最慢帧和峰值内存。若需要测手指到实际显示的毫秒数，用高速摄影补测，不把应用内记录当作屏幕光学反馈。渲染目标可参考 60 Hz 约 16.7 ms、120 Hz 约 8.3 ms 一帧，报告设备实际观测而非保证值。
4. 关闭滑动动画和启用减少动态效果也各过一遍；跨章、边缘反弹、推拉书签、系统打断、长按选中均应能恢复。当前云环境未提供物理 iPhone 或 Instruments，未测得实际帧率、延迟或卡顿改善比例。

## Apple 工程资料

- [Optimize for variable refresh rate displays, WWDC21](https://developer.apple.com/videos/play/wwdc2021/10147/) 与 [支持 ProMotion](https://developer.apple.com/documentation/quartzcore/optimizing-iphone-and-ipad-apps-to-support-promotion-displays)：可变帧时长及刷新率提示。
- [CADisplayLink](https://developer.apple.com/documentation/quartzcore/cadisplaylink) 与 [targetTimestamp](https://developer.apple.com/documentation/quartzcore/cadisplaylink/targettimestamp)：下一提交时间及不用时暂停回调。
- [Explore UI animation hitches and the render loop](https://developer.apple.com/videos/play/tech-talks/10855/) 与 [Understanding hitches](https://developer.apple.com/documentation/xcode/understanding-hitches-in-your-app)：区分 UI、提交和渲染成本。
- [Demystify SwiftUI performance, WWDC23](https://developer.apple.com/videos/play/wwdc2023/10160/) 与 [Optimize SwiftUI performance with Instruments, WWDC25](https://developer.apple.com/videos/play/wwdc2025/306/)：减少热路径上的频繁视图状态更新。
- [Responding to high-frequency input events in UIKit](https://developer.apple.com/documentation/uikit/getting-high-fidelity-input-with-coalesced-touches) 与 [UIView.transform](https://developer.apple.com/documentation/uikit/uiview/transform)：触点并包与变换坐标。
- [QA1812: Delivering touch events outside the bounds of a parent view](https://developer.apple.com/library/archive/qa/qa2013/qa1812.html)：跨父界限时必须明确处理触摸命中。
- [Eliminate animation hitches with XCTest, WWDC20](https://developer.apple.com/videos/play/wwdc2020/10077/)：测试与真机性能诊断。
