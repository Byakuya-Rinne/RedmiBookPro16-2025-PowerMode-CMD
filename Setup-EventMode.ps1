# 一键安装/修复 零常驻事件版（MiEvent）
# 取代常驻守护（PowerModePerfAuto / PowerModeChargeGuard，两者将停用）：
#   PowerModeEvent     : System 日志 Kernel-Power 105(插拔)/109(恢复)/507(退出待机)
#                        事件 + 登录触发 -> MiEvent.vbs full（切模式 + 补养护上限）
#   PowerModeHeartbeat : 每 60 分钟 -> MiEvent.vbs heartbeat（仅 AC 时补养护上限）
#                        故意不开 AllowStartIfOnBatteries：离电滴答不拉进程直接跳过
# 常驻内存 0；每次事件瞬时 wscript ~8MB 数秒。

$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath
    )
    exit
}

# 本脚本所在目录 = 安装目录（不写死路径；挪动文件夹后重跑本安装器即可，
# MiEvent.vbs 自身按所在目录定位）
$dir = $PSScriptRoot
$vbs = Join-Path $dir 'MiEvent.vbs'
if (-not (Test-Path "$dir\log")) { New-Item -ItemType Directory -Path "$dir\log" | Out-Null }
Start-Transcript -Path "$dir\log\Setup-EventMode.log" -Append | Out-Null

# --- 1. PowerModeEvent（事件 + 登录触发） ---
$eventSub = @'
<QueryList><Query Id="0"><Select Path="System">*[System[Provider[@Name='Microsoft-Windows-Kernel-Power'] and (EventID=105 or EventID=109 or EventID=507)]]</Select></Query></QueryList>
'@
$evtClass  = Get-CimClass -Namespace Root/Microsoft/Windows/TaskScheduler -ClassName MSFT_TaskEventTrigger
$evtTrig   = New-CimInstance -CimClass $evtClass -ClientOnly -Property @{ Subscription = $eventSub }
$logonTrig = New-ScheduledTaskTrigger -AtLogOn
$action    = New-ScheduledTaskAction -Execute 'wscript.exe' `
    -Argument ('//B //nologo "{0}" full' -f $vbs)
# 电池条件必须显式关（默认值会拒跑/杀掉任务——ChargeGuard 事故的根源）
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
$prin = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Highest
try {
    Register-ScheduledTask -TaskName 'PowerModeEvent' -Trigger @($evtTrig, $logonTrig) `
        -Action $action -Settings $settings -Principal $prin -Force -ErrorAction Stop | Out-Null
    Write-Host '[1/5] PowerModeEvent 已注册（105/109/507 事件 + 登录触发）'
} catch {
    Write-Host "[1/5] FAILED PowerModeEvent: $($_.Exception.Message)"; exit 1
}

# --- 2. PowerModeHeartbeat（60 分钟心跳，离电跳过滴答） ---
# 注意：RepetitionDuration 不能用 [TimeSpan]::MaxValue——PS5.1 渲染为 P99999999D，
# 超出任务 XML schema 上限（约 1067 万天），注册会静默失败。用 3650 天代替。
$hbAction  = New-ScheduledTaskAction -Execute 'wscript.exe' `
    -Argument ('//B //nologo "{0}" heartbeat' -f $vbs)
$hbTrigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) `
    -RepetitionInterval (New-TimeSpan -Minutes 60) -RepetitionDuration (New-TimeSpan -Days 3650)
$hbSettings = New-ScheduledTaskSettingsSet -DontStopIfGoingOnBatteries `
    -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
try {
    Register-ScheduledTask -TaskName 'PowerModeHeartbeat' -Trigger $hbTrigger `
        -Action $hbAction -Settings $hbSettings -Principal $prin -Force -ErrorAction Stop | Out-Null
    Write-Host '[2/5] PowerModeHeartbeat 已注册（每 60 分钟；离电滴答自动跳过，零进程）'
} catch {
    Write-Host "[2/5] FAILED PowerModeHeartbeat: $($_.Exception.Message)"; exit 1
}

# --- 3. 停用旧守护任务（不删除，保留回滚） ---
foreach ($t in 'PowerModePerfAuto', 'PowerModeChargeGuard') {
    Stop-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue
    Disable-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue
}
Write-Host '[3/5] 旧守护任务已停用（PowerModePerfAuto / PowerModeChargeGuard）'

# --- 4. 写入路径自检（切到相邻档再切回，日志留 readback 证据） ---
Write-Host '[4/5] selftest 运行中...'
& cscript.exe //nologo "$dir\MiEvent.vbs" selftest
Start-Sleep -Seconds 1

# --- 5. 立即对齐一次 + 状态汇总 ---
Start-ScheduledTask -TaskName 'PowerModeEvent'
Start-Sleep -Seconds 6
Write-Host '[5/5] 任务状态：'
Get-ScheduledTask -TaskName PowerModeEvent, PowerModeHeartbeat, PowerModePerfAuto, PowerModeChargeGuard |
    Format-Table TaskName, State -AutoSize | Out-String | Write-Host
Write-Host '完成：插电=狂暴 / 拔电=智能；养护心跳照旧；常驻进程 0。'
Write-Host ''
Write-Host '自检日志（PerfAuto.log 末尾）应显示 selftest 两行 readback。'
Stop-Transcript | Out-Null
