#Requires AutoHotkey v2.0
#SingleInstance Force
; ── 加载 RichEdit 库 ──────────────────────────────────────────
hMod := DllCall("LoadLibrary", "Str", "Msftedit.dll", "Ptr")
; ── 创建主窗口 ────────────────────────────────────────────────
myGui := Gui("+Resize", "鼠标滚轮方向监控")
myGui.BackColor := "0D0D0D"
myGui.SetFont("s13 Bold c00FF41", "Consolas")

Persistent()

A_TrayMenu.Delete()
A_TrayMenu.Add("显示监控窗口", ShowMain)
A_TrayMenu.Add("重置窗口内容", ResetWindow)
A_TrayMenu.Add()
A_TrayMenu.Add("退出", (*) => ExitApp())
A_TrayMenu.Default := "显示监控窗口"
myGui.OnEvent("Close", (*) => myGui.Hide())
ShowMain(*) {
    global myGui
    myGui.Show()
    WinActivate("ahk_id " myGui.Hwnd)
}
ResetWindow(*) {
    global hRich, scrollCount, statsLabel, lastTick

    ; 清空 RichEdit
    DllCall("SetWindowText", "Ptr", hRich, "Str", "")

    ; 重置计数
    scrollCount := 0
    lastTick := 0

    ; 更新标题
    statsLabel.Value := "滚动次数:  0"
}
statsLabel := myGui.Add("Text", "x16 y14 w1100 h28", "滚动次数:  0")
hParent := myGui.Hwnd
hRich := DllCall("CreateWindowEx"
    , "UInt",   0
    , "Str",    "RICHEDIT50W"
    , "Str",    ""
    , "UInt",   0x50B00804
    , "Int",    16
    , "Int",    54
    , "Int",    1100
    , "Int",    680
    , "Ptr",    hParent
    , "Ptr",    0
    , "Ptr",    0
    , "Ptr",    0
    , "Ptr")
DllCall("SendMessage", "Ptr", hRich, "UInt", 0x443, "UInt", 1, "UInt", 0x0D0D0D)
myGui.Show("hide w1132 h754")
;myGui.Hide()
; ── 全局变量 ──────────────────────────────────────────────────
scrollCount := 0
lastTick    := 0

GetTimestamp5() {
    return Format("{:.5f}", A_TickCount / 1000)
}
GetTimeMsHR() {
    static freq := 0
    if !freq {
        buf := Buffer(8)
        DllCall("QueryPerformanceFrequency", "Ptr", buf)
        freq := NumGet(buf, 0, "Int64")
    }
    buf := Buffer(8)
    DllCall("QueryPerformanceCounter", "Ptr", buf)
    return NumGet(buf, 0, "Int64") / freq * 1000.0   ; 返回毫秒（浮点）
}
AppendColorLine(hRich, text, color) {
    DllCall("SendMessage", "Ptr", hRich, "UInt", 0xB1, "Ptr", -1, "Ptr", -1)
    cf := Buffer(116, 0)
    NumPut("UInt", 116,        cf,  0)
    NumPut("UInt", 0x40000000, cf,  4)
    NumPut("UInt", 0,          cf,  8)
    NumPut("UInt", color,      cf, 20)
    DllCall("SendMessage", "Ptr", hRich, "UInt", 0x444, "UInt", 1, "Ptr", cf)
    DllCall("SendMessage", "Ptr", hRich, "UInt", 0xC2,  "Ptr",  0, "Str", text)
    DllCall("SendMessage", "Ptr", hRich, "UInt", 0x115, "Ptr",  7, "Ptr", 0)
}
TrimLines(hRich, maxLines) {
    lineCount := DllCall("SendMessage", "Ptr", hRich, "UInt", 0xBA, "Ptr", 0, "Ptr", 0)
    if lineCount <= maxLines
        return
    delTo := DllCall("SendMessage", "Ptr", hRich, "UInt", 0xBB, "Ptr", lineCount - maxLines, "Ptr", 0)
    DllCall("SendMessage", "Ptr", hRich, "UInt", 0xB1, "Ptr", 0, "Ptr", delTo)
    DllCall("SendMessage", "Ptr", hRich, "UInt", 0xC2, "Ptr", 0, "Str", "")
}
; ── 低级鼠标钩子 ──────────────────────────────────────────────
MouseHookProc(nCode, wParam, lParam) {
    global scrollCount, hRich, lastTick

    if (nCode >= 0 && wParam = 0x020A) {
        ; ★ 跳过 Send() 注入的虚拟事件（LLMHF_INJECTED）
        flags := NumGet(lParam + 12, "UInt")
        if (flags & 0x1)
            return DllCall("CallNextHookEx", "Ptr", 0, "Int", nCode, "Ptr", wParam, "Ptr", lParam, "Ptr")

        mouseData := NumGet(lParam + 8, "UInt")
        delta16   := mouseData >> 16
        deltaY    := (delta16 > 0x7FFF) ? (delta16 - 0x10000) : delta16

        ; 计算间隔
        nowTick  := GetTimeMsHR()
        interval := (lastTick = 0) ? "--" : Floor(nowTick - lastTick) " ms"
        lastTick := nowTick

        scrollCount++
        statsLabel.Value := "滚动次数:  " scrollCount
        ;ts := GetTimestamp5()

        if (deltaY > 0) {
            line := Format("#{:-6} [{}]  ▲ UP     deltaY = +{}   interval = {}`n", scrollCount, Floor(nowTick), deltaY, interval)
            AppendColorLine(hRich, line, 0x41F041)
        } else {
            line := Format("#{:-6} [{}]  ▼ DOWN   deltaY = {}   interval = {}`n", scrollCount, Floor(nowTick), deltaY, interval)
            AppendColorLine(hRich, line, 0x5252FF)
        }
        TrimLines(hRich, 10000)
    }
    return DllCall("CallNextHookEx", "Ptr", 0, "Int", nCode, "Ptr", wParam, "Ptr", lParam, "Ptr")
}
; 注册钩子
hookProc := CallbackCreate(MouseHookProc, "F", 3)
hHook    := DllCall("SetWindowsHookEx"
    , "Int",  14
    , "Ptr",  hookProc
    , "Ptr",  0
    , "UInt", 0
    , "Ptr")
; 退出时释放钩子
OnExit((*) => (
    DllCall("UnhookWindowsHookEx", "Ptr", hHook),
    CallbackFree(hookProc)
))