; ============================================================
;  ScrollFilter.ahk — 鼠标滚动反向过滤器  (AutoHotkey v2)
;  WH_MOUSE_LL 系统低层钩子
;  计时：QPC 高精度（精度 ~0.1ms）
; ============================================================

#Requires AutoHotkey v2.0
#SingleInstance Force
Persistent() ; 【修复1】强制保持脚本后台运行，防止自动退出

; ─────────────────────────────────────────────────────────────
;  高精度计时
; ─────────────────────────────────────────────────────────────

GetTimeMsHR() {
    static freq := 0
    if !freq
        DllCall("QueryPerformanceFrequency", "Int64*", &freq)

    counter := 0
    DllCall("QueryPerformanceCounter", "Int64*", &counter)

    return (counter * 1000) // freq
}

; ─────────────────────────────────────────────────────────────
;  配置文件
; ─────────────────────────────────────────────────────────────
global configFile := A_ScriptDir "\config.ini"
if !FileExist(configFile) {
    IniWrite(300, configFile, "General", "ReverseMs")
    IniWrite(1,   configFile, "General", "MaxReverseDrops")
    IniWrite(1,   configFile, "General", "MaxDebounceDrops")
    IniWrite(10,  configFile, "General", "DebounceMs")
    IniWrite(1,   configFile, "General", "BruteMode")
}

global ReverseMs        := Integer(IniRead(configFile, "General", "ReverseMs", 300))
global MaxReverseDrops  := Integer(IniRead(configFile, "General", "MaxReverseDrops", 1))
global MaxDebounceDrops := Integer(IniRead(configFile, "General", "MaxDebounceDrops", 1))
global DebounceMs       := Integer(IniRead(configFile, "General", "DebounceMs", 10))
global BruteMode        := Integer(IniRead(configFile, "General", "BruteMode", 1)) = 1


; ─────────────────────────────────────────────────────────────
;  过滤器状态（钩子回调直接读写，单线程无竞争）
; ─────────────────────────────────────────────────────────────
global LastDir      := 0
global LastTime     := 0
global ReverseCount := 0
global DebounceCount := 0

; ─────────────────────────────────────────────────────────────
;  统计
; ─────────────────────────────────────────────────────────────
global StatScrollUp   := 0
global StatScrollDown := 0
global StatDropUp     := 0
global StatDropDown   := 0

global StatDebounceUp   := 0
global StatDebounceDown   := 0
global StartTime := GetTimeMsHR()
global LastProcessTime := 0

; ─────────────────────────────────────────────────────────────
;  钩子句柄 & 回调引用
; ─────────────────────────────────────────────────────────────
global g_HookID   := 0
global g_HookProc := 0

