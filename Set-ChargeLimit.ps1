param(
    [Parameter(Position = 0)]
    [ValidateSet('Off', 'P80', 'P70', 'P60', 'P50', 'P40')]
    [string]$Level = 'P80'
)

# 小米笔记本养护充电（充电上限）设置（MIFS WMI，无需小米电脑管家）
# Off=100%关闭  P80=80%（码1，实测充到表显79准停）  P70=70%（码5）  P60=60%（码6）
#               P50=50%（码7）  P40=40%（码8）
# 码 4 曾被当作 80%，2026-09-15 实测新鲜写入仍会充过 80，已弃用。
# 重要：固件会在睡眠/电源切换后静默丢弃上限执行状态（寄存器读回不变但不再拦截），
#       必须配合 ChargeGuard.ps1 守护（计划任务 PowerModeChargeGuard，开机自启）。

$code = @{ Off = 0; P80 = 1; P70 = 5; P60 = 6; P50 = 7; P40 = 8 }[$Level]

# 同步守护目标码：ChargeGuard 按此文件内容重写上限（与本脚本同目录）
$codeFile = Join-Path $PSScriptRoot 'charge-limit-code.txt'
Set-Content -Path $codeFile -Value $code -Encoding Ascii

$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, $Level
    )
    exit
}

$inst = Get-CimInstance -Namespace root\wmi -ClassName MICommonInterface |
    Where-Object { $_.Active } | Select-Object -First 1

# 写入：清零复位 + 120ms + 写目标码（直写亦有效，保留清零作保险）
$clr = New-Object 'byte[]' 32
$clr[1] = 0xFB; $clr[3] = 0x10; $clr[4] = 0x02; $clr[6] = 0
$null = Invoke-CimMethod -InputObject $inst -MethodName MiInterface -Arguments @{ InData = $clr }
if ($code -ne 0) {
    Start-Sleep -Milliseconds 120
    $set = New-Object 'byte[]' 32
    $set[1] = 0xFB; $set[3] = 0x10; $set[4] = 0x02; $set[6] = $code
    $null = Invoke-CimMethod -InputObject $inst -MethodName MiInterface -Arguments @{ InData = $set }
}

# 读回校验（注意：读回只是存储值，实际是否拦截以充电瓦数为准）
$rd = New-Object 'byte[]' 32
$rd[1] = 0xFA; $rd[3] = 0x10; $rd[4] = 0x02
$r = Invoke-CimMethod -InputObject $inst -MethodName MiInterface -Arguments @{ InData = $rd }
if ($r.OutData -and $r.OutData[1] -eq 0x80) { Write-Output ('readback={0}' -f $r.OutData[6]) }
else { Write-Output 'readback=FAIL' }
