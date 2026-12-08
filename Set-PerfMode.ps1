param(
    [Parameter(Position = 0)]
    [ValidateSet('Furious', 'Smart', 'Quiet', 'Turbo', 'Saver')]
    [string]$Mode = 'Furious'
)

# 小米笔记本性能模式切换（MIFS WMI，无需小米电脑管家）
# 插电: Furious=狂暴 Smart=智能 Quiet=静谧  离电: Turbo=极速 Saver=省电

$code = @{ Furious = 4; Smart = 9; Quiet = 2; Turbo = 3; Saver = 10 }[$Mode]

$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, $Mode
    )
    exit
}

$inst = Get-CimInstance -Namespace root\wmi -ClassName MICommonInterface |
    Where-Object { $_.Active } | Select-Object -First 1
$in = New-Object 'byte[]' 32
$in[1] = 0xFB; $in[3] = 0x08; $in[4] = $code
$null = Invoke-CimMethod -InputObject $inst -MethodName MiInterface -Arguments @{ InData = $in }