; ─────────────────────────────────────────────────────────────
;  低层鼠标钩子回调
; ─────────────────────────────────────────────────────────────
LowLevelMouseProc(nCode, wParam, lParam) {
    global LastDir, LastTime, ReverseCount, DebounceCount, LastProcessTime, BruteMode
    global ReverseMs, MaxReverseDrops, MaxDebounceDrops, DebounceMs
    global StatScrollUp, StatScrollDown, StatDropUp, StatDropDown, StatDebounceUp, StatDebounceDown

    ; nCode < 0：必须放行
    if (nCode < 0)
        return DllCall("CallNextHookEx", "Ptr", 0, "Int", nCode, "Ptr", wParam, "Ptr", lParam, "Ptr")

    ; 只处理 WM_MOUSEWHEEL
    if (wParam != 0x020A)
        return DllCall("CallNextHookEx", "Ptr", 0, "Int", nCode, "Ptr", wParam, "Ptr", lParam, "Ptr")

    ; 跳过 AHK Send() 注入的虚拟事件（LLMHF_INJECTED = 0x1）
    flags := NumGet(lParam + 12, "UInt")
    if (flags & 0x1)
        return DllCall("CallNextHookEx", "Ptr", 0, "Int", nCode, "Ptr", wParam, "Ptr", lParam, "Ptr")

    ; 解析滚动方向
    delta := NumGet(lParam + 10, "Short")
    Dir := (delta > 0) ? 1 : -1

    ; 统计总滚动
    if (Dir = 1)
        StatScrollUp++
    else
        StatScrollDown++

    Now      := GetTimeMsHR()
    TimeDiff := Now - LastTime

    ; ── 去抖检测 ──
    if (LastDir != 0 && Dir = LastDir && DebounceMs > 0 && TimeDiff <= DebounceMs && DebounceCount < MaxDebounceDrops) {
        DebounceCount++
        if (Dir = 1) {
            StatDropUp++
            StatDebounceUp++
        } else {
            StatDropDown++
            StatDebounceDown++
        }
        if (BruteMode)
            LastTime := Now

        return 1   ; 吞掉事件
    }

    ; ── 反向检测 ──
    IsReverse := (LastDir != 0) && (Dir != LastDir) && (TimeDiff <= ReverseMs)
    if IsReverse && (ReverseCount < MaxReverseDrops) {
        ReverseCount++
        if (Dir = 1)
            StatDropUp++
        else
            StatDropDown++
        return 1   ; 吞掉事件
    }

    ; 放行，更新状态
    ReverseCount := 0
    DebounceCount := 0
    LastDir      := Dir
    LastTime     := Now
    LastProcessTime := Now
    return DllCall("CallNextHookEx", "Ptr", 0, "Int", nCode, "Ptr", wParam, "Ptr", lParam, "Ptr")
}

FormatUptime(ms) {
    s := ms // 1000
    m := s // 60, s := Mod(s, 60)
    h := m // 60, m := Mod(m, 60)
    return Format("{:02d}:{:02d}:{:02d}", h, m, s)
}

FormatLastProcess(ms) {
    if ms = 0
        return "尚未处理"
    diff := GetTimeMsHR() - ms
    if diff < 1000
        return diff "ms 前"
    return FormatUptime(diff) " 前"
}

; ─────────────────────────────────────────────────────────────
;  安装 / 卸载钩子
; ─────────────────────────────────────────────────────────────
InstallScrollHook() {
    global g_HookID, g_HookProc
    g_HookProc := CallbackCreate(LowLevelMouseProc, "F", 3)
    g_HookID   := DllCall("SetWindowsHookExW",
                    "Int",  14,          ; WH_MOUSE_LL
                    "Ptr",  g_HookProc,
                    "Ptr",  0,
                    "UInt", 0,
                    "Ptr")
    if !g_HookID {
        err := DllCall("GetLastError")
        MsgBox("安装鼠标钩子失败！`n错误码: " err, "ScrollFilter 错误", 0x10)
        ExitApp()
    }
}

RemoveScrollHook() {
    global g_HookID, g_HookProc
    if g_HookID {
        DllCall("UnhookWindowsHookEx", "Ptr", g_HookID)
        g_HookID := 0
    }
    if g_HookProc {
        CallbackFree(g_HookProc)
        g_HookProc := 0
    }
}

; ─────────────────────────────────────────────────────────────
;  托盘菜单
; ─────────────────────────────────────────────────────────────
A_TrayMenu.Delete()
A_TrayMenu.Add("📊 查看统计",  MenuShowStats)
A_TrayMenu.Add("⚙️ 设置",      MenuShowSettings)
A_TrayMenu.Add("🔄 重置统计",  MenuResetStats)
A_TrayMenu.Add()
A_TrayMenu.Add("❌ 退出",      MenuExitApp)
A_TrayMenu.Default := "📊 查看统计"
A_IconTip := "ScrollFilter — 滚动过滤器运行中"

; ─────────────────────────────────────────────────────────────
;  启动
; ─────────────────────────────────────────────────────────────
InstallScrollHook()
OnExit((*) => RemoveScrollHook())

; ─────────────────────────────────────────────────────────────
;  托盘菜单回调
; ─────────────────────────────────────────────────────────────
MenuShowStats(*)     => ShowStats()
MenuShowSettings(*)  => ShowSettings()
MenuResetStats(*)    => ResetStats()
MenuExitApp(*)       => ExitApp()

