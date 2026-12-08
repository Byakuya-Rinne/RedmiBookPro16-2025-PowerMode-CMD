# 小米笔记本 MIFS 协议探索笔记

> 探索日期：2026-09-11
> 机型：Redmi Book Pro 16 2025（Intel Core Ultra 5 225H，16 寸 2560×1600）
> 系统：Windows 10 企业版，小米电脑管家 5.1.0.174

## 一、成果概述

实现了**完全不启动小米电脑管家**（GUI 与后台服务均不需要）直接控制：

1. **性能模式切换**（插电：狂暴/智能/静谧；离电：极速/智能/省电）
2. **养护充电**（充电上限：100%/80%/70%/60%/50%/40%）

附带：禁止小米电脑管家联网（防火墙 68 条出站+入站规则）。

## 二、小米电脑管家架构发现

安装目录：`C:\Program Files\MI\XiaomiPCManager\5.1.0.174\`

| 组件 | 身份 | 说明 |
|---|---|---|
| `XiaomiPcManager.exe` | GUI 主进程 | 由 `HKLM\...\Run` 的 `Launch.exe --AutoRun=1` 自启；**右下角弹窗（"驱动检测完成"推广窗）的制造者**；WebView2 渲染界面 |
| MiService / MiDeviceService / WMIRegistrationService / micont_service / MAFSvr / DistributedService / dist_service | 后台服务（独立自启） | 互联、设备控制等；性能模式的执行层在其中 |
| `XiaomiEcIo.sys` | EC 内核驱动 | 嵌入式控制器通道 |
| `MiScenarioRecognition.exe` | 场景识别 | 根据使用场景自动调度性能 |

关键结论：
- **性能模式状态存在 EC（固件）层**，与管家程序完全解耦：切换后即使退出管家、杀掉全部进程，模式依然保持；仅**拔电源或重启**会退出狂暴（降为极速）。
- GUI 只是控制面；管家界面能实时同步显示外部切换的模式。
- 管家设置页**没有**弹窗/通知开关（5.1.0.174 版）。

## 三、MIFS WMI 协议（核心成果）

笔记本固件（ODM Bitland，实例 `ACPI\PNP0C14\MIFS_0`）在 `root\wmi` 暴露：

- **类**：`MICommonInterface`（WMI 类名不区分大小写）
- **方法**：`MiInterface(InData: byte[32], OutData: byte[])` —— 调用需要**管理员权限**

### InData 字节布局（32 字节，仅前 8 字节有意义）

| 偏移 | 含义 |
|---|---|
| [0] | 0x00 保留 |
| [1] | **0xFA = 读（GET），0xFB = 写（SET）** |
| [2] | 0x00 保留 |
| [3] | 命令码 |
| [4] | 参数/子功能 |
| [5] | 0x00 保留 |
| [6] | 参数 2（等级代码） |
| [7..31] | 0x00 填充 |

### OutData 布局

| 字节 | 含义 |
|---|---|
| OUT[1] | 状态：**0x80 = 成功**，0xE0/0x00 = 不支持/拒绝 |
| OUT[3] | 命令码回显 |
| OUT[4] | 性能模式当前值（cmd 0x08） |
| OUT[6] | 充电等级代码（cmd 0x10） |

### 命令码

| cmd | 功能 | 备注 |
|---|---|---|
| **0x08** | 性能模式 | GET 读当前，SET 切换 |
| **0x10** | 充电保护组 | 子功能 [4]=0x02 为充电阈值 |
| 0x09 | GPU 模式 | 未实测 |
| 0x0D | 风扇转速 | 未实测 |
| 0x12 | 键盘背光 | 未实测 |

### 性能模式值（本机实测）

| 值 | 模式 | 状态 |
|---|---|---|
| 0x02 | 静谧 | 插电可选 |
| 0x03 | 极速 | **离电**最高档 |
| 0x04 | 狂暴（Full-speed） | **插电**专属，拔电自动降为 0x03 |
| 0x09 | 智能 | 插电/离电均可 |
| 0x0A | 省电 | 离电可选 |
| 0x01 | Balance | **本机被固件拒绝** |

### 充电等级代码（cmd 0x10，[4]=0x02，代码放 [6]）

| 代码 | 上限 | 2026-09-15 充放电实测（新鲜写入 + 回充观察） |
|---|---|---|
| 0 | 100%（养护关闭） | 有效 |
| 1 | 80% | **实锤：插电回充至表显 79% 准停（净功率归零）＝ 80% 档（电量表计差 1%）** |
| 4 | ~~80%~~ | **证伪：新鲜写入后仍从 78% 一路充过 81%，不是 80% 档，弃用** |
| 5 | 70% | 新鲜写入后 78% 即被拦截，与 70% 档一致 |
| 6 | 60% | 未做回充复核（沿用原表） |
| 7 | 50% | 未复核 |
| 8 | 40% | 未复核 |

码值空间探测：2、3、9、10 均被固件拒绝，有效码恰好为 {0,1,4,5,6,7,8}，档位数与原表一致，错的只是 4 的档位含义。

**写入序列**（2026-09-14 复核修正）：在两个有效等级码之间切换时，**直接写目标码即可生效**（实测 6→4 直写立即读回 4，无需清零）。"先清零再写码"并非必需，可作为异常时的保险动作保留（Set-ChargeLimit.ps1 仍保留该序列，无害）。

### PowerShell 调用示例

```powershell
# 读当前性能模式（需管理员）
$inst = Get-CimInstance -Namespace root\wmi -ClassName MICommonInterface |
    Where-Object { $_.Active } | Select-Object -First 1
