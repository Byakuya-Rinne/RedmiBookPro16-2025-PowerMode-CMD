# 读取当前充电上限码: 0=100%关闭 1=80% 5=70% 6=60% 7=50% 8=40%
# （码4实测非80已弃用；码2/3/9/10固件拒绝。注意：读回值只是存储值，
#   睡眠/电源切换后固件可能已静默丢弃执行状态，是否生效以充电瓦数为准）
$inst = Get-CimInstance -Namespace root\wmi -ClassName MICommonInterface |
    Where-Object { $_.Active } | Select-Object -First 1
$in = New-Object 'byte[]' 32
$in[1] = 0xFA; $in[3] = 0x10; $in[4] = 0x02
$r = Invoke-CimMethod -InputObject $inst -MethodName MiInterface -Arguments @{ InData = $in }
if ($r.OutData -and $r.OutData[1] -eq 0x80) { Write-Output $r.OutData[6] } else { Write-Output -1 }
