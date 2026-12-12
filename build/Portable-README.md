# CameraMediaSort 0.2.0

Windows 10 / 11 便携测试版。将 ZIP 解压到普通文件夹，再双击 `CameraMediaSort.exe`。程序使用系统自带的 Windows PowerShell 和 .NET Framework，EXE 内含运行脚本。此版本未签名。

1. 在 Source 选择相机卡或素材目录，在 Destination 选择归档目录。启动时会尝试选用盘符靠后的 `DCIM`。
2. 点 Preview 查看归档日期和数量，双击日期行查看文件列表。
3. 默认是 Move（移动）。首次整理重要素材可选 Copy（复制），确认后点 Start。

照片、视频和 RAW 按日期归档，支持 Olympus `.ORI`。默认用连续编号加速分组。混杂素材可取消 Fast date inference，逐个读取日期。缺失日期默认归入 `Unknown-Date`。

同名文件会比大小和 SHA-256。内容相同时保留目标，移动模式会删除源副本。内容不同则添加编号后缀。

普通模式可用 Stop 和 Resume 按完整文件恢复最近的任务。恢复时使用原盘符和源路径，会重新扫描新拍的素材。Robocopy 暂存模式需单独恢复。任务栏剩余时间为当前阶段估算。Open logs 可打开本机运行日志。

可在 PowerShell 用 `Get-FileHash .\CameraMediaSort.exe -Algorithm SHA256` 核对包内 `SHA256SUMS.txt` 中的值。ZIP 本身的校验值随 ZIP 单独提供。
