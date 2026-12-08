' ============================================================
' MiEvent.vbs - one-shot worker (no daemon), Xiaomi MIFS WMI
' Replaces resident PerfAuto.ps1 / ChargeGuard.ps1 daemons.
'   arg "full"      : power event / resume / logon trigger ->
'                     force perf mode (AC=Furious 4 / DC=Smart 9) only on
'                     AC transitions, boots or missing state; a register
'                     that changed without those = manual menu choice and
'                     is respected until the next transition/boot.
'                     Always re-arms charge limit while on AC.
'   arg "heartbeat" : 10-min timer -> re-arm charge limit if on AC
'                     (never touches perf mode)
' Idempotent & stateless: every run re-reads current AC state.
' Logs (same formats as the old daemons, ASCII only):
'   log\PerfAuto.log / log\ChargeGuard.log, 128KB -> tail-200 rotation.
' All paths derive from this script's own folder (no hardcoded
' install dir). Moving the folder only needs a re-run of
' Setup-EventMode.ps1, because the scheduled tasks store absolute
' paths. WSH cannot parse UTF-8 BOM -> keep this file ASCII.
' ============================================================
Option Explicit
On Error Resume Next

Const PERF_LOG = "PerfAuto.log"
Const CHARGE_LOG = "ChargeGuard.log"

Dim g_fso
Set g_fso = CreateObject("Scripting.FileSystemObject")

' Scheduled tasks start with the current directory = System32, so
' plain relative paths would break: anchor everything on the script
' location (= install folder).
Dim BASE, CODE_FILE, STATE_FILE
BASE = g_fso.GetParentFolderName(WScript.ScriptFullName)
CODE_FILE = BASE & "\charge-limit-code.txt"
STATE_FILE = BASE & "\auto-state.txt"

' ---------- logging ----------
Sub LogTo(fileName, msg)
    Dim path, ts, lines, tailLines(), keep, i, n, logDir
    logDir = BASE & "\log"
    If Not g_fso.FolderExists(logDir) Then g_fso.CreateFolder(logDir)
    path = logDir & "\" & fileName
    Set ts = g_fso.OpenTextFile(path, 8, True)   ' ForAppending
    If Err.Number <> 0 Then Err.Clear : Exit Sub
    ts.WriteLine "[" & FormatStamp() & "] " & msg
    ts.Close
    If g_fso.FileExists(path) Then
        If g_fso.GetFile(path).Size > 131072 Then
            Set ts = g_fso.OpenTextFile(path, 1)  ' ForReading
            If Err.Number = 0 Then
                lines = Split(ts.ReadAll, vbCrLf)
                ts.Close
                n = UBound(lines)
                keep = 200
                If n + 1 > keep Then
                    ReDim tailLines(keep - 1)
                    For i = 0 To keep - 1
                        tailLines(i) = lines(n - keep + 1 + i)
                    Next
                    Set ts = g_fso.OpenTextFile(path, 2, True) ' ForWriting
                    ts.Write Join(tailLines, vbCrLf) & vbCrLf
                    ts.Close
                End If
            Else
                Err.Clear
            End If
        End If
    End If
End Sub

Function FormatStamp()
    Dim d
    d = Now()
    FormatStamp = Right("0" & Month(d), 2) & "-" & Right("0" & Day(d), 2) & _
        " " & Right("0" & Hour(d), 2) & ":" & Right("0" & Minute(d), 2) & _
        ":" & Right("0" & Second(d), 2)
End Function

Function WmiNS()
    Set WmiNS = GetObject("winmgmts:{impersonationLevel=impersonate}!\\.\root\wmi")
End Function

' returns 1 = AC, 0 = battery, -1 = unknown (after retries)
Function PowerOnlineRetry()
    Dim i, r, found, wmi, q
    PowerOnlineRetry = -1
    For i = 1 To 3
        found = -1
        Set wmi = WmiNS()
        If Err.Number = 0 Then
            Set q = wmi.ExecQuery("SELECT * FROM BatteryStatus")
            If Err.Number = 0 Then
                For Each r In q
                    ' access denial can surface here, not at ExecQuery:
                    ' a failed enumerator leaves r Empty and an errored
                    ' If-condition ENTERS its Then-branch under On Error
                    If Err.Number <> 0 Then Err.Clear : Exit For
                    If IsObject(r) Then
                        If r.PowerOnline Then found = 1 Else found = 0
                        Exit For
                    End If
                Next
                Err.Clear
            Else
                Err.Clear
            End If
        Else
            Err.Clear
        End If
        If found >= 0 Then
            PowerOnlineRetry = found
            Exit Function
        End If
        WScript.Sleep 1000
    Next
End Function

' send MiInterface frame; returns True and fills ByRef out array on success
Function MiSend(r1, r3, r4, r6, ByRef outArr)
    Dim wmi, q, inst, m, inP, out, a(31), i
    MiSend = False
    Set wmi = WmiNS()
    If Err.Number <> 0 Then Err.Clear : Exit Function
    Set q = wmi.ExecQuery("SELECT * FROM MICommonInterface")
    If Err.Number <> 0 Then Err.Clear : Exit Function
    For Each inst In q
        If Err.Number <> 0 Then Err.Clear : Exit Function
        If IsObject(inst) Then
        If inst.Active Then
            Set m = inst.Methods_("MiInterface")
            If Err.Number <> 0 Then Err.Clear : Exit Function
            Set inP = m.InParameters.SpawnInstance_()
            If Err.Number <> 0 Then Err.Clear : Exit Function
            For i = 0 To 31 : a(i) = 0 : Next
            a(1) = r1 : a(3) = r3 : a(4) = r4 : a(6) = r6
            inP.InData = a
            Set out = inst.ExecMethod_("MiInterface", inP)
            If Err.Number <> 0 Then Err.Clear : Exit Function
            If IsArray(out.OutData) Then
                outArr = out.OutData
                MiSend = True
            End If
            Exit Function
        End If
        End If
    Next
End Function

Function ReadPerfCode()
    Dim od
    ReadPerfCode = -1
    If MiSend(&HFA, &H08, 0, 0, od) Then
        If od(1) = &H80 Then ReadPerfCode = od(4)
    End If
End Function

Function SetPerfCode(c)
    Dim od
    MiSend &HFB, &H08, c, 0, od
    WScript.Sleep 200
    SetPerfCode = ReadPerfCode()
End Function

Function ModeName(c)
    Select Case c
        Case 2 ModeName = "Quiet"
        Case 3 ModeName = "Turbo"
        Case 4 ModeName = "Furious"
        Case 9 ModeName = "Smart"
        Case 10 ModeName = "Saver"
        Case Else ModeName = "code " & c
    End Select
End Function

' log only when we actually change something

' desired charge-limit code from charge-limit-code.txt
' missing/invalid -> 0 (limit OFF) + WARNING. Never invent a limit.
Function ReadDesiredCode()
    Dim t, n, valid, ts
    ReadDesiredCode = 0
    valid = False
    t = ""
    If g_fso.FileExists(CODE_FILE) Then
        Set ts = g_fso.OpenTextFile(CODE_FILE, 1)
        If Err.Number = 0 Then
            t = Trim(ts.ReadAll)
            ts.Close
        Else
            Err.Clear
        End If
    End If
    If IsNumeric(t) Then
        n = CInt(t)
        If n >= 0 And n <= 255 Then
            ReadDesiredCode = n
            valid = True
        End If
    End If
    If Not valid Then
        LogTo CHARGE_LOG, "WARNING: charge-limit-code.txt missing/invalid, fallback to 0 (limit OFF)"
    End If
End Function

' port of ChargeGuard.ps1 Write-Code: clear -> 120ms -> write code -> readback
Sub ReArmCharge(why)
    Dim code, od, rb
    code = ReadDesiredCode()
    rb = -1
    If MiSend(&HFB, &H10, &H02, 0, od) Then
        WScript.Sleep 120
        If MiSend(&HFB, &H10, &H02, code, od) Then
            If MiSend(&HFA, &H10, &H02, 0, od) Then
                If od(1) = &H80 Then rb = od(6)
            End If
        End If
    End If
    LogTo CHARGE_LOG, why & " re-arm readback=" & rb
End Sub

' ---------- auto-state (perf mode memory across events) ----------
' auto-state.txt holds "ac,mode" = the mode auto-switching has blessed
' for the current power source. Manual menu changes are detected as
' "register differs from blessed state without an AC transition" and
' are respected until the next plug/unplug or boot (which re-force).
Function ReadState()
    Dim ts, t
    ReadState = ""
    If g_fso.FileExists(STATE_FILE) Then
        Set ts = g_fso.OpenTextFile(STATE_FILE, 1)
        If Err.Number = 0 Then
            t = Trim(ts.ReadAll)
            ts.Close
            If Err.Number = 0 Then
                If InStr(t, ",") > 1 Then ReadState = t
            End If
        Else
            Err.Clear
        End If
    End If
End Function

Sub WriteState(acVal, modeVal)
    Dim ts
    Set ts = g_fso.OpenTextFile(STATE_FILE, 2, True)   ' ForWriting
    If Err.Number <> 0 Then Err.Clear : Exit Sub
    ts.Write acVal & "," & modeVal
    ts.Close
End Sub

Sub DeleteState()
    If g_fso.FileExists(STATE_FILE) Then
        g_fso.DeleteFile STATE_FILE
        If Err.Number <> 0 Then Err.Clear
    End If
End Sub

' True when the state file predates the last boot (reboot drops
' Furious, so boot must re-force). Default True = force (safe).
Function BootFresh()
    Dim osq, os, swd, bt
    BootFresh = True
    If Not g_fso.FileExists(STATE_FILE) Then Exit Function
    Set swd = CreateObject("WbemScripting.SWbemDateTime")
    If Err.Number <> 0 Then Err.Clear : Exit Function
    Set osq = GetObject("winmgmts:{impersonationLevel=impersonate}!\\.\root\cimv2").ExecQuery _
        ("SELECT LastBootUpTime FROM Win32_OperatingSystem")
    If Err.Number <> 0 Then Err.Clear : Exit Function
    For Each os In osq
        If Err.Number <> 0 Then Err.Clear : Exit Function
        If IsObject(os) Then
            swd.Value = os.LastBootUpTime
            If Err.Number <> 0 Then Err.Clear : Exit Function
            bt = swd.GetVarDate()
            If Err.Number <> 0 Then Err.Clear : Exit Function
            BootFresh = (g_fso.GetFile(STATE_FILE).DateLastModified < bt)
            Exit Function
        End If
    Next
End Function

' ---------- main ----------
Dim mode, onAC, i, again, target, alt, cur, cur2, rb, st, stAc, stMode, needForce
mode = "full"
If WScript.Arguments.Count > 0 Then mode = LCase(WScript.Arguments(0))

If mode = "heartbeat" Then
    onAC = PowerOnlineRetry()
    If onAC = 1 Then ReArmCharge "heartbeat"
ElseIf mode = "selftest" Then
    ' install-time write-path proof: flip to a neighbour mode and back
    ' (drops auto-state so the installer's force-run re-aligns + rewrites it)
    DeleteState
    onAC = PowerOnlineRetry()
    If onAC = -1 Then WScript.Quit 1
    If onAC = 1 Then
        target = 4 : alt = 2
    Else
        target = 9 : alt = 10
    End If
    rb = SetPerfCode(alt)
    LogTo PERF_LOG, "selftest: set " & alt & "(" & ModeName(alt) & "), readback=" & rb
    WScript.Sleep 500
    rb = SetPerfCode(target)
    LogTo PERF_LOG, "selftest: set " & target & "(" & ModeName(target) & "), readback=" & rb