$in = New-Object 'byte[]' 32; $in[1] = 0xFA; $in[3] = 0x08
$r = Invoke-CimMethod -InputObject $inst -MethodName MiInterface -Arguments @{ InData = $in }
$r.OutData[4]   # 4=狂暴 9=智能 2=静谧 3=极速 10=省电

# 切换到狂暴模式
$in = New-Object 'byte[]' 32; $in[1] = 0xFB; $in[3] = 0x08; $in[4] = 4
Invoke-CimMethod -InputObject $inst -MethodName MiInterface -Arguments @{ InData = $in }
```

## 四、其他探索线索（未走通/备查）

- `HQWmiCommonInterface.SetPerformanceMode(req:String)` —— 华勤 ODM 的另一套 WMI 接口，本机存在但 req 字符串格式未破解（发数字均返回"Success"但无实际效果）
- 管家 GUI → 后台服务的 IPC：命名管道 `\\.\pipe\E09DF953-5B84-4CB7-A23B-969218E24781`，命令词汇如 `kSetPerfMode`（在 `SvrCModuleClrWrapper.dll` 中，C++/CLI）
- 充电阈值命令序列与等级码参考了开源项目 [XiControl](https://github.com/Oksion/XiControl) 的逆向文档（该工具也支持小米本，`winget install Oksion.XiControl`）

## 五、交付物清单

**桌面：**
| 文件 | 功能 |
|---|---|
| `切换到狂暴模式.lnk` | 一键狂暴（插电） |
| `充电上限80%.lnk` | 一键 80% 养护 |
| `性能模式切换.cmd` | 菜单（1-6 选模式，显示当前值） |
| `养护充电设置.cmd` | 菜单（1-6 选上限，显示当前值） |
| `旧版菜单\` | 上一版菜单（不显示当前值），含说明 |
| 本文档 | 探索笔记 |

- `Set-PerfMode.ps1`（参数：Furious/Smart/Quiet/Turbo/Saver，自提权）
- `Get-PerfMode.ps1`（输出当前模式码）
- `Set-ChargeLimit.ps1`（参数：Off/P80/P70/P60/P50/P40，自提权，含清零保险序列，P80=码1；设置后同步守护目标码文件）
- `Get-ChargeLimit.ps1`（输出当前充电码）
- `ChargeGuard.ps1`（养护上限守护，计划任务 `PowerModeChargeGuard` 开机自启；插电/唤醒/心跳时重写上限）
- `charge-limit-code.txt`（守护目标码，当前 0=100%；**清理目录时勿删**）

**工作区：** `add-xiaomi-block-rules.ps1`（防火墙断网脚本，管家升级换版本目录后可重跑）

## 六、注意事项

1. **狂暴模式拔电源或重启后自动退出**（固件行为），届时重新双击快捷方式即可
2. 离电时固件不接受狂暴（0x04），离电最高档为极速（0x03）
3. 菜单/脚本与管家**可混用**，状态以固件为准；管家界面能实时同步
4. 协议在固件层，**管家升级不影响**；若更换机型需重新确认模式码
5. 若管家未来升级导致防火墙规则失效（新版本目录），重跑 `add-xiaomi-block-rules.ps1`
6. ~~充电阈值写入必须"先清零再写码"，间隔 ≥100ms~~ **已修正**：直写目标码即可生效，清零序列仅作保险保留；真正要警惕的是执行状态失忆（见第七节），守护任务 PowerModeChargeGuard 常驻兜底

## 七、2026-09-14/15 实测复核（"80% 不生效"排查，已解决）

- **根因**：固件会在【睡眠】和【电源切换（插拔电）】后**静默丢弃养护上限的执行状态**——WMI 寄存器读回不变（GET 有欺骗性，读回的只是"存储值"），但实际不再拦截充电。XiControl README 印证同一行为（"ChargeGuard: the firmware drops the limit after sleep and power-source changes"）。
- 实验证据：设码 4/码 1 后读回正常，直接插电回充会不停冲过上限（码 4：78→81+；失忆状态复现两轮）；守护新鲜写入码 1 后立即恢复拦截（78→79 准停）。
- **修复（已部署）**：`D:\Software\PowerMode\ChargeGuard.ps1` 守护进程 + 计划任务 `PowerModeChargeGuard`（开机自启，最高权限）：插电瞬间 / 睡眠唤醒 / 每 10 分钟心跳自动重写上限码；目标码存 `D:\Software\PowerMode\charge-limit-code.txt`，Set-ChargeLimit.ps1 每次设置时同步更新。
- **码表修正**：P80 改用**码 1**（原来的码 4 证伪非 80，弃用）；Set-ChargeLimit.ps1、Get-ChargeLimit.ps1、养护充电设置.cmd 已同步更新。
- **目录归并**（2026-09-15）：C:\Users\Admin\PerfMode 已删除，全部文件收编于 D:\Software\PowerMode 单一副本；两个菜单用 `%~dp0` 自定位引用，快捷方式已改指本目录。
- 其它实测：插电静置时 Win32_Battery 电量会缓慢上漂（估算松弛，伴随净功率 0，非真实充电）；**判断上限是否生效，唯一标准是充电瓦数是否归零**（HWiNFO / WMI DischargeRate），读回码值与电量百分比都不可靠。
- 排查产物 `_diag\` 已清理。

## 八、2026-09-15 事故记录：“改 100% 不生效”（已修复）

- **现象**：菜单设 100% 后电池仍停在 79% 不充电（插电、充电功率 0）。
- **根因**：目录归并清理时 `charge-limit-code.txt` 被误删，而 ChargeGuard 的 `Read-DesiredCode` 在文件缺失时**默认回落码 1（80%）**，于是每次心跳/插电/唤醒都把 80% 静默写回 EC，推翻用户设置。ChargeGuard.log 仅存的一行 `heartbeat re-arm readback=1` 即直接证据。
- **修复**：
  1. ChargeGuard.ps1：目标码文件缺失/损坏时回落 **0（不限充）** 并记 WARNING——守护宁可失守，不可越权替用户加限；
  2. 日志轮转 `Get-Content | Out-File` 同文件自截断隐患修复（先缓存后重写）；
  3. Set-ChargeLimit.ps1 写入后增加读回校验输出（readback=…）；
  4. 重建 charge-limit-code.txt=0 并重启守护任务（`schtasks /end` + `/run`），日志 `pre-arm, readback=0`，电池立即恢复充电。
- **教训**：`charge-limit-code.txt` 是守护的指令文件，勿删；如今即使被删，守护也只会回落 0 并在日志里告警，不会再强加 80%。

## 九、2026-10-09 性能模式自动切换（PerfAuto，已部署）

- **需求**：插电 → 狂暴(4)；拔电 → 智能(9)。
- **实现**：`PerfAuto.ps1` 守护 + 计划任务 `PowerModePerfAuto`（登录自启、最高权限）。与 ChargeGuard 完全独立（各自任务/日志），互不拖累。
- **设计**：4 秒轮询 `BatteryStatus.PowerOnline`，**只在供电状态变化时动作**（写目标码 + 200ms 后读回校验，失败 3 秒后重试一次）；两次插拔之间手动选的模式不被覆盖；睡眠期间的插拔靠"状态对比"天然捕捉；启动时按当前供电状态对齐一次（重启后固件会退出狂暴，正好补上）。拔电瞬间固件先自动降极速，约 6 秒后守护切到智能。
- **重要发现（ChargeGuard 隐性 bug，已修复）**：`New-ScheduledTaskSettingsSet` 默认 `DisallowStartIfOnBatteries/StopIfGoingOnBatteries = true`，ChargeGuard 任务中招——**一拔电守护就被计划任务杀掉，插回电也不复活**（日志证据：09-15 至 10-08 无一条 `AC plug event`，"插电瞬间重写养护上限"分支从未执行过；10-09 实测电池下任务状态 Ready）。`Setup-PerfAuto.ps1` 已把两个电池条件改 false 并重启任务，10-09 10:24 验证电池下 Running。
- **安装/修复入口**：双击 `安装性能自动切换.cmd`（自提权，幂等可重跑；同时注册 PerfAuto 任务并修复 ChargeGuard 电池条件）。
- **停用**：`Disable-ScheduledTask PowerModePerfAuto`（临时）或 `schtasks /delete /tn PowerModePerfAuto /f`（彻底删除）。
- **验证记录**：2026-10-09 10:24 离电状态启动，`init align: onAC=False, set 9(Smart), readback=9`——写路径端到端打通；插/拔转换与该路径同代码。

## 十、2026-10-10 零常驻事件版（MiEvent，已部署，守护版停用备用）

- **动机**：两个 PowerShell 守护常驻 85MB（工作集）+ 每守护 ~0.25% 单核轮询；实测后决定零常驻化。
- **架构**：`MiEvent.vbs`（短命 worker，wscript //B 无窗）+ 两个计划任务，常驻内存 **0**：
  | 任务 | 触发 | 动作 |
  |---|---|---|
  | `PowerModeEvent` | System 日志 Kernel-Power **105(插拔)/109(恢复)/507(退出待机)** 事件 + 登录 | `MiEvent.vbs full`：按当前供电切模式（AC=狂暴4/电池=智能9）+ AC 时补养护上限 |
  | `PowerModeHeartbeat` | 每 60 分钟（3650 天重复） | `MiEvent.vbs heartbeat`：仅 AC 时补养护上限；**故意不开 AllowStartIfOnBatteries**——离电滴答在拉进程前就被跳过，电池状态零 CPU |
- **本机事件源实测**（与通用资料不同，重要）：电源事件 105 在 **System 日志**（Kernel-Power/Operational 本机不存在）；**107 从不记录**（Modern Standby 机型用 109/507 代替，且 507 高频）。
- **脚本要点**：无状态幂等（每次触发重读 `BatteryStatus.PowerOnline` 按现状执行，睡眠中插拔/开机/唤醒统一收敛）；动作后 2 秒复查供电防 IgnoreNew 丢事件（最多 3 轮）；日志格式与守护版一致（PerfAuto.log / ChargeGuard.log，128KB→tail200 轮转）。
- **VBS/环境陷阱备忘**（排障半天的收获）：
  1. WSH 不认 UTF-8 BOM——`.vbs` 必须纯 ASCII（本文件英文注释）；
  2. `On Error Resume Next` 下 **If 条件本身出错会进入 Then 分支**，且 Err 残留会污染后续判断——逐语句 `Err.Clear` + 枚举循环内 `IsObject(x)` 守卫；
  3. root\wmi 的 `MICommonInterface` 非提权时**枚举阶段**才报拒绝访问（ExecQuery 本身不报错），非提权测试会看到 Empty 循环项；
  4. PowerShell 5.1 `New-ScheduledTaskTrigger -RepetitionDuration ([TimeSpan]::MaxValue)` 渲染为 P99999999D，**超出任务 XML schema 上限，注册静默失败**——用 `(New-TimeSpan -Days 3650)` 代替（10 年后重跑安装器续期）。
- **安装/自检**：双击 `安装零常驻版.cmd`（= `Setup-EventMode.ps1` 自提权；转录日志 `Setup-EventMode.log`）。安装器内置 `selftest`：切相邻档再切回留 readback 证据。2026-10-10 09:15/09:20 两轮 `selftest: set 10(Saver), readback=10` / `set 9(Smart), readback=9` 全通过。
- **任务状态（09:20）**：PowerModeEvent=Ready（09:20:20 已跑过一次启动对齐），PowerModeHeartbeat=Ready（首滴答 09:31:31，离电将被原生跳过）；PowerModePerfAuto / PowerModeChargeGuard 已停用（**未删除**）。
- **回滚**（回守护版）：~~`Enable-ScheduledTask PowerModePerfAuto,PowerModeChargeGuard`~~ **已于 2026-11-06 失效**——旧守护四件（PerfAuto.ps1 / ChargeGuard.ps1 / Setup-PerfAuto.ps1 / 安装性能自动切换.cmd）及其 Disabled 任务当日清理删除（事件版稳定运行近一月，回滚需求消失）。如极端情况下需要守护版，按本节+第九节规格重写即可（轮询 BatteryStatus 的 4 秒循环版本）。
- **已知限制**（与守护版持平）：InteractiveToken 任务在未登录/锁屏前不跑——登出期间养护上限不设防；电池状态下除插拔事件外零活动。
- **交付物**：`MiEvent.vbs`、`Setup-EventMode.ps1`、`安装零常驻版.cmd`、`Setup-EventMode.log`（安装转录）；守护版四件（PerfAuto.ps1 / ChargeGuard.ps1 / Setup-PerfAuto.ps1 / 安装性能自动切换.cmd）保留作回滚与参考。
- **2026-10-10 09:42 调整**：应要求心跳从 10 分钟改为 **60 分钟**（重跑安装器生效，触发器实测 PT1H）。代价：插电期间固件"静默失忆"的最长暴露窗口从 ≤10 分钟变为 ≤60 分钟（插电/唤醒事件触发的补写不受影响，仍即时）。
- **2026-11-06 清理**：删除诊断遗留（battery-report.xml / scheme-dump*.txt，结论在第七/八节）+ 旧守护四件套 + 反注册 PowerModePerfAuto / PowerModeChargeGuard 任务。目录从 23 项减至 16 项，全部为在役文件。事件版自 10-10 起稳定运行：插拔切换全部 readback 正确，11-04 17:37 重试路径首次实战自愈成功。
- **2026-11-06（二）日志归档**：三个日志（PerfAuto.log / ChargeGuard.log / Setup-EventMode.log）移入 `log\` 子目录；MiEvent.vbs 的 LogTo 已改为写 `log\` 并带文件夹自愈，Setup-EventMode.ps1 转录路径同步。提权任务实测新路径写入正常（`heartbeat re-arm readback=1`）。同轮删除两个 .lnk（功能与菜单重复；桌面并无指向本目录的快捷方式）。目录最终 11 文件 + log\ + .zcode（ZCode 工具目录，勿动）。
- **VBS 新坑（2026-11-06 补）**：非提权进程枚举 `MICommonInterface` 时，For Each 头部的枚举错误（拒绝访问）是 `On Error Resume Next` 拦不住的**致命错误——脚本静默退出、exit 0、无任何输出**。这解释了手动 cscript 测试全部"无声无息"的反常现象（包括 10-10 的旧谜团）；提权（计划任务）环境枚举正常，生产不受影响。教训：**MiEvent.vbs 的行为只能在提权环境验证**（`schtasks /run PowerModeHeartbeat` 可无弹窗触发）。

## 十一、2026-11-06 "菜单切换 PL1 不生效"排查 + 有状态自动切换

- **现象**：持续插电开机状态下，用性能模式切换.cmd 切模式，CPU PL1（HWiNFO 观察）不随之变化。
- **排查发现**：
  1. **小米后台服务/进程已全部消失**（MiService / MiDeviceService / MiScenarioRecognition / micont / MAFSvr 等均不在，管家应已被卸载）。仅存 `WMIRegistrationService`（C:\Windows\System32\DriverStore\...\mewmiprov.inf\，Intel ME WMI provider，**MIFS 接口的注册者，勿动**）。
  2. Intel DPTF 在役（`dptftcs` 服务 + Dynamic Tuning 设备正常）——Core Ultra 上 PL1 的执行者。
  3. WMI 层无可用的 PL1 读写接口：`root\Intel_ME` 只有 AMT 基础类；`root\wmi` 的 QueryInfoPolicy2/SetInfoPolicy2（GUID 2306fe30/31…，东芝风格）是空壳；WHEAPolicyManagementMethods 是硬件错误策略，与功率无关。
- **定位的混杂因素（已修复）**：旧 MiEvent 在**每次唤醒**（Kernel-Power 507/109）都把模式强切回当前电源目标档——用户手动切静谧后，一次合盖唤醒就回到狂暴，PL1 自然"没变"。
- **修复：有状态自动切换**（MiEvent.vbs 引入 `auto-state.txt`，内容 "ac,mode" = 自动切换在当前电源下认可的模式）：
  - **强制对齐**仅发生于：插/拔电转换、开机（状态文件 mtime < LastBootUpTime）、状态缺失/损坏；
  - 同电源状态下寄存器 ≠ 认可值 ⇒ 判定为**手动菜单选择**：记日志 `manual mode detected (cur=X), auto defers` 并采纳，**直到下次插拔/重启**；
  - 强制写入失败：可读则采纳当前值，不可读则删状态文件待下次重试；
  - selftest 前清状态文件（安装器的 force-run 会重建）。
  - 实测（11-06 10:10，全程无 EC 写入）：缺状态→静默对齐写(1,4)；伪造(1,2)→正确识别 manual+defer；重置→恢复(1,4)。
- **PL1 待观察项（用户 HWiNFO 验证）**：修复后重新测试菜单切换：若 PL1 仍不动而拔插电源后才动 ⇒ 说明 EC 只在电源转换时应用功率墙，管家卸载后无同态执行层——可选对策：切档后拔插一次 / 试试 XiControl（开源，笔记四节）是否实现了 TDP 直控。
- **2026-11-06 下午实测补记（PL1 排查收口）**：
  1. 用户复测：PL1 完全不动，且"感觉一直是智能（插电）"。**寄存器实读却一直是 4（狂暴）**（强制恢复运行静默跳过即证）——即模式寄存器全程正常，用户感知的"智能"来自 PL1 水平。**结论：寄存器与 PL1 完全解耦，翻译层（小米后台服务）随管家卸载消失。**
  2. XiControl 文档（docs/01-wmi-protocol.md，含 Linux 驱动逆向全表）确认：全家族唯一 TDP 候选 **cmd 0x17（CPU power）**，在 Bitland 机型上被拒。
  3. 本机实测探针（probe-wmi.ps1，只读 GET，结果在 log\probe-wmi.log）：0x08/0x10 正常；**0x17、0x14/0x15（max fan）、0x0D（风扇转速）、0x13（PSU 类型）、0x16（CPU 温度）、0x09（GPU 模式）全部 0xE0 不支持**。本固件仅实现 0x08 + 0x10。**MIFS 无 PL1 通道，定论。**
  4. 剩余未验证：**拔插电源时 EC 是否按模式重应用 PL1**（用户当日无一次插拔）。若拔插时 PL1 跟随：日常"插电=狂暴"在 PL1 层面仍成立，仅中途切档无效（切完拔插一下即可）；若拔插也不动：PL1 彻底无主，唯一完整解法是装回小米电脑管家（恢复执行层，防火墙+禁自启照旧），或第三方 MSR 工具（ThrottleStop 对 Arrow Lake-H 支持存疑）。
- **文件审计结论（应"不能生效的删掉"）**：全部 11 个在役文件功能正常（菜单/设置脚本均自提权；充电链路 11-05 有 readback=1 实证），无可删项；本次两处缺陷（唤醒强切、状态丢失）均在 MiEvent.vbs 内修复。