; ─────────────────────────────────────────────────────────────
;  统计窗口
; ─────────────────────────────────────────────────────────────
ShowStats() {
    global StatScrollUp, StatScrollDown, StatDropUp, StatDropDown, StatDebounceUp, StatDebounceDown
    global StartTime, LastProcessTime

    TotalScroll := StatScrollUp + StatScrollDown
    TotalDrop   := StatDropUp  + StatDropDown
    DropRate    := TotalScroll > 0 ? Round(TotalDrop / TotalScroll * 100, 1) : 0

    gStats := Gui("+AlwaysOnTop -Resize +Owner", "📊 滚动过滤统计")
    gStats.BackColor := "1E1E2E"
    gStats.SetFont("s10 cE0E0FF", "Courier New")

    gStats.Add("Text", "x20 y15 w320", "┌─────────────────────────────┐")
    gStats.Add("Text", "x20 y35 w320", "│        滚 动 事 件 统 计        │")
    gStats.Add("Text", "x20 y55 w320", "└─────────────────────────────┘")

    gStats.SetFont("s10 c89DCEB")
    gStats.Add("Text", "x20 y82  w200", "向上滚动 (WheelUp):")
    gStats.SetFont("s12 cF5C2E7")
    gStats.Add("Text", "x230 y80 w100", StatScrollUp)

    gStats.SetFont("s10 c89DCEB")
    gStats.Add("Text", "x20 y107 w200", "向下滚动 (WheelDown):")
    gStats.SetFont("s12 cF5C2E7")
    gStats.Add("Text", "x230 y105 w100", StatScrollDown)

    gStats.SetFont("s10 cA6E3A1")
    gStats.Add("Text", "x20 y132 w320", "────────────── Drop 统计 ──────────────")

    gStats.SetFont("s10 cEBA0AC")
    gStats.Add("Text", "x20 y157 w210", "Drop 向上 (防抖/反向):")
    gStats.SetFont("s12 cF38BA8")
    gStats.Add("Text", "x230 y155 w100", StatDebounceUp "/" (StatDropUp - StatDebounceUp))

    gStats.SetFont("s10 cEBA0AC")
    gStats.Add("Text", "x20 y182 w210", "Drop 向下 (防抖/反向):")
    gStats.SetFont("s12 cF38BA8")
    gStats.Add("Text", "x230 y180 w100", StatDebounceDown "/" (StatDropDown - StatDebounceDown) )

    gStats.SetFont("s10 cCDD6F4")
    gStats.Add("Text", "x20 y212 w320", "────────────── 合计 统计 ──────────────")
    gStats.Add("Text", "x20 y232 w240", "总滚动 / 总Drop / Drop率:")
    gStats.SetFont("s11 cA6E3A1")
    gStats.Add("Text", "x20 y252 w320", TotalScroll "  /  " TotalDrop "  /  " DropRate "%")

    gStats.SetFont("s10 c89DCEB")
    gStats.Add("Text", "x20 y282 w200", "运行时长:")
    gStats.SetFont("s11 cF5C2E7")
    gStats.Add("Text", "x160 y280 w180", FormatUptime(GetTimeMsHR() - StartTime))

    gStats.SetFont("s10 c89DCEB")
    gStats.Add("Text", "x20 y307 w200", "上次处理:")
    gStats.SetFont("s11 cF5C2E7")
    gStats.Add("Text", "x160 y305 w180", FormatLastProcess(LastProcessTime))

    gStats.SetFont("s10 cCDD6F4")
    ;btnClose := gStats.Add("Button", "x100 y340 w160 h28", "关闭")
    ;btnClose.OnEvent("Click", (*) => gStats.Destroy())

    btnReload  := gStats.Add("Button", "x20  y340 w160 h28", "🔄 重新挂载钩子")
    btnRefresh := gStats.Add("Button", "x190 y340 w160 h28", "🔄 刷新统计")
    btnReload.OnEvent("Click",  (*) => (RemoveScrollHook(), InstallScrollHook(), TrayTip("ScrollFilter", "钩子已重新挂载", 0), gStats.Destroy(), ShowStats()))
    btnRefresh.OnEvent("Click", (*) => (gStats.Destroy(), ShowStats()))
    gStats.Show("w370 h380")
}

