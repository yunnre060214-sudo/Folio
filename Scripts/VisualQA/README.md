# Folio 模拟器视觉验证

这套工具经过 XCTest 实际点按 Folio，以 PNG 保存模拟器屏幕。状态表记录当前 **32 个可用应用状态**，不是 78 张 Figma 画板清单；它不生成设计参考图，也不自动宣称通过视觉比对。

在有 Xcode、iOS Simulator、XcodeGen、Python 3 的 Mac 上：

```sh
python3 Scripts/VisualQA/capture.py --list-devices
python3 Scripts/VisualQA/capture.py \
  --device 'iPhone 17' --device 'iPhone 17 Pro Max' --appearance both \
  --output build/visual-qa-evidence
```

也可以用列表中的设备 UDID 来明确所选运行时；设置 `DEVELOPER_DIR` 可指定本次使用的 Xcode。脚本为每种尺寸和运行时新建空白模拟器，然后依次设置系统浅色、深色，固定状态栏时间为 9:41。它只关闭和移除自己创建的模拟器。真实手机和原有模拟器中的 Folio 不会被打开、导入或擦除。书籍、批注和导入原件仅由既有 DEBUG 测试夹具提供，每条流程使用独立会话。正常构建与 PR 回归不触发这套截图流程，测试只有在 `TEST_RUNNER_FOLIO_VISUAL_QA=1` 的专用运行中才执行。

每个机型和配色单独保存：

- `screenshots/*.png`：XCTest 录制的原始画面，未缩放、未重画。
- `index.json`：画面、测试标识、尺寸、SHA-256、设备和系统、提交版本。任一已登记快照缺失、重复或尺寸异常时，命令失败，不写通过索引。
- `Folio.xcresult` 和 `xcodebuild.log`：复核失败或定位动画/夹具问题的原始证据。
- `raw-attachments/`：`xcresulttool` 输出。只需分享 PNG/索引时可略去此目录。

接上 Figma 后，以实际节点清单为单独交接表，逐个注明真画板 ID、应用状态、窗口尺寸/主题、参考图和实际快照。一个节点若在多机型需要验证，可链接多张图。先判定书籍样本和状态栏等合理差异，再检查组件位置、间距、字体层级、对比度、圆角、交互和溢出缺失，修完重新截图。若新节点无对应状态，在 XCTest 中开真实页面并加入同名状态；截图目录中的 PNG 本身不证明 Figma 验收。未覆盖的异常、交互分支、动态字号和真实设备不得标记通过。

在不支持 iOS 模拟器的主机上，可以用 `python3 -B -m unittest discover -s Scripts/VisualQA -v` 检查索引脚本和截图清单；这不会运行 Swift 测试或产出应用截图。

Apple 参考：[Xcode 终端测试](https://developer.apple.com/documentation/xcode/running-tests-and-interpreting-results)、[XCTest 附件](https://developer.apple.com/documentation/xctest/adding-attachments-to-tests-activities-and-issues)、[Xcode 16.3 xcresulttool](https://developer.apple.com/documentation/xcode-release-notes/xcode-16_3-release-notes)、[测试进程环境变量](https://developer.apple.com/documentation/xcode/environment-variable-reference)。
