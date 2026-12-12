# CameraMediaSort

Windows 相机照片、视频与 RAW 文件整理脚本，使用 PowerShell、Windows Shell 元数据和可选的 robocopy，无需 Python。

当前为早期测试版。文件传输自动化测试已通过；真实设备的日期元数据兼容性仍需更多测试。

**Windows 10 / 11 便携版** · [下载 v0.2.0 与 SHA-256 校验文件](https://github.com/cjwn/CameraMediaSort/releases/tag/v0.2.0)

![CameraMediaSort 窗口正在按日期归档，显示文件进度和剩余时间](docs/screenshot.png)

详细用法见 [使用说明](使用说明.md)。

## 快速开始

解压便携版 ZIP，双击 `CameraMediaSort.exe` 打开窗口。使用源码时，可双击 `CameraMediaSort.bat`。选择 Source（源文件夹）和 Destination（目标文件夹），点击 Preview 预览，双击日期行可查看文件列表，再点击 Start 执行。默认 Move（移动），也可选 Copy（复制）。Subfolders 包含子文件夹，Robocopy staging 启用暂存模式。

窗口和 SD 卡任务栏图标显示当前阶段的预计剩余时间。普通模式可用 Stop 和 Resume 停止并继续最近一次任务，继续时会重新扫描源目录并纳入新拍的素材。

窗口显示扫描数量、日期分析进度、元数据读取次数和运行时间，传输时显示已完成文件数、容量、平均速度。日期摘要分列显示计划数量和已完成数量。普通传输在每个文件完成后更新进度，大文件传输中可能暂时停住。移动任务启动前会要求确认。

每次运行的日志永久保存于 `%LOCALAPPDATA%\CameraMediaSort\Logs\日期时间-唯一编号`，点 Open logs 可打开本次目录。`run.json` 记录源、目标和选项；`details.log` 是 UTF-8 可读日志；`events.jsonl` 逐条记录传输开始、成功、失败、完整路径和大小；`status.json` 保存最终状态。主脚本命令行运行也默认保存审计日志，可用 `-AuditFile` 指定路径（父目录需存在）。日志包含本地路径和文件名，分享前请检查隐私。

完成摘要会显示被跳过的文件数量。移动只处理支持的扩展名，原文件夹结构和不支持的伴随文件会留下。同分区移动通常只改目录记录，界面显示的 MB/s 是已处理文件容量除以耗时，不代表真实磁盘吞吐。成功日志核对目标文件存在与大小，移动还核对原路径不再存在；不会对真实素材额外计算内容哈希。

点击 Stop 请求停止：普通模式完成当前文件后停止，不会回滚已经完成的传输。robocopy 暂存阶段会中断当前任务，当前文件可能尚未复制完整；保留暂存目录，恢复前检查源目录、暂存目录和日期目录。窗口仍需等待后台任务退出才能关闭。

把源文件夹拖到 `Drop-SortMediaByDate.bat`，选择目标位置，检查预览后操作：

| 输入 | 操作 |
| --- | --- |
| 回车 / M | 移动（默认，会移走源文件） |
| C | 复制 |
| R | robocopy 暂存后移动归档 |
| RC | robocopy 复制到暂存区后归档，保留源文件 |
| 其他 | 取消 |

也可以在 PowerShell 中运行：

```powershell
# 先预览
.\Sort-MediaByDate.ps1 -Source "E:\DCIM" -Destination "D:\Media" -Recurse -Preview

# 复制；省略 -Mode Copy 时默认移动
.\Sort-MediaByDate.ps1 -Source "E:\DCIM" -Destination "D:\Media" -Recurse -Mode Copy
```

输出目录默认形如 `2026-05-01`，精度到天。日期整理工具遇到重名会追加 `(1)` 等后缀，不进行内容去重。

## 运行环境与限制

- 面向 Windows 桌面环境，BAT 调用 Windows PowerShell；其他操作系统不支持 Shell COM 日期读取。
- 日期探测使用明确属性。照片和 RAW 读取 `System.Photo.DateTaken`，视频读取 `System.Media.DateEncoded`。经过剪辑导出的视频可能记录的是编码日期。
- 照片日期保留相机记录的时间；视频媒体日期按 UTC 转为电脑本地时区。详见微软的 [照片日期定义](https://learn.microsoft.com/en-us/windows/win32/properties/props-system-photo-datetaken) 和 [视频媒体日期定义](https://learn.microsoft.com/en-us/windows/win32/properties/props-system-media-dateencoded)。设备写错时区时仍需人工核查。
- 元数据缺失默认归入 `Unknown-Date`，不会静默用文件创建或修改日期代替。勾选 `Use modified time if date missing` 或传入 `-MissingDatePolicy LastWriteTime` 可明确启用修改时间兜底。日志逐文件记录 `DateSource`、原始日期和最终分类。
- 默认启用 `Fast date inference`，在同目录、同前缀、同编号位数、同扩展名的连续段中用首尾日期和二分探测分类。探测遇到缺失元数据或修改时间兜底时，相关段逐个读取。混杂素材可取消勾选或传入 `-FastDateInference:$false` 逐文件读取。
- JPG、RAW 和视频不会跨扩展名共享推断日期；XML 被纳入处理，但没有独立的伴随文件配对算法，缺失日期默认归入 `Unknown-Date`。
- 预览可能创建空目标目录；普通传输的进度按文件完成后更新，不显示单个大文件内部百分比。
- robocopy 模式不保证比普通模式快；失败或中断时可能留下暂存文件。移动模式部分文件可能已离开源目录，应检查源、暂存和日期目录后恢复。不要直接删除尚有文件的暂存目录。
- 重复扫描已整理目录可能产生重复副本。建议源和目标使用分开的目录。
- `Copy-MediaRange.ps1` 是较早的独立工具，支持格式、默认复制和重名行为与日期整理工具不同，不能套用日期整理工具的重名保护规则。

## 隐私与公开代码

整理脚本没有上传媒体或联网逻辑，公开脚本本身不会公开本地照片。发布仓库时只纳入源代码和文档，排除真实素材、日志、凭据与临时目录。

## 本地测试

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Smoke-Test.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Progress-Test.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Date-Test.ps1
```

测试在系统临时目录生成独立素材，覆盖预览、复制、重名、移动、robocopy 复制与移动，并核对 SHA-256、完成进度及目录数量。测试含生成的有效 JPEG 和模拟 RAW/视频字节，后两者只验证文件筛选和传输，不验证真实 RAW/视频元数据识别。测试日志和素材会保留在输出的临时目录中。