; ─────────────────────────────────────────────────────────────
;  设置窗口
; ─────────────────────────────────────────────────────────────
ShowSettings() {
    global ReverseMs, MaxReverseDrops, DebounceMs, MaxDebounceDrops, BruteMode

    gCfg := Gui("+AlwaysOnTop -Resize +Owner", "⚙️ ScrollFilter 设置")
    gCfg.BackColor := "1E1E2E"
    gCfg.SetFont("s10 cCDD6F4", "Segoe UI")

    gCfg.Add("Text", "x20 y18 w320", "反向检测时间窗口（毫秒）:")
    gCfg.Add("Edit", "x20 y38 w80 vCfgReverse", ReverseMs)
    gCfg.Add("Text", "x110 y40 w200", "ms（越大越严格）")

    gCfg.Add("Text", "x20 y72 w320", "最大连续反向 drop 次数:")
    gCfg.Add("Edit", "x20 y92 w80 vCfgMaxReverse", MaxReverseDrops)
    gCfg.Add("Text", "x110 y94 w220", "次（反向检测时间窗口内）")

    gCfg.Add("Text", "x20 y126 w320", "去抖阈值（毫秒，0 = 关闭）:")
    gCfg.Add("Edit", "x20 y146 w80 vCfgDebounce", DebounceMs)
    gCfg.Add("Text", "x110 y148 w220", "ms 内任意滚动直接 drop")

    gCfg.Add("Text", "x20 y180 w320", "最大连续防抖 drop 次数:")
    gCfg.Add("Edit", "x20 y200 w80 vCfgMaxDebounce", MaxDebounceDrops)
    gCfg.Add("Text", "x110 y202 w220", "次（防止连续drop）")

    gCfg.Add("Text", "x20 y234 w320", "暴力模式:")
    gCfg.Add("CheckBox", "x20 y254 vCfgBrute Checked" . (BruteMode ? 1 : 0), "启用（去抖每次drop时都更新时间）")

    gCfg.SetFont("s10 cCDD6F4")
    btnSave   := gCfg.Add("Button", "x55  y300 w110 h28", "✔ 保存")
    btnCancel := gCfg.Add("Button", "x185 y300 w110 h28", "✖ 取消")

    btnSave.OnEvent("Click", SaveSettings)
    btnCancel.OnEvent("Click", (*) => gCfg.Destroy())

    gCfg.Show("w375 h345")

    SaveSettings(*) {
        global ReverseMs, MaxReverseDrops, DebounceMs, MaxDebounceDrops, configFile, BruteMode
        saved := gCfg.Submit()
        ReverseMs  := Integer(saved.CfgReverse)
        MaxReverseDrops  := Integer(saved.CfgMaxReverse)
        MaxDebounceDrops  := Integer(saved.CfgMaxDebounce)
        DebounceMs       := Integer(saved.CfgDebounce)
        BruteMode := saved.CfgBrute = 1
        IniWrite(ReverseMs,  configFile, "General", "ReverseMs")
        IniWrite(MaxReverseDrops,  configFile, "General", "MaxReverseDrops")
        IniWrite(MaxDebounceDrops,  configFile, "General", "MaxDebounceDrops")
        IniWrite(DebounceMs,       configFile, "General", "DebounceMs")
        IniWrite(BruteMode ? 1 : 0, configFile, "General", "BruteMode")
        gCfg.Destroy()
        TrayTip("ScrollFilter", "设置已保存！", 0)
    }
}

; ─────────────────────────────────────────────────────────────
;  重置统计
; ─────────────────────────────────────────────────────────────
ResetStats() {
    global StatScrollUp, StatScrollDown, StatDropUp, StatDropDown, StatDebounceUp, StatDebounceDown
    StatScrollUp := StatScrollDown := StatDropUp := StatDropDown := StatDebounceDown := StatDebounceUp := 0 
    TrayTip("ScrollFilter", "统计已重置", 0)
}