Else
    ' full: perf-mode decisions are stateful (see ReadState), charge
    ' re-arm stays stateless. Then re-check AC in case it flipped
    ' while this run was settling (IgnoreNew dropped the second event)
    For i = 1 To 3
        onAC = PowerOnlineRetry()
        If onAC = -1 Then
            LogTo PERF_LOG, "ERROR: BatteryStatus unreadable, abort run"
            WScript.Quit 1
        End If
        If onAC = 1 Then target = 4 Else target = 9
        st = ReadState()
        needForce = False
        If st = "" Then
            needForce = True
        Else
            stAc = CInt(Left(st, InStr(st, ",") - 1))
            stMode = CInt(Mid(st, InStr(st, ",") + 1))
            If stAc <> onAC Then needForce = True
            If BootFresh() Then needForce = True
        End If
        If needForce Then
            cur = ReadPerfCode()
            If cur = target Then
                WriteState onAC, target
            Else
                rb = SetPerfCode(target)
                If rb <> target Then
                    WScript.Sleep 3000
                    rb = SetPerfCode(target)
                End If
                If rb = target Then
                    WriteState onAC, target
                    LogTo PERF_LOG, "event align: onAC=" & CBool(onAC) & ", set " & _
                        target & "(" & ModeName(target) & "), readback=" & rb
                Else
                    cur2 = ReadPerfCode()
                    If cur2 >= 0 Then
                        WriteState onAC, cur2
                        LogTo PERF_LOG, "event align FAILED: target=" & target & ", adopt cur=" & cur2
                    Else
                        DeleteState
                        LogTo PERF_LOG, "event align FAILED: target=" & target & ", rb=" & rb & ", state reset"
                    End If
                End If
            End If
        Else
            cur = ReadPerfCode()
            If cur >= 0 And cur <> stMode Then
                ' register changed without an AC transition or boot:
                ' that is a manual menu choice -> respect it until the
                ' next plug/unplug or reboot
                WriteState onAC, cur
                LogTo PERF_LOG, "manual mode detected (cur=" & cur & " " & ModeName(cur) & "), auto defers"
            End If
        End If
        If onAC = 1 Then ReArmCharge "event"
        WScript.Sleep 2000
        again = PowerOnlineRetry()
        If again = onAC Or again = -1 Then Exit For
    Next
End If
