# Folio 模拟器视觉验证

工具用 XCTest 打开 Folio 并保存 iOS 模拟器的原始 PNG。`--suite figma` 对应 3.0 的 78 个设计画板；默认 `--suite legacy` 另保留 32 个基线状态。它不生成参考图，也不自动宣称视觉验收通过。

视觉验证工作流在 iPhone 17、优先 SE/mini 的紧凑设备及 iPhone 17 Pro Max 上分别采集浅、深两轮，各 78 张。每种尺寸分 4 个任务并行执行，任何一个状态失败都会使工作流失败。

在有 Xcode、iOS Simulator、XcodeGen、Python 3 的 Mac 上：

```sh
python3 -B Scripts/design_fonts.py
python3 Scripts/VisualQA/capture.py --list-devices
python3 Scripts/VisualQA/capture.py \
  --device 'iPhone 17' --device 'iPhone 17 Pro Max' --appearance both \
  --output build/visual-qa-evidence
```

也可以用列表中的设备 UDID 来明确所选运行时；设置 `DEVELOPER_DIR` 可指定本次使用的 Xcode。脚本为每种尺寸和运行时新建空白模拟器，然后依次设置系统浅色、深色，固定状态栏时间为 9:41。它只关闭和移除自己创建的模拟器。真实手机和原有模拟器中的 Folio 不会被打开、导入或擦除。书籍、批注和导入原件仅由既有 DEBUG 测试夹具提供，每条流程使用独立会话。正常构建与 PR 回归不触发这套截图流程，截图只在专用运行中执行，由脚本分别设置 `TEST_RUNNER_FOLIO_VISUAL_REVIEW=1`（设计画板）或 `TEST_RUNNER_FOLIO_VISUAL_QA=1`（旧版基线）。

每个机型和配色单独保存：

- `screenshots/*.png`：XCTest 录制的原始画面，未缩放、未重画。
- `index.json`：画面、测试标识、尺寸、SHA-256、设备和系统、提交版本。任一已登记快照缺失、重复或尺寸异常时，命令失败，不写通过索引。
- `Folio.xcresult` 和 `xcodebuild.log`：复核失败或定位动画/夹具问题的原始证据。
- `raw-attachments/`：`xcresulttool` 输出。只需分享 PNG/索引时可略去此目录。

设计节点和参考 PDF 页码见 `boards.json`，本地设计原稿不要上传至公开仓库或工作流。一个节点若在多机型需要验证，可链接多张图。先判定书籍样本和状态栏等合理差异，再检查组件位置、间距、字体层级、对比度、圆角、交互和溢出缺失，修完重新截图。若新节点无对应状态，在 XCTest 中开真实页面并加入同名状态；截图目录中的 PNG 本身不证明 Figma 验收。未覆盖的异常、交互分支、动态字号和真实设备不得标记通过。

在不支持 iOS 模拟器的主机上，可以用 `python3 -B -m unittest discover -s Scripts/VisualQA -v` 检查索引脚本和截图清单；这不会运行 Swift 测试或产出应用截图。

Apple 参考：[Xcode 终端测试](https://developer.apple.com/documentation/xcode/running-tests-and-interpreting-results)、[XCTest 附件](https://developer.apple.com/documentation/xctest/adding-attachments-to-tests-activities-and-issues)、[Xcode 16.3 xcresulttool](https://developer.apple.com/documentation/xcode-release-notes/xcode-16_3-release-notes)、[测试进程环境变量](https://developer.apple.com/documentation/xcode/environment-variable-reference)。

## 3.0：按 Figma 画板对照

`boards.json` 记录原始设计的 78 张画板、Figma 节点 ID、PDF 页码和设计主题。每个独立 XCTest 使用隔离书架打开实际页面，核对控件或状态后拍照。C5 使用真实导入及跳过按钮；失败、延迟和确认等用测试输入触发实际业务页面。正式 Release 不编译样本书籍、程序化封面或测试启动路径，也不包含商业样本字体。

```sh
# 将 1/4 切换为 2/4、3/4、4/4，可在 CI 并行采集。
python3 Scripts/VisualQA/capture.py --suite figma --shard 1/4 \
  --device 'iPhone 17' --appearance light --output build/folio-v3-evidence-1
# 修复特定页后单独重跑：
python3 Scripts/VisualQA/capture.py --suite figma --board A1 --board H6 \
  --device 'iPhone 17' --appearance light --output build/folio-v3-retest
```

iPhone 17 为设计画板的 402×874 pt。A6、H6 固定深色；单项索引中的 `effective_appearance` 记录实际主题，其他画板按系统外观设置。旧版 baseline 仍可通过默认模式采集。分片失败时脚本尽量保留同批已截图状态，并继续检查另一种外观，最终退出非零并明确列出缺失状态。

本地安装 Pillow 后可制作私有并排对照及缺失清单。HTML 链接本地原稿和模拟器截图，不复制、不上传图片。主题或宽高比不同只并排查看，不给出像素差。平均 RGB 差异仅供定位，不能替代逐页验收。

```sh
python3 Scripts/VisualQA/compare.py --evidence build/folio-shard-downloads \
  --references /path/to/private/figma-reference-pngs \
  --output build/folio-v3-comparison --require-complete
```


### 小屏和覆盖升级

若当前已安装的设备中没有小屏机型，可将 `--prefer-compact` 与 `--device 'iPhone 17e'` 配合使用。脚本从相同 iOS 运行时中选一个支持的 SE 或 mini 硬件型号；都不可用时保留 iPhone 17e。实际型号、系统和原始截图尺寸以索引为准，不把缩放过的图片当作另一台设备。

`upgrade.py` 只会在 GitHub 托管的 macOS 工作机上运行。它构建固定提交的旧版和候选版本，在一次性私有模拟器设备集中由 2.9 生成含批注和已导入字体的隔离书架，以普通方式启动旧应用，再用相同包标识的 Release 模拟器应用原位安装，连续两次正常冷启动。允许系统更新数据容器的 UUID，但会在新版启动前及两次启动后验证独立连续性标记和 5 份旧数据逐字节相同，另用本机 Vision 检查旧版、新版三次正常启动时的真实书名；不读取开发者原有模拟器或用户书架。2.9 原件、非零进度、自定义逐书排版等更多兼容用例由 `FolioV29CompatibilityTests` 和 `FolioV3DesignCompatibilityTests` 覆盖。
