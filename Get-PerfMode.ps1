# 读取当前性能模式码: 2=静谧 3=极速 4=狂暴 9=智能 10=省电
$inst = Get-CimInstance -Namespace root\wmi -ClassName MICommonInterface |
    Where-Object { $_.Active } | Select-Object -First 1
$in = New-Object 'byte[]' 32
$in[1] = 0xFA; $in[3] = 0x08
$r = Invoke-CimMethod -InputObject $inst -MethodName MiInterface -Arguments @{ InData = $in }
if ($r.OutData -and $r.OutData[1] -eq 0x80) { Write-Output $r.OutData[4] } else { Write-Output -1 }
