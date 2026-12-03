#Requires AutoHotkey v2.0
#SingleInstance Force
DllCall("winmm\timeBeginPeriod", "UInt", 1)
Persistent
F11::VantaToggleSafeESP()
ProcessSetPriority "Normal"

; ============================================================
;  VANTA — Roblox External Client
;  Adapted from user-provided working AHK ESP (original: cook45 × clack)
;  Auto-fetches offsets from imtheo.lol/Offsets/Offsets.json
; ============================================================

; --- GLOBAL STATE ---
global ESPEnabled := false
global hProcess := 0
global PID := 0
global ScreenW := A_ScreenWidth
global ScreenH := A_ScreenHeight
global RobloxClientX := 0, RobloxClientY := 0
global RobloxClientW := ScreenW, RobloxClientH := ScreenH
; Reuse a static list rather than allocating it for every player every frame.
global VantaBodyNames := ["Head", "Torso", "UpperTorso", "LowerTorso"
    , "Left Arm", "Right Arm", "Left Leg", "Right Leg"
    , "LeftUpperArm", "RightUpperArm", "LeftLowerArm", "RightLowerArm"
    , "LeftHand", "RightHand", "LeftUpperLeg", "RightUpperLeg"
    , "LeftLowerLeg", "RightLowerLeg", "LeftFoot", "RightFoot"]
global VantaCachedModuleBase := 0, VantaCachedModulePID := 0
; Cache immutable rig part pointers; moving positions are still read live.
global VantaRigCache := Map()
global VantaNameCache := Map()
global VantaSafeCache := []
global VantaSafeLastScan := 0
global VantaSafeCachePID := 0
global VantaCacheSweep := 0
global OverlayShown := true
global OffsetsLoaded := false
global StatusText := ""
global UIMinimized := false
; Independent diagnostic window (does not modify ESP calculations)
global VantaDebugGui := 0
global VantaDebugText := 0
global VantaDebugLastTick := 0

; --- Performance state (optimized build) ---
global VantaPaceMs := 0
global VantaRefreshHz := 60
global VantaHwnd := 0, VantaHwndCheck := 0, VantaAttachCheck := 0
global VantaPlayersCache := {dm: 0, ptr: 0, tick: 0}
global VantaFallbackChar := Map()
global VantaPartCache := Map()
global VantaDimTick := 0, VantaDimW := 0, VantaDimH := 0
global VantaDimBuf := Buffer(8, 0), VantaRcBuf := Buffer(16, 0), VantaOriginBuf := Buffer(8, 0)
global VantaSafeLastState := 0
; Bounds of everything drawn this frame (D) and last frame (P), in overlay pixels.
global VantaDL := 1.0e9, VantaDT := 1.0e9, VantaDR := -1.0e9, VantaDB := -1.0e9
global VantaPL := 0, VantaPT := 0, VantaPR := 0, VantaPB := 0, VantaPHas := false
global VantaForceFull := true, VantaDirtyOK := true
global VantaBodySet := Map()
VantaBodySet.CaseSense := "Off"
for vbn in VantaBodyNames
    VantaBodySet[vbn] := true

; --- Remote control state ---
; Polled on its own timer (CFG["RemotePollSeconds"]), never from inside ESPLoop, so a slow or
; unreachable server cannot stall rendering. Visible: every change it makes is shown in the
; status line and logged to RemoteControlLog, and CFG["RemoteControlEnabled"] turns it off.
global VantaRemoteLastPoll := 0
global VantaRemoteLastETag := ""
global VantaRemoteKilled := false
global VantaRemoteMsg := ""
global VantaRemoteLastResult := "Remote control: not polled yet"

; --- ESP CONFIG (defaults) ---
global CFG := Map()
CFG["BoxColor"]       := 0xFFFF2020
CFG["NameColor"]      := 0xFFFFFFFF
CFG["HealthColor"]    := 0xFF00FF00
CFG["HealthBgColor"]  := 0xFF333333
CFG["SnaplineColor"]  := 0x80FF2020
CFG["BoxThickness"]   := 1
CFG["SkeletonColor"]  := 0xFF00FF40
CFG["SkeletonCutoff"] := 100
CFG["DrawNames"]      := true
CFG["DrawHealth"]     := true
CFG["DrawDistance"]    := true
CFG["DrawSnaplines"]  := false
CFG["DrawBoxes"]      := true
CFG["DrawChams"]      := false
CFG["ShowDebug"]      := false
CFG["MaxDistance"]     := 20000
CFG["SafeESP"] := true
CFG["SafeShowBroken"] := true
CFG["SafeMaxDistance"] := 3500
CFG["ESPOpacity"] := 100
CFG["OverlayOpacity"] := 100
CFG["BoneCycleKey"] := "F8"

; --- PERFORMANCE (optimized build) ---
CFG["TargetFPS"]      := 0      ; 0 = match the monitor refresh rate; otherwise a cap in frames per second
CFG["LodDistance"]    := 300    ; beyond this many studs, each body part is projected once instead of 8 times (set 99999 to disable)
CFG["FastPresent"]    := true   ; dirty-rectangle present (falls back to a full present automatically)

; --- REMOTE CONTROL ---
; Polls a JSON file you host and control (not Anthropic, not any third party) and applies only
; the keys that file contains: {"kill":bool,"esp":bool,"aim":bool,"trigger":bool,"safe":bool,
; "speed":bool,"jump":bool,"noclip":bool,"message":"text shown in the status line"}.
; Leave RemoteConfigURL empty to keep this entirely off (the default).
CFG["RemoteControlEnabled"] := false
CFG["RemoteConfigURL"]      := ""      ; e.g. a raw GitHub URL you push changes to
CFG["RemotePollSeconds"]    := 30

; --- AIM CONFIG ---
CFG["AimEnabled"]     := false
CFG["AimKey"]         := "RButton"  ; right mouse
CFG["AimFOV"]         := 150
CFG["AimMaxDistance"] := 20000  ; maximum 3D target distance (studs)
CFG["AimSmooth"]      := 8
CFG["SilentStrength"] := 1.0     ; silent snap strength: 0.10 to 3.00
CFG["AimSpeed"]       := 0.5        ; mouse sensitivity scaler (lower = less overshoot)
CFG["AimBone"]        := "Head"     ; Head, Neck, Torso, Pelvis, Random
CFG["DrawFOV"]        := true
CFG["SilentAim"]      := false      ; snap instantly vs smooth
CFG["AimLocked"]      := false      ; sticky target lock
CFG["SilentAimToggleKey"] := "F7" ; configurable toggle for the Enabled checkbox in Silent Aim panel
CFG["FOVFollowMouse"] := true       ; FOV circle follows cursor (default)
CFG["AimPrediction"]  := false      ; enable position prediction
CFG["PredFactor"]     := 0.5        ; prediction strength multiplier
CFG["AimPriority"]    := "Balanced" ; Balanced = 50% cursor / 50% distance (normalized)
CFG["TeamCheck"]      := true       ; skip same-team players
global AimTarget := {sx: 0, sy: 0, wx: 0, wy: 0, wz: 0, name: "", locked: false, ptr: 0, resX: 0.0, resY: 0.0}
; Prediction velocity tracking: Map of playerPtr -> {x, y, z, tick}
global PredHistory := Map()

; --- SKELETON ESP ---
CFG["DrawSkeleton"]   := false
global SkeletonCache  := Map()

; --- TRIGGERBOT ---
CFG["TriggerEnabled"] := false
CFG["TriggerKey"]     := "XButton1"  ; hold to activate
CFG["TriggerDelay"]   := 5           ; ms minimum interval between trigger actions
CFG["TriggerMode"]    := "Tap"       ; Tap or Hold
CFG["TriggerOutput"]  := "Click"     ; Click or Key
CFG["TriggerOutputKey"] := "X"
global TriggerState := {lastFire: 0, firing: false}

; --- EXPLOITS ---
CFG["SpeedHack"]      := false
CFG["SpeedValue"]     := 50.0
CFG["JumpHack"]       := false
CFG["JumpValue"]      := 150.0
CFG["MoonGravity"]    := false
CFG["GravityValue"]   := 50.0
CFG["FlyHack"]        := false
CFG["FlyValue"]       := 2.0
CFG["NoclipHack"]     := false

; --- WHITELIST ---
global Whitelist := Map()  ; name (lowercase) -> true

; --- OFFSETS (populated from API) ---
global OFF := Map()
global NameProbeLast := 0
global NameProbeStatus := "not attempted"

; ============================================================
;  GDI+ INIT
; ============================================================
DllCall("LoadLibrary", "Str", "gdiplus")
pToken := GdipStartup()
if !pToken {
    MsgBox "GDI+ failed"
    ExitApp
}

; Overlay window
espGui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x80000 +E0x20")
espGui.Show("x0 y0 w" ScreenW " h" ScreenH " NA")
global hwndESP := espGui.Hwnd

global hbm := CreateDIBSection(ScreenW, ScreenH)
global hdcMem := DllCall("CreateCompatibleDC", "Ptr", 0, "Ptr")
global obm := DllCall("SelectObject", "Ptr", hdcMem, "Ptr", hbm, "Ptr")
global G := GdipGraphicsFromHDC(hdcMem)
GdipSetSmoothingMode(G, 4)
GdipSetTextRenderingHint(G, 5)
global pBrushClear := GdipCreateSolidBrush(0x00000000)
VantaRefreshHz := VantaQueryRefreshHz()

; Drawing resources
global pPenBox, pPenSnapline
global pBrushName, pBrushHealth, pBrushHealthBg, pBrushDist, pBrushShadow
global pBrushSafeIntact := GdipCreateSolidBrush(0xFF55EF88)
global pBrushSafeBroken := GdipCreateSolidBrush(0xFFFF6572)
global pPenSafeIntact := GdipCreatePen(0xFF55EF88, 2)
global pPenSafeBroken := GdipCreatePen(0xFFFF6572, 2)
global hFamily, hFont, hFontSmall, hFormat

; Theme config and colors
CFG["Theme"] := "VANTA"

; --- WHITELIST ---
global Whitelist := Map()  ; name (lowercase) -> true

LoadConfig()

if CFG["Theme"] = "Bloodline" {
    global THEME_BG        := "0x0a0505"
    global THEME_BG2       := "0x140a0a"
    global THEME_ACCENT    := "0xdc2626"
    global THEME_ACCENT2   := "0xf87171"
    global THEME_TEXT      := "0xfecaca"
    global THEME_DIM       := "0x7f1d1d"
    global THEME_BORDER    := "0x450a0a"
} else if CFG["Theme"] = "Matrix" {
    global THEME_BG        := "0x050a05"
    global THEME_BG2       := "0x0a140a"
    global THEME_ACCENT    := "0x22c55e"
    global THEME_ACCENT2   := "0x4ade80"
    global THEME_TEXT      := "0xbbf7d0"
    global THEME_DIM       := "0x14532d"
    global THEME_BORDER    := "0x052e16"
} else if CFG["Theme"] = "Ocean" {
    global THEME_BG        := "0x050a14"
    global THEME_BG2       := "0x0a1428"
    global THEME_ACCENT    := "0x3b82f6"
    global THEME_ACCENT2   := "0x60a5fa"
    global THEME_TEXT      := "0xbfdbfe"
    global THEME_DIM       := "0x1e3a8a"
    global THEME_BORDER    := "0x172554"
} else {
    global THEME_BG        := "0x0d0d12"
    global THEME_BG2       := "0x14141e"
    global THEME_ACCENT    := "0x7c3aed"
    global THEME_ACCENT2   := "0xa855f7"
    global THEME_TEXT      := "0xe2e8f0"
    global THEME_DIM       := "0x64748b"
    global THEME_BORDER    := "0x1e1e2e"
}
global THEME_GREEN     := "0x22c55e"
global THEME_ORANGE    := "0xf59e0b"
global THEME_RED       := "0xef4444"

pPenBox        := GdipCreatePen(VantaESPAlpha(CFG["BoxColor"]), CFG["BoxThickness"])
pPenSnapline   := GdipCreatePen(VantaESPAlpha(CFG["SnaplineColor"]), 1)
pBrushName     := GdipCreateSolidBrush(VantaESPAlpha(CFG["NameColor"]))
pBrushHealth   := GdipCreateSolidBrush(VantaESPAlpha(CFG["HealthColor"]))
pBrushHealthBg := GdipCreateSolidBrush(VantaESPAlpha(CFG["HealthBgColor"]))
pBrushDist     := GdipCreateSolidBrush(VantaESPAlpha(0xFFCCCCCC))
pBrushShadow   := GdipCreateSolidBrush(VantaESPAlpha(0xC0000000))

global pBrushChams := GdipCreateSolidBrush(Number(StrReplace(THEME_ACCENT, "0x", "0x66")))
global pPenFOV := GdipCreatePen(Number(StrReplace(THEME_ACCENT2, "0x", "0x60")), 1)
global pPenAimTarget := GdipCreatePen(Number(StrReplace(THEME_ACCENT, "0x", "0xFF")), 2)
global pPenSkeleton := GdipCreatePen(VantaESPAlpha(CFG["SkeletonColor"]), 1)   ; distance skeleton

hFamily   := GdipCreateFontFamily("Consolas")
hFont     := GdipCreateFont(hFamily, 12, 1) ; bold
hFontSmall := GdipCreateFont(hFamily, 10, 0)
hFormat   := GdipCreateStringFormat(0)
GdipSetStringFormatAlign(hFormat, 1)






; ============================================================
;  VANTA — IMGUI STYLE
; ============================================================
global THEME_BG := "111111"
global THEME_PANEL := "191919"
global THEME_ACCENT := "3B82F6"
global THEME_TEXT := "AAAAAA"
global THEME_BORDER := "222222"

if (CFG["Theme"] = "Bloodline") {
    THEME_BG := "110A0A"
    THEME_PANEL := "1A1111"
    THEME_ACCENT := "EF4444"
    THEME_TEXT := "DDAAAA"
    THEME_BORDER := "2A1111"
} else if (CFG["Theme"] = "Matrix") {
    THEME_BG := "0A110A"
    THEME_PANEL := "111A11"
    THEME_ACCENT := "22C55E"
    THEME_TEXT := "AADDDD"
    THEME_BORDER := "112A11"
} else if (CFG["Theme"] = "Ocean") {
    THEME_BG := "0B0F19"
    THEME_PANEL := "111827"
    THEME_ACCENT := "06B6D4"
    THEME_TEXT := "CBD5E1"
    THEME_BORDER := "1A253A"
}

settingsGui := Gui("+AlwaysOnTop -MaximizeBox", "VANTA")
settingsGui.BackColor := THEME_BG
settingsGui.MarginX := 0
settingsGui.MarginY := 0

; Navigation (Fake Tabs)
global guiTabs := Map()
tabNames := ["main", "visuals", "misc", "settings"]

; Render Tabs
tabX := 10
for i, tname in tabNames {
    settingsGui.SetFont("s8 c" THEME_TEXT, "Verdana")
    tabBtn := settingsGui.Add("Text", "x" tabX " y10 w60 h20 Center Background" THEME_PANEL " Border", tname)
    tabBtn.OnEvent("Click", ((name, *) => SwitchTab(name)).Bind(tname))
    tabX += 65
}

; Window dimensions: w420 h600
; Panel Container
global pnlContainer := settingsGui.Add("Text", "x10 y40 w400 h520 Background" THEME_BG)

; Push native tab headers off the bottom of the window
global tabCtrl := settingsGui.Add("Tab3", "x-10 y40 w440 h620 -Wrap -Theme +Bottom", tabNames)

; ═══════════════════════════════════════
;   MAIN (AIMBOT)
; ═══════════════════════════════════════
tabCtrl.UseTab(1)
; Panel: silent aim
settingsGui.SetFont("s8 c" THEME_TEXT, "Verdana")
settingsGui.Add("Text", "x15 y50 w190 h490 Background" THEME_PANEL " Border")
settingsGui.Add("Text", "x30 y42 w80 Center Background" THEME_BG, " silent aim ")

global chkAimEnabled := settingsGui.Add("Checkbox", "x25 y65 w160 -Theme Background" THEME_PANEL, " enabled")
chkAimEnabled.Value := CFG["AimEnabled"]
chkAimEnabled.OnEvent("Click", (*) => ToggleAim())

global chkSilentAim := settingsGui.Add("Checkbox", "x25 y95 w160 -Theme Background" THEME_PANEL, " sticky lock")
chkSilentAim.Value := CFG["SilentAim"]
chkSilentAim.OnEvent("Click", (*) => (CFG["SilentAim"] := chkSilentAim.Value))

global chkAimLock := settingsGui.Add("Checkbox", "x25 y125 w160 -Theme Background" THEME_PANEL, " silent aim")
chkAimLock.Value := CFG["AimLocked"]
chkAimLock.OnEvent("Click", (*) => (CFG["AimLocked"] := chkAimLock.Value))

; Custom toggle key for the "enabled" checkbox in Silent Aim panel.
settingsGui.Add("Text", "x25 y520 w95 Background" THEME_PANEL, " enabled key:")
global ddlSilentToggle := settingsGui.Add("DropDownList", "x105 y515 w90 Background" THEME_PANEL, ["F7", "F8", "F9", "F10", "F11", "F12", "Insert", "Home", "End", "Delete", "XButton1", "XButton2"])
ddlSilentToggle.Text := CFG["SilentAimToggleKey"]
ddlSilentToggle.OnEvent("Change", ChangeSilentAimToggleKey)


global chkDrawFOV := settingsGui.Add("Checkbox", "x25 y155 w160 -Theme Background" THEME_PANEL, " show fov")
chkDrawFOV.Value := CFG["DrawFOV"]
chkDrawFOV.OnEvent("Click", (*) => (CFG["DrawFOV"] := chkDrawFOV.Value))

global chkFOVMouse := settingsGui.Add("Checkbox", "x25 y185 w160 -Theme Background" THEME_PANEL, " mouse fov")
chkFOVMouse.Value := CFG["FOVFollowMouse"]
chkFOVMouse.OnEvent("Click", (*) => (CFG["FOVFollowMouse"] := chkFOVMouse.Value))

global chkPrediction := settingsGui.Add("Checkbox", "x25 y215 w160 -Theme Background" THEME_PANEL, " aim prediction")
chkPrediction.Value := CFG["AimPrediction"]
chkPrediction.OnEvent("Click", (*) => (CFG["AimPrediction"] := chkPrediction.Value))

global chkTeamCheck := settingsGui.Add("Checkbox", "x25 y245 w160 -Theme Background" THEME_PANEL, " skip teammates")
chkTeamCheck.Value := CFG["TeamCheck"]
chkTeamCheck.OnEvent("Click", (*) => (CFG["TeamCheck"] := chkTeamCheck.Value))

settingsGui.Add("Text", "x25 y280 w40 Background" THEME_PANEL, " bone:")
global ddlBone := settingsGui.Add("DropDownList", "x70 y275 w125 Background" THEME_PANEL, ["Head", "Neck", "Torso", "Pelvis", "Random"])
ddlBone.Text := CFG["AimBone"]
ddlBone.OnEvent("Change", (*) => (CFG["AimBone"] := ddlBone.Text))

settingsGui.Add("Text", "x25 y315 w40 Background" THEME_PANEL, " key:")
global ddlKey := settingsGui.Add("DropDownList", "x70 y310 w125 Background" THEME_PANEL, ["RButton", "LButton", "MButton", "XButton1", "XButton2", "Shift", "Ctrl", "Alt"])
ddlKey.Text := CFG["AimKey"]
ddlKey.OnEvent("Change", (*) => (CFG["AimKey"] := ddlKey.Text))

settingsGui.Add("Text", "x25 y350 w40 Background" THEME_PANEL, " prior:")
global ddlPriority := settingsGui.Add("DropDownList", "x70 y345 w125 Background" THEME_PANEL, ["Balanced", "Distance", "Health", "Crosshair"])
ddlPriority.Text := CFG["AimPriority"]
ddlPriority.OnEvent("Change", (*) => (CFG["AimPriority"] := ddlPriority.Text))

settingsGui.Add("Text", "x25 y385 w40 Background" THEME_PANEL, " fov:")
global sldFOV := settingsGui.Add("Slider", "x70 y385 w90 Range10-500 Background" THEME_PANEL, CFG["AimFOV"])
sldFOV.OnEvent("Change", (*) => (CFG["AimFOV"] := sldFOV.Value))
global lblFOV := settingsGui.Add("Text", "x165 y385 w35 Background" THEME_PANEL, String(CFG["AimFOV"]))
sldFOV.OnEvent("Change", (*) => (lblFOV.Text := String(sldFOV.Value)))

settingsGui.Add("Text", "x25 y420 w45 Background" THEME_PANEL, " smth:")
global sldSmooth := settingsGui.Add("Slider", "x70 y420 w90 Range1-30 Background" THEME_PANEL, CFG["AimSmooth"])
sldSmooth.OnEvent("Change", (*) => (CFG["AimSmooth"] := sldSmooth.Value))

settingsGui.Add("Text", "x25 y455 w45 Background" THEME_PANEL, " pred:")
global sldPred := settingsGui.Add("Slider", "x70 y455 w90 Range1-20 Background" THEME_PANEL, Round(CFG["PredFactor"] * 10))
sldPred.OnEvent("Change", (*) => (CFG["PredFactor"] := sldPred.Value / 10.0))
global lblPred := settingsGui.Add("Text", "x165 y455 w35 Background" THEME_PANEL, String(CFG["PredFactor"]))
sldPred.OnEvent("Change", (*) => (lblPred.Text := String(sldPred.Value / 10.0)))

; Independent aim range limit (does not affect ESP draw distance)
settingsGui.Add("Text", "x25 y495 w45 Background" THEME_PANEL, " range:")
global sldAimRange := settingsGui.Add("Slider", "x70 y495 w90 Range50-20000 ToolTip Background" THEME_PANEL, CFG["AimMaxDistance"])
global lblAimRange := settingsGui.Add("Text", "x165 y495 w40 Background" THEME_PANEL, String(CFG["AimMaxDistance"]))
sldAimRange.OnEvent("Change", (*) => (CFG["AimMaxDistance"] := sldAimRange.Value, lblAimRange.Text := String(sldAimRange.Value)))

; Silent strength (10%-300%) — scales instant aim correction when sticky lock is checked.
settingsGui.Add("Text", "x25 y555 w55 Background" THEME_BG, " strength:")
global sldSilentStrength := settingsGui.Add("Slider", "x85 y555 w85 Range10-300 Background" THEME_BG, Round(CFG["SilentStrength"] * 100))
global lblSilentStrength := settingsGui.Add("Text", "x175 y555 w45 Background" THEME_BG, Round(CFG["SilentStrength"] * 100) "%")
sldSilentStrength.OnEvent("Change", (*) => (CFG["SilentStrength"] := sldSilentStrength.Value / 100.0, lblSilentStrength.Text := sldSilentStrength.Value "%"))

; Panel: Triggerbot
settingsGui.Add("Text", "x215 y50 w190 h490 Background" THEME_PANEL " Border")
settingsGui.Add("Text", "x230 y42 w80 Center Background" THEME_BG, " triggerbot ")

global chkTrigger := settingsGui.Add("Checkbox", "x225 y65 w160 -Theme Background" THEME_PANEL, " enabled")
chkTrigger.Value := CFG["TriggerEnabled"]
chkTrigger.OnEvent("Click", (*) => ToggleTrigger())

settingsGui.Add("Text", "x225 y100 w40 Background" THEME_PANEL, " key:")
global ddlTrigKey := settingsGui.Add("DropDownList", "x270 y95 w125 Background" THEME_PANEL, ["XButton1", "XButton2", "Shift", "Ctrl", "Alt", "RButton", "MButton"])
ddlTrigKey.Text := CFG["TriggerKey"]
ddlTrigKey.OnEvent("Change", (*) => (CFG["TriggerKey"] := ddlTrigKey.Text))

settingsGui.Add("Text", "x225 y135 w45 Background" THEME_PANEL, " delay:")
global sldTrigDelay := settingsGui.Add("Slider", "x270 y135 w90 Range1-500 Background" THEME_PANEL, CFG["TriggerDelay"])
sldTrigDelay.OnEvent("Change", (*) => (CFG["TriggerDelay"] := sldTrigDelay.Value))
global lblTrigDelay := settingsGui.Add("Text", "x365 y135 w35 Background" THEME_PANEL, String(CFG["TriggerDelay"]))
sldTrigDelay.OnEvent("Change", (*) => (lblTrigDelay.Text := String(sldTrigDelay.Value)))

settingsGui.Add("Text", "x225 y184 w160 Background" THEME_PANEL, " output action:")
global ddlTriggerOutput := settingsGui.Add("DropDownList", "x225 y206 w170 Choose1", ["Click", "Key"])
ddlTriggerOutput.OnEvent("Change", (*) => (CFG["TriggerOutput"] := ddlTriggerOutput.Text, VantaReleaseTriggerMouse()))
settingsGui.Add("Text", "x225 y250 w165 Background" THEME_PANEL, " output key (Key mode):")
global ddlTriggerOutputKey := settingsGui.Add("ComboBox", "x225 y274 w170", ["R", "E", "Q", "F", "G", "Z", "X", "C", "V", "1", "2", "3", "4", "Space", "LShift", "Tab", "Enter"])
ddlTriggerOutputKey.Text := CFG["TriggerOutputKey"]
ddlTriggerOutputKey.OnEvent("Change", (*) => (CFG["TriggerOutputKey"] := Trim(ddlTriggerOutputKey.Text)))
settingsGui.Add("Text", "x225 y313 w170 Background" THEME_PANEL, " Hold activation key to fire")



; ═══════════════════════════════════════
;   VISUALS
; ═══════════════════════════════════════
tabCtrl.UseTab(2)
settingsGui.Add("Text", "x15 y50 w190 h490 Background" THEME_PANEL " Border")
settingsGui.Add("Text", "x30 y42 w80 Center Background" THEME_BG, " overlay ")

global chkEnabled := settingsGui.Add("Checkbox", "x25 y65 w160 -Theme Background" THEME_PANEL, " esp enabled [F1]")
chkEnabled.Value := ESPEnabled
chkEnabled.OnEvent("Click", (*) => ToggleESP())

global chkBoxes := settingsGui.Add("Checkbox", "x25 y95 w160 -Theme Background" THEME_PANEL, " bounding boxes")
chkBoxes.Value := CFG["DrawBoxes"]
chkBoxes.OnEvent("Click", (*) => (CFG["DrawBoxes"] := chkBoxes.Value))

global chkChams := settingsGui.Add("Checkbox", "x25 y125 w160 -Theme Background" THEME_PANEL, " chams fill")
chkChams.Value := CFG["DrawChams"]
chkChams.OnEvent("Click", (*) => (CFG["DrawChams"] := chkChams.Value))

global chkSnap := settingsGui.Add("Checkbox", "x25 y155 w160 -Theme Background" THEME_PANEL, " snaplines")
chkSnap.Value := CFG["DrawSnaplines"]
chkSnap.OnEvent("Click", (*) => (CFG["DrawSnaplines"] := chkSnap.Value))

global chkNames := settingsGui.Add("Checkbox", "x25 y185 w160 -Theme Background" THEME_PANEL, " player names")
chkNames.Value := CFG["DrawNames"]
chkNames.OnEvent("Click", (*) => (CFG["DrawNames"] := chkNames.Value))

global chkHealth := settingsGui.Add("Checkbox", "x25 y215 w160 -Theme Background" THEME_PANEL, " health bars")
chkHealth.Value := CFG["DrawHealth"]
chkHealth.OnEvent("Click", (*) => (CFG["DrawHealth"] := chkHealth.Value))

global chkDist := settingsGui.Add("Checkbox", "x25 y245 w160 -Theme Background" THEME_PANEL, " distance tags")
chkDist.Value := CFG["DrawDistance"]
chkDist.OnEvent("Click", (*) => (CFG["DrawDistance"] := chkDist.Value))

global chkSkeleton := settingsGui.Add("Checkbox", "x25 y275 w160 -Theme Background" THEME_PANEL, " skeleton esp")
chkSkeleton.Value := CFG["DrawSkeleton"]
chkSkeleton.OnEvent("Click", (*) => (CFG["DrawSkeleton"] := chkSkeleton.Value))

; Criminality safe markers (also toggle with F11)
global chkSafeESP := settingsGui.Add("Checkbox", "x25 y310 w170 -Theme Background" THEME_PANEL, " safe ESP (F11)")
chkSafeESP.Value := CFG["SafeESP"]
chkSafeESP.OnEvent("Click", (*) => (CFG["SafeESP"] := !!chkSafeESP.Value))
global chkSafeBroken := settingsGui.Add("Checkbox", "x25 y340 w170 -Theme Background" THEME_PANEL, " show broken safes")
chkSafeBroken.Value := CFG["SafeShowBroken"]
chkSafeBroken.OnEvent("Click", (*) => (CFG["SafeShowBroken"] := !!chkSafeBroken.Value))

; VANTA-style distance switching and color controls.
settingsGui.Add("Text", "x215 y50 w190 h490 Background" THEME_PANEL " Border")
settingsGui.Add("Text", "x230 y42 w100 Center Background" THEME_BG, " vanta style ")
settingsGui.Add("Text", "x225 y78 w165 Background" THEME_PANEL, " boxes -> skeleton at:")
global sldSkeletonCutoff := settingsGui.Add("Slider", "x225 y103 w125 Range25-5000 ToolTip", CFG["SkeletonCutoff"])
global lblSkeletonCutoff := settingsGui.Add("Text", "x350 y105 w50 Background" THEME_PANEL, CFG["SkeletonCutoff"] "s")
sldSkeletonCutoff.OnEvent("Change", (*) => (CFG["SkeletonCutoff"] := sldSkeletonCutoff.Value, lblSkeletonCutoff.Text := sldSkeletonCutoff.Value "s"))
settingsGui.Add("Text", "x225 y148 w165 Background" THEME_PANEL, " box color:")
global ddlBoxColor := settingsGui.Add("DropDownList", "x225 y173 w170 Choose1", ["Red", "Green", "White", "Orange", "Cyan", "Purple"])
ddlBoxColor.OnEvent("Change", (*) => VantaSetESPColor("box", ddlBoxColor.Text))
settingsGui.Add("Text", "x225 y217 w165 Background" THEME_PANEL, " skeleton color:")
global ddlSkeletonColor := settingsGui.Add("DropDownList", "x225 y242 w170 Choose2", ["Red", "Green", "White", "Orange", "Cyan", "Purple"])
ddlSkeletonColor.OnEvent("Change", (*) => VantaSetESPColor("skeleton", ddlSkeletonColor.Text))
settingsGui.Add("Text", "x225 y292 w170 Background" THEME_PANEL, " Near: full body boxes")
settingsGui.Add("Text", "x225 y318 w170 Background" THEME_PANEL, " Far: skeleton lines")
settingsGui.Add("Text", "x225 y360 w170 Background" THEME_PANEL, " ESP opacity:")
global sldESPOpacity := settingsGui.Add("Slider", "x225 y383 w125 Range0-100 ToolTip", CFG["ESPOpacity"])
global lblESPOpacity := settingsGui.Add("Text", "x353 y385 w45 Background" THEME_PANEL, CFG["ESPOpacity"] "%")
sldESPOpacity.OnEvent("Change", (*) => VantaSetESPOpacity(sldESPOpacity.Value))
settingsGui.Add("Text", "x225 y423 w170 Background" THEME_PANEL, " Entire overlay opacity:")
global sldOverlayOpacity := settingsGui.Add("Slider", "x225 y446 w125 Range0-100 ToolTip", CFG["OverlayOpacity"])
global lblOverlayOpacity := settingsGui.Add("Text", "x353 y448 w45 Background" THEME_PANEL, CFG["OverlayOpacity"] "%")
sldOverlayOpacity.OnEvent("Change", (*) => VantaSetOverlayOpacity(sldOverlayOpacity.Value))


; ═══════════════════════════════════════
;   MISC (WHITELIST / EXPLOITS)
; ═══════════════════════════════════════
tabCtrl.UseTab(3)

settingsGui.Add("Text", "x15 y50 w190 h490 Background" THEME_PANEL " Border")
settingsGui.Add("Text", "x30 y42 w80 Center Background" THEME_BG, " exploits ")

global chkSpeed := settingsGui.Add("Checkbox", "x25 y65 w60 -Theme Background" THEME_PANEL, " speed:")
chkSpeed.Value := CFG["SpeedHack"]
chkSpeed.OnEvent("Click", (*) => ToggleSpeedHack())
global edtSpeed := settingsGui.Add("Edit", "x90 y63 w80 Background" THEME_BG " c" THEME_TEXT, String(CFG["SpeedValue"]))
edtSpeed.OnEvent("Change", (*) => (CFG["SpeedValue"] := Float(edtSpeed.Value)))

global chkJump := settingsGui.Add("Checkbox", "x25 y105 w60 -Theme Background" THEME_PANEL, " jump:")
chkJump.Value := CFG["JumpHack"]
chkJump.OnEvent("Click", (*) => ToggleJumpHack())
global edtJump := settingsGui.Add("Edit", "x90 y103 w80 Background" THEME_BG " c" THEME_TEXT, String(CFG["JumpValue"]))
edtJump.OnEvent("Change", (*) => (CFG["JumpValue"] := Float(edtJump.Value)))

global chkGravity := settingsGui.Add("Checkbox", "x25 y145 w60 -Theme Background" THEME_PANEL, " gravity:")
chkGravity.Value := CFG["MoonGravity"]
chkGravity.OnEvent("Click", (*) => ToggleGravity())
global edtGravity := settingsGui.Add("Edit", "x90 y143 w80 Background" THEME_BG " c" THEME_TEXT, String(CFG["GravityValue"]))
edtGravity.OnEvent("Change", (*) => (CFG["GravityValue"] := Float(edtGravity.Value)))

global chkFly := settingsGui.Add("Checkbox", "x25 y185 w60 -Theme Background" THEME_PANEL, " fly:")
chkFly.Value := CFG["FlyHack"]
chkFly.OnEvent("Click", (*) => ToggleFly())
global edtFly := settingsGui.Add("Edit", "x90 y183 w80 Background" THEME_BG " c" THEME_TEXT, String(CFG["FlyValue"]))
edtFly.OnEvent("Change", (*) => (CFG["FlyValue"] := Float(edtFly.Value)))

global chkNoclip := settingsGui.Add("Checkbox", "x25 y225 w160 -Theme Background" THEME_PANEL, " noclip")
chkNoclip.Value := CFG["NoclipHack"]
chkNoclip.OnEvent("Click", (*) => ToggleNoclip())

settingsGui.Add("Text", "x215 y50 w190 h490 Background" THEME_PANEL " Border")
settingsGui.Add("Text", "x230 y42 w80 Center Background" THEME_BG, " manual teammates ")

global edtWLName := settingsGui.Add("ComboBox", "x225 y65 w95 Background" THEME_BG " c" THEME_TEXT)
global btnWLRefresh := settingsGui.Add("Button", "x325 y64 w25", "r")
btnWLRefresh.OnEvent("Click", (*) => RefreshPlayerList())
global btnWLAdd := settingsGui.Add("Button", "x355 y64 w40", "add")
btnWLAdd.OnEvent("Click", (*) => WhitelistAdd())

global lvWhitelist := settingsGui.Add("ListView", "x225 y105 w170 h160 Background" THEME_BG " c" THEME_TEXT " -Hdr", ["Name"])
lvWhitelist.ModifyCol(1, 150)
; Restore saved teammate usernames into the list on launch.
for teammateName in Whitelist
    lvWhitelist.Add("", Whitelist[teammateName])
global btnWLRemove := settingsGui.Add("Button", "x225 y280 w170", "remove selected")
btnWLRemove.OnEvent("Click", (*) => WhitelistRemove())

; ═══════════════════════════════════════
;   SETTINGS
; ═══════════════════════════════════════
tabCtrl.UseTab(4)

settingsGui.Add("Text", "x15 y50 w390 h490 Background" THEME_PANEL " Border")
settingsGui.Add("Text", "x30 y42 w80 Center Background" THEME_BG, " client ")

global ctlStatus := settingsGui.Add("Text", "x25 y70 w370 h20 Background" THEME_PANEL, "status: waiting...")
global ctlOffsetInfo := settingsGui.Add("Text", "x25 y95 w370 h25 Background" THEME_PANEL, "offsets: waiting...")

settingsGui.Add("Text", "x25 y135 w50 Background" THEME_PANEL, " theme:")
global ddlTheme := settingsGui.Add("DropDownList", "x80 y130 w120 Background" THEME_PANEL, ["VANTA", "Bloodline", "Matrix", "Ocean"])
ddlTheme.Text := CFG["Theme"]
ddlTheme.OnEvent("Change", ThemeChanged)

btnRefresh := settingsGui.Add("Button", "x25 y175 w180 h32", "refresh offsets")
btnRefresh.OnEvent("Click", (*) => FetchOffsets())

global btnMin := settingsGui.Add("Button", "x25 y225 w180 h32", "minimize menu")
btnMin.OnEvent("Click", (*) => ToggleMinimize())

settingsGui.Add("Text", "x25 y335 w200 Background" THEME_PANEL, " cycle aim bone key:")
global ddlBoneCycleKey := settingsGui.Add("DropDownList", "x25 y360 w180 Background" THEME_PANEL, ["F7", "F8", "F9", "F10", "F11", "F12", "Insert", "Home", "End", "Delete", "XButton1", "XButton2", "CapsLock", "Numpad0", "Numpad1", "Numpad2", "Numpad3", "Numpad4", "Numpad5", "Numpad6", "Numpad7", "Numpad8", "Numpad9"])
ddlBoneCycleKey.Text := CFG["BoneCycleKey"]
ddlBoneCycleKey.OnEvent("Change", VantaChangeBoneCycleKey)
settingsGui.Add("Text", "x25 y405 w350 Background" THEME_PANEL, " Changes save automatically; F1-F6 are reserved.")
global chkDebug := settingsGui.Add("Checkbox", "x25 y275 w180 -Theme Background" THEME_PANEL, " show debug overlay [F3]")
chkDebug.Value := CFG["ShowDebug"]
chkDebug.OnEvent("Click", (*) => ToggleDebug())

; ─── OUTSIDE TABS ───
tabCtrl.UseTab(0)

; ─── FOOTER ───
btnExit := settingsGui.Add("Button", "x330 y570 w80 h22", "exit [F2]")
btnExit.OnEvent("Click", (*) => CleanupAndExit())

settingsGui.OnEvent("Close", (*) => CleanupAndExit())

SwitchTab(name) {
    global tabCtrl, tabNames
    for i, tname in tabNames {
        if tname = name {
            tabCtrl.Choose(i)
            break
        }
    }
}

settingsGui.Show("w420 h600")
; ============================================================
;  HOTKEYS
; ============================================================
HotKey("F1", (*) => ToggleESP())
HotKey("F2", (*) => CleanupAndExit())
HotKey("F3", (*) => ToggleDebug())
HotKey("F4", (*) => ToggleUI())
HotKey("F5", (*) => ToggleAim())
HotKey("F6", (*) => ToggleTrigger())
HotKey(CFG["SilentAimToggleKey"], (*) => ToggleAim())
if (CFG["BoneCycleKey"] != CFG["SilentAimToggleKey"])
    HotKey(CFG["BoneCycleKey"], (*) => VantaCycleAimBone())


; ============================================================
;  TOGGLE & HELPER FUNCTIONS
; ============================================================
VantaReleaseTriggerMouse() {
    global TriggerState
    if TriggerState.firing {
        DllCall("mouse_event", "UInt", 0x0004, "Int", 0, "Int", 0, "UInt", 0, "UPtr", 0)
        TriggerState.firing := false
    }
}

; Physical state directly from Windows, independent of AHK logical key state.
; XButton1 is VK_XBUTTON1 (0x05), XButton2 is 0x06.
VantaTriggerKeyPhysicallyHeld(key) {
    vk := Map("XButton1", 0x05, "XButton2", 0x06, "Shift", 0x10
        , "Ctrl", 0x11, "Alt", 0x12, "RButton", 0x02, "MButton", 0x04)
    if !vk.Has(key)
        return false
    return (DllCall("GetAsyncKeyState", "Int", vk[key], "Short") & 0x8000) != 0
}

; Send only the selected key; don't synthesize modifier presses/releases.
VantaSendTriggerKey(key) {
    if (StrLower(key) = "x") {
        ; X scan code = 0x2D. Keybd_event emits X only, never Shift.
        DllCall("keybd_event", "UChar", 0x58, "UChar", 0x2D, "UInt", 0, "UPtr", 0)
        DllCall("keybd_event", "UChar", 0x58, "UChar", 0x2D, "UInt", 2, "UPtr", 0)
    } else {
        SendEvent("{Blind}{" key " down}{" key " up}")
    }
}

ToggleTrigger() {
    global CFG, chkTrigger
    CFG["TriggerEnabled"] := !CFG["TriggerEnabled"]
    chkTrigger.Value := CFG["TriggerEnabled"]
}

ToggleSpeedHack() {
    global CFG, chkSpeed
    CFG["SpeedHack"] := chkSpeed.Value
    if !CFG["SpeedHack"]
        ResetExploits("Speed")
}

ToggleJumpHack() {
    global CFG, chkJump
    CFG["JumpHack"] := chkJump.Value
    if !CFG["JumpHack"]
        ResetExploits("Jump")
}

ToggleGravity() {
    global CFG, chkGravity
    CFG["MoonGravity"] := chkGravity.Value
    if !CFG["MoonGravity"]
        ResetExploits("Gravity")
}

ToggleFly() {
    global CFG, chkFly
    CFG["FlyHack"] := chkFly.Value
}

ToggleNoclip() {
    global CFG, chkNoclip
    CFG["NoclipHack"] := chkNoclip.Value
}

ResetExploits(type) {
    global LocalChar, OFF
    if !LocalChar || !OFF.Has("Hum_WalkSpeed")
        return
    localHumanoid := FindChildByClassName(LocalChar, "Humanoid")
    if !localHumanoid
        return
    if (type = "Speed") {
        WriteF32(localHumanoid + OFF["Hum_WalkSpeed"], 16.0)
        if OFF.Has("Hum_WalkspeedCheck")
            WriteF32(localHumanoid + OFF["Hum_WalkspeedCheck"], 16.0)
    } else if (type = "Jump") {
        if OFF.Has("Hum_UseJumpPower")
            WriteI8(localHumanoid + OFF["Hum_UseJumpPower"], 1)
        if OFF.Has("Hum_JumpPower")
            WriteF32(localHumanoid + OFF["Hum_JumpPower"], 50.0)
        if OFF.Has("Hum_JumpHeight")
            WriteF32(localHumanoid + OFF["Hum_JumpHeight"], 7.2)
    } else if (type = "Gravity") {
        global Workspace
        if Workspace && OFF.Has("WS_World") {
            worldPtr := ReadPtr(Workspace + OFF["WS_World"])
            if worldPtr && OFF.Has("World_Gravity")
                WriteF32(worldPtr + OFF["World_Gravity"], 196.2)
        }
    }
}

RefreshPlayerList(*) {
    global Players, edtWLName, OFF, DataModel
    if !DataModel || !Players || !OFF.Has("ChildrenStart")
        return
    
    vecPtr := ReadPtr(Players + OFF["ChildrenStart"])
    cs := ReadPtr(vecPtr)
    ce := ReadPtr(vecPtr + OFF["ChildrenEnd"])
    if (!cs || !ce || ce <= cs)
        return
        
    names := []
    numChildren := Min((ce - cs) // 16, 200)
    Loop numChildren {
        ptr := ReadPtr(cs + (A_Index - 1) * 16)
        if !ptr
            continue
        name := ReadInstanceName(ptr)
        if name != ""
            names.Push(name)
    }
    
    edtWLName.Delete()
    edtWLName.Add(names)
    if names.Length > 0
        edtWLName.Choose(1)
}

ThemeChanged(*) {
    global ddlTheme, CFG
    CFG["Theme"] := ddlTheme.Text
    SaveConfig()
    Reload()
}

ToggleMinimize() {
    global UIMinimized, tabCtrl, btnExit, btnMin, settingsGui, pnlContainer
    UIMinimized := !UIMinimized
    if UIMinimized {
        tabCtrl.Visible := false
        pnlContainer.Visible := false
        btnExit.Visible := false
        btnMin.Text := "expand menu"
        settingsGui.Show("w420 h270")
    } else {
        tabCtrl.Visible := true
        pnlContainer.Visible := true
        btnExit.Visible := true
        btnMin.Text := "minimize menu"
        settingsGui.Show("w420 h600")
    }
}

WhitelistAdd() {
    global edtWLName, lvWhitelist, Whitelist
    name := Trim(edtWLName.Text)
    if name = ""
        return
    key := StrLower(name)
    if Whitelist.Has(key)
        return  ; already added
    Whitelist[key] := name
    lvWhitelist.Add("", name)
    SaveConfig()
    edtWLName.Text := ""
}

WhitelistRemove() {
    global lvWhitelist, Whitelist
    row := lvWhitelist.GetNext(0, "Focused")
    if !row
        return
    name := lvWhitelist.GetText(row, 1)
    key := StrLower(name)
    if Whitelist.Has(key)
        Whitelist.Delete(key)
    lvWhitelist.Delete(row)
    SaveConfig()
}

IsWhitelisted(playerName) {
    global Whitelist
    return Whitelist.Has(StrLower(playerName))
}

; ============================================================
;  FETCH OFFSETS ON STARTUP
; ============================================================
FetchOffsets()

; Start render loop
; The loop is paced to the monitor refresh rate (or CFG["TargetFPS"]). Drawing faster than
; the display can show only burns CPU; ESPLoop slows itself down while Roblox is not focused.
VantaSetPace(VantaActivePeriod())

; Remote control runs on its own timer, independent of the render loop's pace.
VantaRemoteApplyTimer()

; ============================================================
;  OFFSET FETCHER — imtheo.lol/Offsets/Offsets.json
; ============================================================
FetchOffsets() {
    global OFF, OffsetsLoaded, ctlStatus, ctlOffsetInfo

    ctlStatus.Text := "Status: Fetching offsets..."

    try {
        whr := ComObject("WinHttp.WinHttpRequest.5.1")
        whr.Open("GET", "https://offsets.imtheo.lol/Offsets.json", false)
        whr.SetRequestHeader("User-Agent", "Mozilla/5.0")
        whr.Send()

        if whr.Status != 200 {
            ctlStatus.Text := "Status: HTTP " whr.Status " - offset fetch failed"
            return
        }

        json := whr.ResponseText

        ; Pure string parsing — no COM JS bullshit
        OFF["InstanceName"]     := JsonGetInt(json, "Instance", "Name")
        OFF["ChildrenStart"]    := JsonGetInt(json, "Instance", "ChildrenStart")
        OFF["ChildrenEnd"]      := JsonGetInt(json, "Instance", "ChildrenEnd")
        OFF["Parent"]           := JsonGetInt(json, "Instance", "Parent")
        OFF["ClassDescriptor"]  := JsonGetInt(json, "Instance", "ClassDescriptor")
        OFF["ClassName"]        := JsonGetInt(json, "Instance", "ClassName")

        OFF["VE_Pointer"]       := JsonGetInt(json, "VisualEngine", "Pointer")
        OFF["VE_ViewMatrix"]    := JsonGetInt(json, "VisualEngine", "ViewMatrix")
        OFF["VE_Dimensions"]    := JsonGetInt(json, "VisualEngine", "Dimensions")

        OFF["FDM_Pointer"]      := JsonGetInt(json, "FakeDataModel", "Pointer")
        OFF["FDM_RealDM"]       := JsonGetInt(json, "FakeDataModel", "RealDataModel")

        OFF["DM_Workspace"]     := JsonGetInt(json, "DataModel", "Workspace")
        OFF["WS_World"]         := JsonGetInt(json, "Workspace", "World")
        OFF["World_Gravity"]    := JsonGetInt(json, "World", "Gravity")

        OFF["WS_Camera"]        := JsonGetInt(json, "Workspace", "CurrentCamera")

        OFF["Cam_Position"]     := JsonGetInt(json, "Camera", "Position")
        OFF["Cam_ViewportSize"] := JsonGetInt(json, "Camera", "ViewportSize")

        OFF["LocalPlayer"]      := JsonGetInt(json, "Player", "LocalPlayer")
        OFF["ModelInstance"]     := JsonGetInt(json, "Player", "ModelInstance")
        OFF["TeamColor"]         := JsonGetInt(json, "Player", "TeamColor")

        OFF["Hum_Health"]       := JsonGetInt(json, "Humanoid", "Health")
        OFF["Hum_MaxHealth"]    := JsonGetInt(json, "Humanoid", "MaxHealth")
        OFF["Hum_RootPart"]     := JsonGetInt(json, "Humanoid", "HumanoidRootPart")
        OFF["Hum_WalkSpeed"]    := JsonGetInt(json, "Humanoid", "Walkspeed")
        OFF["Hum_WalkspeedCheck"] := JsonGetInt(json, "Humanoid", "WalkspeedCheck")
        OFF["Hum_JumpPower"]    := JsonGetInt(json, "Humanoid", "JumpPower")
        OFF["Hum_JumpHeight"]   := JsonGetInt(json, "Humanoid", "JumpHeight")
        OFF["Hum_UseJumpPower"] := JsonGetInt(json, "Humanoid", "UseJumpPower")

        OFF["BP_Primitive"]     := JsonGetInt(json, "BasePart", "Primitive")
        OFF["Prim_Position"]    := JsonGetInt(json, "Primitive", "Position")
        OFF["Prim_Velocity"]    := JsonGetInt(json, "Primitive", "AssemblyLinearVelocity")
        OFF["Prim_Size"]        := JsonGetInt(json, "Primitive", "Size")
        OFF["Prim_Flags"]       := JsonGetInt(json, "Primitive", "Flags")

        ; Version info
        rbxVer := JsonGetStr(json, "Roblox Version")
        dumpDate := JsonGetStr(json, "Dumped At")
        totalOff := JsonGetTopInt(json, "Total Offsets")

        OffsetsLoaded := true
        ctlStatus.Text := "Status: Offsets loaded ✓"
        ctlOffsetInfo.Text := "Roblox: " rbxVer "`nDumped: " dumpDate " (" totalOff " offsets)"

    } catch as e {
        ctlStatus.Text := "Status: Offset fetch error"
        ctlOffsetInfo.Text := "Error: " e.Message
        OffsetsLoaded := false
    }
}

; Extract a nested int: "Section": { ... "Key": 123 ... }
JsonGetInt(json, section, key) {
    ; Find the section block
    secPos := InStr(json, '"' section '"')
    if !secPos
        return 0
    ; Find the key within the next ~2000 chars
    searchArea := SubStr(json, secPos, 2000)
    if RegExMatch(searchArea, '"' key '"\s*:\s*(\d+)', &m)
        return Integer(m[1])
    return 0
}

; Extract a top-level string: "Key": "value"
JsonGetStr(json, key) {
    if RegExMatch(json, '"' key '"\s*:\s*"([^"]*)"', &m)
        return m[1]
    return ""
}

; Extract a top-level int: "Key": 123
JsonGetTopInt(json, key) {
    if RegExMatch(json, '"' key '"\s*:\s*(\d+)', &m)
        return Integer(m[1])
    return 0
}

; Extract a top-level bool: "Key": true|false. Returns "" (not present) if the key is missing,
; so a remote file can leave a feature untouched simply by omitting its key.
JsonGetTopBool(json, key) {
    if RegExMatch(json, '"' key '"\s*:\s*(true|false)', &m)
        return (m[1] = "true")
    return ""
}

; ============================================================
;  REMOTE CONTROL — polls CFG["RemoteConfigURL"] on its own timer
; ============================================================

; (Re)arms the poll timer to match CFG["RemotePollSeconds"], or disarms it when remote control
; is off or no URL is set. Safe to call again after a settings change.
VantaRemoteApplyTimer() {
    global CFG
    ; A function has only one SetTimer slot: calling SetTimer again replaces the previous
    ; setting rather than adding to it, so "poll now, then on schedule" is done with a direct
    ; call plus a single recurring SetTimer, not two SetTimer calls on the same function.
    SetTimer(VantaRemotePoll, 0)
    if !CFG["RemoteControlEnabled"] || Trim(CFG["RemoteConfigURL"]) = ""
        return
    period := Max(5, CFG["RemotePollSeconds"]) * 1000
    VantaRemotePoll()
    SetTimer(VantaRemotePoll, period)
}

; Runs on its own SetTimer, separate from ESPLoop, so a slow or dead server stalls this timer's
; thread of execution, not the render loop's pace. AHK v2 is single-threaded, so a GET that hangs
; for the full timeout will still freeze the overlay for that long; the short timeouts below
; bound that to a few seconds, and WinHttp's own connect failure is usually much faster.
VantaRemotePoll() {
    global CFG, VantaRemoteKilled, VantaRemoteMsg, VantaRemoteLastPoll, VantaRemoteLastResult
    global ESPEnabled, chkEnabled, chkAimEnabled, chkTrigger
    url := Trim(CFG["RemoteConfigURL"])
    if !CFG["RemoteControlEnabled"] || url = ""
        return
    VantaRemoteLastPoll := A_TickCount
    try {
        whr := ComObject("WinHttp.WinHttpRequest.5.1")
        whr.Open("GET", url, false)
        whr.SetRequestHeader("User-Agent", "Mozilla/5.0")
        whr.SetRequestHeader("Cache-Control", "no-cache")
        whr.SetTimeouts(3000, 3000, 4000, 4000)
        whr.Send()
        if whr.Status != 200 {
            VantaRemoteLastResult := "Remote control: HTTP " whr.Status " at " FormatTime(, "HH:mm:ss")
            VantaRemoteLog(VantaRemoteLastResult)
            return
        }
        json := whr.ResponseText
    } catch as e {
        VantaRemoteLastResult := "Remote control: fetch failed (" e.Message ") at " FormatTime(, "HH:mm:ss")
        VantaRemoteLog(VantaRemoteLastResult)
        return
    }

    applied := []

    kill := JsonGetTopBool(json, "kill")
    if kill != "" {
        if kill != VantaRemoteKilled
            applied.Push("kill=" kill)
        VantaRemoteKilled := kill
    }

    msg := JsonGetStr(json, "message")
    if msg != VantaRemoteMsg {
        VantaRemoteMsg := msg
        if msg != ""
            applied.Push("message updated")
    }

    esp := JsonGetTopBool(json, "esp")
    if esp != "" && esp != ESPEnabled {
        ESPEnabled := esp
        try chkEnabled.Value := esp
        applied.Push("esp=" esp)
    }

    aim := JsonGetTopBool(json, "aim")
    if aim != "" && aim != CFG["AimEnabled"] {
        CFG["AimEnabled"] := aim
        try chkAimEnabled.Value := aim
        applied.Push("aim=" aim)
    }

    trig := JsonGetTopBool(json, "trigger")
    if trig != "" && trig != CFG["TriggerEnabled"] {
        CFG["TriggerEnabled"] := trig
        try chkTrigger.Value := trig
        applied.Push("trigger=" trig)
    }

    safe := JsonGetTopBool(json, "safe")
    if safe != "" && safe != CFG["SafeESP"] {
        CFG["SafeESP"] := safe
        applied.Push("safe=" safe)
    }

    speed := JsonGetTopBool(json, "speed")
    if speed != "" && speed != CFG["SpeedHack"] {
        CFG["SpeedHack"] := speed
        applied.Push("speed=" speed)
    }

    jump := JsonGetTopBool(json, "jump")
    if jump != "" && jump != CFG["JumpHack"] {
        CFG["JumpHack"] := jump
        applied.Push("jump=" jump)
    }

    noclip := JsonGetTopBool(json, "noclip")
    if noclip != "" && noclip != CFG["NoclipHack"] {
        CFG["NoclipHack"] := noclip
        applied.Push("noclip=" noclip)
    }

    VantaRemoteLastResult := applied.Length
        ? "Remote control: applied " VantaRemoteJoin(applied) " at " FormatTime(, "HH:mm:ss")
        : "Remote control: checked, no change at " FormatTime(, "HH:mm:ss")
    if applied.Length
        VantaRemoteLog(VantaRemoteLastResult)
}

VantaRemoteJoin(arr) {
    out := ""
    for v in arr
        out .= (out = "" ? "" : ", ") v
    return out
}

; Appends to a plain-text log file next to the script, so changes a remote file made are
; auditable afterwards even if nobody was watching the status line at the time.
VantaRemoteLog(line) {
    try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " | " line "`n", "remote_control.log", "UTF-8")
}

; ============================================================
;  MAIN RENDER LOOP
; ============================================================
ESPLoop() {
    global

    ; Remote kill switch: if set, draw nothing and touch no game memory. Checked first so it
    ; overrides every other feature flag without needing to gate each one individually.
    if VantaRemoteKilled {
        VantaBeginFrame()
        VantaPresent()
        VantaStatus("Status: Disabled remotely" (VantaRemoteMsg != "" ? " - " VantaRemoteMsg : ""))
        VantaSetPace(250)
        return
    }

    ; Never display ESP over other applications. The settings/debug windows
    ; are separate and are not modified by this visibility policy.
    ; PERF: one clock read per frame, and the window handle is cached because the
    ; ahk_exe window search is slow. It is re-resolved once a second or when invalid.
    now := A_TickCount
    dbgOn := CFG["ShowDebug"]
    if !VantaHwnd || now - VantaHwndCheck > 1000 || !DllCall("IsWindow", "Ptr", VantaHwnd, "Int") {
        VantaHwnd := WinExist("ahk_exe RobloxPlayerBeta.exe")
        if !VantaHwnd
            VantaHwnd := WinExist("ahk_exe Windows10Universal.exe")
        VantaHwndCheck := now
    }
    robloxHwnd := VantaHwnd
    active := robloxHwnd && DllCall("GetForegroundWindow", "Ptr") = robloxHwnd
    if !active || DllCall("IsIconic", "Ptr", robloxHwnd, "Int") {
        if OverlayShown {
            espGui.Hide()
            OverlayShown := false
            VantaForceFull := true      ; re-present everything when the overlay comes back
            VantaPHas := false
        }
        VantaSetPace(50)                ; idle: poll slowly while Roblox is not the active window
        return
    }
    if !OverlayShown {
        espGui.Show("NA")
        OverlayShown := true
        VantaForceFull := true
    }
    ; Translate the Roblox client origin to desktop coordinates. Keep the
    ; fullscreen transparent canvas for compatibility with existing drawing.
    NumPut("Int64", 0, VantaOriginBuf, 0)
    if DllCall("GetClientRect", "Ptr", robloxHwnd, "Ptr", VantaRcBuf.Ptr, "Int")
       && DllCall("ClientToScreen", "Ptr", robloxHwnd, "Ptr", VantaOriginBuf.Ptr, "Int") {
        RobloxClientX := NumGet(VantaOriginBuf, 0, "Int")
        RobloxClientY := NumGet(VantaOriginBuf, 4, "Int")
        RobloxClientW := NumGet(VantaRcBuf, 8, "Int")
        RobloxClientH := NumGet(VantaRcBuf, 12, "Int")
    }

    ; Need at least one feature active
    if (!ESPEnabled && !CFG["AimEnabled"] && !CFG["TriggerEnabled"] && !CFG["SafeESP"]) || !OffsetsLoaded {
        VantaBeginFrame()               ; erases last frame's drawing, then presents once
        VantaPresent()
        VantaSetPace(50)
        return
    }

    ; Find Roblox. Bootstrapper launches and Roblox restarts can invalidate
    ; the cached process handle even when the previous PID still exists.
    ; PERF: the handle stays valid for the life of the process, so GetExitCodeProcess alone
    ; replaces two ProcessExist() process-list snapshots that used to run every frame.
    if hProcess && (!DllCall("GetExitCodeProcess", "Ptr", hProcess, "UInt*", &exitCode := 0, "Int") || exitCode != 259) {
        DllCall("CloseHandle", "Ptr", hProcess)
        hProcess := 0
        PID := 0
        VantaCachedModulePID := 0
        VantaCachedModuleBase := 0
    }
    if !hProcess {
        VantaSetPace(250)               ; detached: no point waking at display rate
        ; Searching needs a process-list snapshot: at most twice a second while detached.
        if now - VantaAttachCheck < 500
            return
        VantaAttachCheck := now
        PID := ProcessExist("RobloxPlayerBeta.exe")
        if !PID
            PID := ProcessExist("Windows10Universal.exe")
        if !PID {
            VantaStatus("Status: Roblox not found")
            return
        }
        ; PROCESS_VM_READ | PROCESS_QUERY_INFORMATION
        hProcess := DllCall("OpenProcess", "UInt", 0x0438, "Int", 0, "UInt", PID, "Ptr")
        if !hProcess {
            VantaStatus("Status: OpenProcess failed (run as admin?)")
            PID := 0
            return
        }
        VantaStatus("Status: Attached to Roblox (PID " PID ")")
    }
    VantaSetPace(VantaActivePeriod())   ; attached and a feature is on: one frame per display refresh

    ; PERF: erase only what was drawn last frame (a full clear when forced), then clip to Roblox
    VantaBeginFrame()

    ; Resolve DataModel: FakeDataModel pointer -> +RealDataModel
    ; Module base does not change while the process is alive.
    if VantaCachedModulePID != PID {
        VantaCachedModuleBase := GetModuleBase(PID, "RobloxPlayerBeta.exe")
        if !VantaCachedModuleBase
            VantaCachedModuleBase := GetModuleBase(PID, "Windows10Universal.exe")
        VantaCachedModulePID := PID
    }
    modBase := VantaCachedModuleBase
    if !modBase {
        VantaStatus("Status: ModuleBase = 0 (can't find module)")
        VantaPresent()
        return
    }

    fakeDataModel := ReadPtr(modBase + OFF["FDM_Pointer"])
    if !fakeDataModel {
        VantaStatus("Status: FakeDataModel = 0 (base+" OFF["FDM_Pointer"] ")")
        VantaPresent()
        return
    }

    DataModel := ReadPtr(fakeDataModel + OFF["FDM_RealDM"])
    if !DataModel {
        VantaStatus("Status: RealDataModel = 0 (fdm+" OFF["FDM_RealDM"] ")")
        VantaPresent()
        return
    }

    ; Get Workspace from DataModel
    Workspace := ReadPtr(DataModel + OFF["DM_Workspace"])
    if !Workspace {
        ; Fallback: search children
        Workspace := FindChildByName(DataModel, "Workspace")
    }
    if !Workspace {
        VantaStatus("Status: Workspace = 0")
        VantaPresent()
        return
    }

    ; Camera
    Camera := ReadPtr(Workspace + OFF["WS_Camera"])
    if !Camera {
        VantaStatus("Status: Camera = 0")
        VantaPresent()
        return
    }

    ; Read ViewMatrix from VisualEngine
    vePtr := ReadPtr(modBase + OFF["VE_Pointer"])
    vmBuf := Buffer(64, 0)
    if vePtr
        RPM(hProcess, vePtr + OFF["VE_ViewMatrix"], vmBuf.Ptr, 64)

    ; Read viewport dimensions from VisualEngine (stored as floats)
    vpW := ScreenW, vpH := ScreenH
    if vePtr {
        ; PERF: the viewport size only changes on a window resize, so read it 4 times a second.
        if now - VantaDimTick > 250 {
            VantaDimTick := now
            NumPut("Int64", 0, VantaDimBuf, 0)
            RPM(hProcess, vePtr + OFF["VE_Dimensions"], VantaDimBuf.Ptr, 8)
            rW := Integer(NumGet(VantaDimBuf, 0, "Float"))
            rH := Integer(NumGet(VantaDimBuf, 4, "Float"))
            VantaDimW := 0
            VantaDimH := 0
            if rW > 0 && rH > 0 {
                VantaDimW := rW
                VantaDimH := rH
            }
        }
        if VantaDimW > 0 {
            vpW := VantaDimW
            vpH := VantaDimH
        }
    }

    ; Find Players service. PERF: the lookup walks every DataModel child and decodes its name,
    ; so the result is cached per DataModel and re-checked every 1.5 s.
    Players := 0
    if VantaPlayersCache.dm = DataModel && now - VantaPlayersCache.tick < (VantaPlayersCache.ptr ? 1500 : 500) {
        Players := VantaPlayersCache.ptr
    } else {
        Players := FindChildByName(DataModel, "Players")
        if !Players
            Players := FindChildByClassName(DataModel, "Players")
        VantaPlayersCache := {dm: DataModel, ptr: Players, tick: now}
    }
        
    if !Players {
        ; Debug (PERF: the child dump reads and decodes up to 10 names, so only while diagnostics are open)
        if dbgOn {
            vecPtr := ReadPtr(DataModel + OFF["ChildrenStart"])
            cs := ReadPtr(vecPtr)
            ce := ReadPtr(vecPtr + OFF["ChildrenEnd"])
            dbg := "Players NOT FOUND`n"
            dbg .= "DM: " Format("0x{:X}", DataModel) "`n"
            dbg .= "Children: " ((ce - cs) // 16) " entries`n"
            if cs && ce && ce > cs {
                n := Min((ce - cs) // 16, 10)
                Loop n {
                    ch := ReadPtr(cs + (A_Index-1)*16)
                    nm := ch ? ReadInstanceName(ch) : "NULL"
                    dbg .= "  [" (A_Index-1) "] '" nm "'`n"
                }
            }
            UpdateVantaDebug(dbg)
        }
        VantaStatus("Status: Players not found")
        VantaPresent()
        return
    }

    ; LocalPlayer
    LocalPlayer := ReadPtr(Players + OFF["LocalPlayer"])
    LocalChar := 0
    if LocalPlayer
        LocalChar := ReadPtr(LocalPlayer + OFF["ModelInstance"])

    ; Debug info
    dbg := "ESP DEBUG`n"
    if dbgOn
        dbg .= "LP: " Format("0x{:X}", LocalPlayer) " Char: " Format("0x{:X}", LocalChar) "`n"

    ; Local position
    localX := 0.0, localY := 0.0, localZ := 0.0
    if LocalChar {
        localRig := VantaGetRig(LocalChar, now)
        localHRP := localRig.hrp
        if localHRP {
            if VantaReadPos(localRig.hrpPrim, &ppx, &ppy, &ppz) {
                localX := ppx, localY := ppy, localZ := ppz
            } else {
                localRig.rebuildAt := Min(localRig.rebuildAt, now + 300)
            }
            
            if CFG["FlyHack"] {
                prim := ReadPtr(localHRP + OFF["BP_Primitive"])
                if prim {
                    camRightX := NumGet(vmBuf, 0, "Float"), camRightY := NumGet(vmBuf, 4, "Float"), camRightZ := NumGet(vmBuf, 8, "Float")
                    camFwdX := -NumGet(vmBuf, 32, "Float"), camFwdY := -NumGet(vmBuf, 36, "Float"), camFwdZ := -NumGet(vmBuf, 40, "Float")
                    
                    flySpd := CFG["FlyValue"] * 50.0
                    moveX := 0.0, moveY := 0.0, moveZ := 0.0
                    
                    if GetKeyState("w", "P")
                        moveX += camFwdX, moveY += camFwdY, moveZ += camFwdZ
                    if GetKeyState("s", "P")
                        moveX -= camFwdX, moveY -= camFwdY, moveZ -= camFwdZ
                    if GetKeyState("a", "P")
                        moveX -= camRightX, moveY -= camRightY, moveZ -= camRightZ
                    if GetKeyState("d", "P")
                        moveX += camRightX, moveY += camRightY, moveZ += camRightZ
                    if GetKeyState("Space", "P")
                        moveY += 1.0
                    if GetKeyState("Shift", "P")
                        moveY -= 1.0
                    
                    mag := Sqrt(moveX*moveX + moveY*moveY + moveZ*moveZ)
                    velX := 0.0, velY := 0.0, velZ := 0.0
                    if mag > 0 {
                        velX := (moveX / mag) * flySpd
                        velY := (moveY / mag) * flySpd
                        velZ := (moveZ / mag) * flySpd
                    }
                    
                    if OFF.Has("Prim_Velocity")
                        WriteVec3(prim + OFF["Prim_Velocity"], velX, velY, velZ)
                }
            }
        }

        ; --- EXPLOITS ---
        if CFG["SpeedHack"] || CFG["JumpHack"] {
            localHumanoid := localRig.humanoid
            if localHumanoid {
                if CFG["SpeedHack"] && OFF.Has("Hum_WalkSpeed") {
                    WriteF32(localHumanoid + OFF["Hum_WalkSpeed"], CFG["SpeedValue"])
                    if OFF.Has("Hum_WalkspeedCheck")
                        WriteF32(localHumanoid + OFF["Hum_WalkspeedCheck"], CFG["SpeedValue"])
                }
                
                if CFG["JumpHack"] {
                    if OFF.Has("Hum_UseJumpPower")
                        WriteI8(localHumanoid + OFF["Hum_UseJumpPower"], 1)
                    if OFF.Has("Hum_JumpPower")
                        WriteF32(localHumanoid + OFF["Hum_JumpPower"], CFG["JumpValue"])
                    if OFF.Has("Hum_JumpHeight")
                        WriteF32(localHumanoid + OFF["Hum_JumpHeight"], CFG["JumpValue"])
                }
                
                if CFG["NoclipHack"] && OFF.Has("Prim_Flags") && OFF.Has("ChildrenEnd") {
                    vecPtr := ReadPtr(LocalChar + OFF["ChildrenStart"])
                    if vecPtr {
                        cs := ReadPtr(vecPtr)
                        ce := ReadPtr(vecPtr + OFF["ChildrenEnd"])
                        count := (ce - cs) // 16
                        if count > 0 && count < 200 {
                            Loop count {
                                child := ReadPtr(cs + (A_Index-1)*16)
                                if child {
                                    prim := ReadPtr(child + OFF["BP_Primitive"])
                                    if prim {
                                        flags := ReadI32(prim + OFF["Prim_Flags"])
                                        if (flags & 8)
                                            WriteI32(prim + OFF["Prim_Flags"], flags & ~8)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        
        if CFG["MoonGravity"] && OFF.Has("WS_World") && Workspace {
            worldPtr := ReadPtr(Workspace + OFF["WS_World"])
            if worldPtr && OFF.Has("World_Gravity")
                WriteF32(worldPtr + OFF["World_Gravity"], CFG["GravityValue"])
        }

        if dbgOn
            dbg .= "LocalPos: " Round(localX,1) ", " Round(localY,1) ", " Round(localZ,1) "`n"
    } else {
        dbg .= "LocalPos: NO CHAR`n"
    }

    ; ViewMatrix debug - show all rows (PERF: only built while the diagnostics window is open)
    if dbgOn {
    vm0 := NumGet(vmBuf, 0, "Float")
    vm1 := NumGet(vmBuf, 4, "Float")
    vm2 := NumGet(vmBuf, 8, "Float")
    vm3 := NumGet(vmBuf, 12, "Float")
    vm12 := NumGet(vmBuf, 48, "Float")
    vm13 := NumGet(vmBuf, 52, "Float")
    vm14 := NumGet(vmBuf, 56, "Float")
    vm15 := NumGet(vmBuf, 60, "Float")
    dbg .= "VM row0: " Round(vm0,4) " " Round(vm1,4) " " Round(vm2,4) " " Round(vm3,4) "`n"
    dbg .= "VM row3: " Round(vm12,4) " " Round(vm13,4) " " Round(vm14,4) " " Round(vm15,4) "`n"
    dbg .= "VP: " vpW "x" vpH "`n"
    dbg .= "Overlay: " ScreenW "x" ScreenH " | Roblox client: " RobloxClientX "," RobloxClientY " " RobloxClientW "x" RobloxClientH " | VP " vpW "x" vpH "`n"
    }


    ; Name-offset recovery: only accept an offset if BOTH known service
    ; Instances decode to their expected names at the same field offset.
    ; Rate-limited to avoid scanning memory every render frame.
    if (!OFF.Has("InstanceName") || OFF["InstanceName"] = 0) && (A_TickCount - NameProbeLast > 5000) {
        NameProbeLast := A_TickCount
        recoveredNameOffset := ProbeInstanceNameOffset(Workspace, Players)
        if recoveredNameOffset {
            OFF["InstanceName"] := recoveredNameOffset
            NameProbeStatus := "verified Workspace+Players at " recoveredNameOffset
        } else {
            NameProbeStatus := "not found (no change to renderer)"
        }
    }
    dbg .= "Name offset probe: " NameProbeStatus "`n"

    ; Expire rig/name entries periodically to handle respawns and reused addresses.
    ; PERF: rigs are refreshed individually (jittered) and pruned here instead of all being
    ; thrown away at the same moment, which used to cause a hitch every 10 s.
    if (now - VantaCacheSweep > 10000) {
        VantaNameCache.Clear()
        VantaPruneRigs(now)
        if VantaFallbackChar.Count > 400
            VantaFallbackChar.Clear()
        VantaCacheSweep := now
    }

    ; Iterate players — Roblox child records are 16 bytes (pointer + metadata)
    ; Only the first 8 bytes of each record are an Instance pointer.
    vecPtr := ReadPtr(Players + OFF["ChildrenStart"])
    childStart := ReadPtr(vecPtr)
    childEnd   := ReadPtr(vecPtr + OFF["ChildrenEnd"])

    rendered := 0

    ; Reset aim variables for this frame
    bestAimDist := 99999
    bestAimX := 0, bestAimY := 0
    bestAimName := "", bestAimPtr := 0
    bestAimFound := false
    aimCandidates := []

    ; If aim key is not held, release lock BEFORE player loop
    if CFG["AimEnabled"] && !GetKeyState(CFG["AimKey"], "P") {
        AimTarget.locked := false
        AimTarget.ptr := 0
        AimTarget.resX := 0.0
        AimTarget.resY := 0.0
    }

    if childStart && childEnd && (childEnd > childStart) {
        count := Min((childEnd - childStart) // 16, 200)
        ; PERF: read the whole player array in one call instead of one call per player.
        plBuf := Buffer(count * 16, 0)
        if !RPM(hProcess, childStart, plBuf.Ptr, count * 16)
            count := 0
        dbg .= "Players: " count "`n"
        if CFG["ShowDebug"] {
            ; Read-only hierarchy sample, capped to avoid slowing the ESP loop.
            dbg .= "--- INSTANCE INSPECTION (first 4) ---`n"
            dbg .= "NameOff=" OFF["InstanceName"] " ClassDescOff=" OFF["ClassDescriptor"] " ParentOff=" OFF["Parent"] "`n"
            Loop Min(count, 4) {
                inspectPtr := ReadPtr(childStart + (A_Index - 1) * 16)
                if !inspectPtr {
                    dbg .= "  slot " A_Index ": NULL`n"
                    continue
                }
                inspectName := ReadInstanceName(inspectPtr)
                inspectClass := ReadInstanceClass(inspectPtr)
                inspectParent := ReadPtr(inspectPtr + OFF["Parent"])
                inspectModel := ReadPtr(inspectPtr + OFF["ModelInstance"])
                dbg .= "  slot " A_Index " ptr=" Format("0x{:X}", inspectPtr)
                dbg .= " name='" inspectName "' class='" inspectClass "'"
                dbg .= " parent=" Format("0x{:X}", inspectParent)
                dbg .= " model=" Format("0x{:X}", inspectModel) "`n"
                if inspectModel {
                    inspectVec := ReadPtr(inspectModel + OFF["ChildrenStart"])
                    inspectStart := inspectVec ? ReadPtr(inspectVec) : 0
                    inspectEnd := inspectVec ? ReadPtr(inspectVec + OFF["ChildrenEnd"]) : 0
                    if inspectStart && inspectEnd > inspectStart && inspectEnd - inspectStart < 16000 {
                        inspectN := Min((inspectEnd - inspectStart) // 16, 6)
                        dbg .= "    model children=" ((inspectEnd - inspectStart) // 16) " sample: "
                        Loop inspectN {
                            inspectChild := ReadPtr(inspectStart + (A_Index - 1) * 16)
                            dbg .= (A_Index > 1 ? ", " : "") ReadInstanceName(inspectChild)
                        }
                        dbg .= "`n"
                    } else {
                        dbg .= "    model child vector invalid/empty`n"
                    }
                }
            }
            dbg .= "--- ESP RESULTS ---`n"
    
        }
        Loop count {
            playerPtr := NumGet(plBuf, (A_Index - 1) * 16, "UInt64")
            if !playerPtr || (playerPtr = LocalPlayer)
                continue

            if VantaNameCache.Has(playerPtr)
                pName := VantaNameCache[playerPtr]
            else {
                pName := ReadInstanceName(playerPtr)
                if pName != ""
                    VantaNameCache[playerPtr] := pName
            }
            if pName = ""
                pName := "[unnamed player]"
            playerWhitelisted := IsWhitelisted(pName)

            ; Character model
            charModel := ReadPtr(playerPtr + OFF["ModelInstance"])
            if !charModel {
                ; Fallback for games like Rivals that use custom characters in Workspace.
                ; PERF: these folder searches decode every child name, so a hit or a miss is
                ; remembered briefly instead of being repeated every frame for every player.
                fb := VantaFallbackChar.Has(playerPtr) ? VantaFallbackChar[playerPtr] : 0
                if fb && now < fb.expires {
                    charModel := fb.model
                } else {
                    charModel := VantaFindFallbackChar(Workspace, pName)
                    VantaFallbackChar[playerPtr] := {model: charModel, expires: now + (charModel ? 1500 : 400)}
                }
                
                if !charModel {
                    if dbgOn
                        dbg .= "  " pName ": no char`n"
                    continue
                }
            }

            ; Exclude local avatar even if its Player pointer differs.
            if (LocalChar && charModel = LocalChar)
                continue

            ; HumanoidRootPart
            ; PERF: humanoid, root part and body-part pointers come from a cached rig record.
            rig := VantaGetRig(charModel, now)
            hrp := rig.hrp
            if !hrp {
                if dbgOn
                    dbg .= "  " pName ": no HRP`n"
                continue
            }

            ; Position via Primitive
            if VantaReadPos(rig.hrpPrim, &ppx, &ppy, &ppz) {
                pos := {x: ppx, y: ppy, z: ppz}
            } else {
                pos := {x: 0.0, y: 0.0, z: 0.0}
                rig.rebuildAt := Min(rig.rebuildAt, now + 300)    ; unreadable: refresh this rig soon
            }
            if pos.x = 0 && pos.y = 0 && pos.z = 0 {
                if dbgOn
                    dbg .= "  " pName ": pos=0,0,0`n"
                continue
            }

            ; Distance
            dx := pos.x - localX, dy := pos.y - localY, dz := pos.z - localZ
            dist := Sqrt(dx*dx + dy*dy + dz*dz)
            if dist > CFG["MaxDistance"]
                continue

            ; Prefer directly measured head and feet, with the original
            ; root-based box as a safety fallback. Do not gate ESP on limbs.
            ; Prefer projected full-body bounds (all named body parts), not
            ; a height-derived width or only the head/feet centerline.
            fullBounds := VantaRigBounds(rig, vmBuf.Ptr, vpW, vpH, dist > CFG["LodDistance"])
            if fullBounds.ok {
                measured := {ok: true, left: fullBounds.left
                    , right: fullBounds.right, top: fullBounds.top, bottom: fullBounds.bottom
                    , cx: (fullBounds.left + fullBounds.right) / 2
                    , reason: "full-body projected corners"}
            } else if now >= rig.measuredRetry {
                measured := GetMeasuredAvatarBox(charModel, vmBuf.Ptr, vpW, vpH)
                ; PERF: this path searches nested folders by name; do not repeat a failure every frame.
                if !measured.ok
                    rig.measuredRetry := now + 750
            } else {
                measured := {ok: false, reason: "retry cooldown"}
            }
            if measured.ok {
                boxX := measured.left
                boxY := measured.top
                boxW := measured.right - measured.left
                boxH := measured.bottom - measured.top
                headScreen := {x: measured.cx, y: measured.top, vis: true}
                feetScreen := {x: measured.cx, y: measured.bottom, vis: true}
                if dbgOn
                    dbg .= "  " pName ": measured bounds (" measured.reason ")`n"
            } else {
                ; Preserve the last known working path if head/feet aren't readable.
                sz := rig.hrpSize
                avatarHalfHeight := 2.8
                if (sz.y > 5.5 && sz.y < 15)
                    avatarHalfHeight := sz.y / 2
                headScreen := WorldToScreen(pos.x, pos.y + avatarHalfHeight, pos.z, vmBuf.Ptr, vpW, vpH)
                feetScreen := WorldToScreen(pos.x, pos.y - avatarHalfHeight, pos.z, vmBuf.Ptr, vpW, vpH)
                if !headScreen.vis || !feetScreen.vis
                    continue
                boxTop := Min(headScreen.y, feetScreen.y)
                boxBottom := Max(headScreen.y, feetScreen.y)
                boxH := boxBottom - boxTop
                if boxH < 5
                    continue
                boxW := boxH * 0.65
                boxX := (headScreen.x + feetScreen.x) / 2 - boxW / 2
                boxY := boxTop
                if dbgOn
                    dbg .= "  " pName ": fallback root box (" measured.reason ")`n"
            }

            ; Reject invalid projected geometry rather than drawing giant boxes.
            if (boxW < 2 || boxH < 4 || boxW > vpW * 1.5 || boxH > vpH * 1.5)
                continue
            if (Abs(boxX) > vpW * 3 || Abs(boxY) > vpH * 3)
                continue
            ; F3 geometry sample: one rendered remote player per frame.
            ; Read-only diagnostic; does not change rendering coordinates.
            if CFG["ShowDebug"] && (rendered = 0) {
                dbg .= "--- GEOMETRY SAMPLE: " pName " ---`n"
                for diagPartName in ["Head", "Torso", "UpperTorso", "LowerTorso", "Left Foot", "Right Foot", "Left Leg", "Right Leg"] {
                    diagPart := FindAvatarPart(charModel, diagPartName)
                    if !diagPart
                        continue
                    diagPos := ReadPartPosition(diagPart)
                    diagSz := ReadPartSize(diagPart)
                    diagPt := WorldToScreen(diagPos.x, diagPos.y, diagPos.z, vmBuf.Ptr, vpW, vpH)
                    dbg .= "  " diagPartName " world=(" Round(diagPos.x,2) "," Round(diagPos.y,2) "," Round(diagPos.z,2) ")"
                    dbg .= " size=(" Round(diagSz.x,2) "," Round(diagSz.y,2) "," Round(diagSz.z,2) ")"
                    dbg .= " screen=(" Round(diagPt.x,1) "," Round(diagPt.y,1) ") vis=" diagPt.vis "`n"
                }
                dbg .= "  box=(" Round(boxX,1) "," Round(boxY,1) "," Round(boxW,1) "," Round(boxH,1) ")`n"
                dbg .= "  method=" measured.reason "`n"
            }
            rendered++

            ; --- ESP RENDER (only if ESP enabled) ---
            if ESPEnabled {
                ; Basic ESP drawings
                useFarSkeleton := (dist > CFG["SkeletonCutoff"])
                if CFG["DrawBoxes"] && !useFarSkeleton {
                    ; Thin, complete VANTA-style bounding rectangle.
                    GdipDrawRectangle(G, pPenBox, boxX, boxY, boxW, boxH)
                }
                if CFG["DrawChams"] && !useFarSkeleton {
                    GdipFillRectangle(G, pBrushChams, boxX, boxY, boxW, boxH)
                }
                if CFG["DrawSnaplines"] {
                    GdipDrawLine(G, pPenSnapline, ScreenW/2, ScreenH, feetScreen.x, feetScreen.y)
                }
                if CFG["DrawNames"] {
                    GdipDrawStr(G, pName, hFont, hFormat, pBrushName, boxX - 50, boxY - 18, boxW + 100, 20)
                }
                if CFG["DrawDistance"] {
                    distStr := "[" Round(dist) "s]"
                    GdipDrawStr(G, distStr, hFontSmall, hFormat, pBrushDist, boxX - 50, feetScreen.y + 2, boxW + 100, 20)
                }
                if CFG["DrawHealth"] && OFF.Has("Hum_Health") {
                    hp := 100
                    maxHp := 100
                    if rig.humanoid {
                        ; PERF: health changes slowly: re-read it 10 times a second, not every frame.
                        if now - rig.hpTick >= 100 {
                            rig.hp := ReadF32(rig.humanoid + OFF["Hum_Health"])
                            rig.maxHp := ReadF32(rig.humanoid + OFF["Hum_MaxHealth"])
                            if rig.maxHp <= 0
                                rig.maxHp := 100
                            rig.hpTick := now
                        }
                        hp := rig.hp
                        maxHp := rig.maxHp
                    }
                    hpPct := hp / maxHp
                    if hpPct < 0
                        hpPct := 0
                    if hpPct > 1
                        hpPct := 1
                        
                    barH := boxH
                    barW := 3
                    barX := boxX - 6
                    barY := boxY
                    
                    GdipFillRectangle(G, pBrushHealthBg, barX, barY, barW, barH)
                    fillH := barH * hpPct
                    GdipFillRectangle(G, pBrushHealth, barX, barY + (barH - fillH), barW, fillH)
                    
                    hpStr := Round(hp) "HP"
                    GdipDrawStr(G, hpStr, hFontSmall, hFormat, pBrushHealth, boxX - 50, boxY - 32, boxW + 100, 20)
                }

                if (useFarSkeleton || CFG["DrawSkeleton"]) {
                    ; Basic 2D stickman
                    neckY := boxY + boxH * 0.2
                    pelvY := boxY + boxH * 0.5
                    GdipDrawLine(G, pPenSkeleton, headScreen.x, headScreen.y, headScreen.x, neckY)
                    GdipDrawLine(G, pPenSkeleton, headScreen.x, neckY, headScreen.x, pelvY)
                    ; Arms
                    GdipDrawLine(G, pPenSkeleton, headScreen.x, neckY, boxX, neckY + boxH * 0.2)
                    GdipDrawLine(G, pPenSkeleton, headScreen.x, neckY, boxX + boxW, neckY + boxH * 0.2)
                    ; Legs
                    GdipDrawLine(G, pPenSkeleton, headScreen.x, pelvY, boxX + boxW * 0.2, feetScreen.y)
                    GdipDrawLine(G, pPenSkeleton, headScreen.x, pelvY, boxX + boxW * 0.8, feetScreen.y)
                }
            }

            ; --- TRIGGERBOT CHECK (independent of ESP) ---
            if CFG["TriggerEnabled"] && !playerWhitelisted && VantaTriggerKeyPhysicallyHeld(CFG["TriggerKey"]) {
                ; Check if crosshair/cursor is inside this player's bounding box
                if CFG["FOVFollowMouse"] {
                    CoordMode("Mouse", "Screen")
                    MouseGetPos(&trigX, &trigY)
                } else {
                    trigX := ScreenW/2, trigY := ScreenH/2
                }

                if trigX >= boxX && trigX <= boxX + boxW && trigY >= boxY && trigY <= boxY + boxH {
                    trigKeyHeld := VantaTriggerKeyPhysicallyHeld(CFG["TriggerKey"])
                    if trigKeyHeld && VantaTriggerKeyPhysicallyHeld(CFG["TriggerKey"]) {
                        nowMs := A_TickCount
                        if (nowMs - TriggerState.lastFire) >= CFG["TriggerDelay"] {
                            if CFG["TriggerOutput"] = "Key" {
                                ; Tap the selected output key. SendEvent supports standard AHK key names.
                                outKey := CFG["TriggerOutputKey"]
                                if (outKey != "" && outKey != CFG["TriggerKey"]) {
                                    try {
                                        ; Blind mode avoids synthesizing Shift/Ctrl/Alt transitions.
                                        ; Keep the key tap short and non-blocking for ESP rendering.
                                        VantaSendTriggerKey(outKey)
                                        TriggerState.lastFire := nowMs
                                    }
                                }
                            } else if CFG["TriggerMode"] = "Tap" {
                                DllCall("mouse_event", "UInt", 0x0002, "Int", 0, "Int", 0, "UInt", 0, "UPtr", 0)
                                Sleep(1)
                                DllCall("mouse_event", "UInt", 0x0004, "Int", 0, "Int", 0, "UInt", 0, "UPtr", 0)
                                TriggerState.lastFire := nowMs
                            } else {
                                if !TriggerState.firing {
                                    DllCall("mouse_event", "UInt", 0x0002, "Int", 0, "Int", 0, "UInt", 0, "UPtr", 0)
                                    TriggerState.firing := true
                                }
                                TriggerState.lastFire := nowMs
                            }
                        }
                    } else if TriggerState.firing {
                        ; Release when trigger key released
                        DllCall("mouse_event", "UInt", 0x0004, "Int", 0, "Int", 0, "UInt", 0, "UPtr", 0)
                        TriggerState.firing := false
                    }
                }
            }

            ; --- AIM TARGET TRACKING (independent of ESP) ---
            if CFG["AimEnabled"] {
                ; Whitelist check: never target whitelisted players
                if playerWhitelisted
                    goto SkipAimTarget

                ; Team check: skip same-team players
                if CFG["TeamCheck"] && OFF.Has("TeamColor") && OFF["TeamColor"] > 0 {
                    localTeam := 0
                    enemyTeam := 0
                    if LocalPlayer
                        localTeam := ReadI32(LocalPlayer + OFF["TeamColor"])
                    enemyTeam := ReadI32(playerPtr + OFF["TeamColor"])
                    if localTeam != 0 && localTeam = enemyTeam
                        goto SkipAimTarget  ; same team
                }

                ; Calculate bone position in world space relative to HRP
                boneX := pos.x
                boneY := pos.y
                boneZ := pos.z
                bone := CFG["AimBone"]
                if bone = "Random"
                    bone := ["Head", "Neck", "Torso", "Pelvis", "Legs", "Arms"][Random(1, 6)]

                if bone = "Head"
                    boneY := pos.y + 1.5
                else if bone = "Neck"
                    boneY := pos.y + 1.0
                else if bone = "Torso"
                    boneY := pos.y
                else if bone = "Pelvis"
                    boneY := pos.y - 1.0
                else if bone = "Legs"
                    boneY := pos.y - 2.5
                else if bone = "Arms" {
                    boneY := pos.y + 0.5
                    boneX := pos.x + (Mod(A_Index, 2) ? 1.5 : -1.5)
                }

                ; Smoothed motion prediction.  Avoid single-frame velocity spikes,
                ; stale history, teleports, and excessive distance-based lead.
                if CFG["AimPrediction"] {
                    nowTick := A_TickCount
                    if PredHistory.Has(playerPtr) {
                        prev := PredHistory[playerPtr]
                        dt := (nowTick - prev.tick) / 1000.0
                        if dt >= 0.008 && dt <= 0.30 {
                            dx := pos.x - prev.x
                            dy := pos.y - prev.y
                            dz := pos.z - prev.z
                            movement := Sqrt(dx*dx + dy*dy + dz*dz)
                            rawSpeed := movement / dt
                            if rawSpeed <= 120 {
                                ; Low-pass filtering reduces jitter from noisy position reads.
                                alpha := Min(0.65, Max(0.15, dt * 12.0))
                                vx := prev.vx + (dx/dt - prev.vx) * alpha
                                vy := prev.vy + (dy/dt - prev.vy) * alpha
                                vz := prev.vz + (dz/dt - prev.vz) * alpha
                                ; The slider controls lead strength; hard cap prevents wild overshoot.
                                leadSeconds := Min(0.22, Max(0.0, dist / 1000.0 * CFG["PredFactor"]))
                                boneX += vx * leadSeconds
                                boneY += vy * leadSeconds
                                boneZ += vz * leadSeconds
                                PredHistory[playerPtr] := {x: pos.x, y: pos.y, z: pos.z, tick: nowTick, vx: vx, vy: vy, vz: vz}
                            } else {
                                ; Teleport or invalid sample: discard previous motion.
                                PredHistory[playerPtr] := {x: pos.x, y: pos.y, z: pos.z, tick: nowTick, vx: 0.0, vy: 0.0, vz: 0.0}
                            }
                        } else if dt > 0.30 {
                            PredHistory[playerPtr] := {x: pos.x, y: pos.y, z: pos.z, tick: nowTick, vx: 0.0, vy: 0.0, vz: 0.0}
                        }
                    } else {
                        PredHistory[playerPtr] := {x: pos.x, y: pos.y, z: pos.z, tick: nowTick, vx: 0.0, vy: 0.0, vz: 0.0}
                    }
                }

                ; W2S the bone position
                aimPt := WorldToScreen(boneX, boneY, boneZ, vmBuf.Ptr, vpW, vpH)

                if aimPt.vis {
                    ; FOV center = mouse or screen center
                    if CFG["FOVFollowMouse"] {
                        CoordMode("Mouse", "Screen")
                        MouseGetPos(&mX, &mY)
                        fovCX := mX, fovCY := mY
                    } else {
                        fovCX := ScreenW/2, fovCY := ScreenH/2
                    }
                    aDx := aimPt.x - fovCX
                    aDy := aimPt.y - fovCY
                    aDist := Sqrt(aDx*aDx + aDy*aDy)

                    if aDist < CFG["AimFOV"] && dist <= CFG["AimMaxDistance"] {
                        ; Fail closed on missing/unreadable health: never aim at dead targets.
                        humanoid := rig.humanoid
                        if humanoid && OFF.Has("Hum_Health") {
                            enemyHP := ReadF32(humanoid + OFF["Hum_Health"])
                            if enemyHP > 0 && enemyHP <= 100000 {
                                aimCandidates.Push({ptr: playerPtr, name: pName, sx: aimPt.x, sy: aimPt.y
                                    , fovDist: aDist, dist3D: dist, hp: enemyHP, wx: pos.x, wy: pos.y, wz: pos.z})
                            }
                        }
                    }
                }

                ; Draw target marker on locked target
                if AimTarget.locked && AimTarget.ptr = playerPtr && aimPt.vis {
                    GdipDrawEllipse(G, pPenAimTarget, aimPt.x - 8, aimPt.y - 8, 16, 16)
                }

                SkipAimTarget:
            }
        }
    }

    ; ═══════════════════════════════════
    ;  AIM LOGIC — after player loop
    ; ═══════════════════════════════════
    if CFG["AimEnabled"] {
        ; Determine FOV center
        if CFG["FOVFollowMouse"] {
            CoordMode("Mouse", "Screen")
            MouseGetPos(&fmX, &fmY)
            fovDrawX := fmX, fovDrawY := fmY
        } else {
            fovDrawX := ScreenW/2, fovDrawY := ScreenH/2
        }

        ; Draw FOV circle
        if CFG["DrawFOV"] {
            fovR := CFG["AimFOV"]
            GdipDrawEllipse(G, pPenFOV, fovDrawX - fovR, fovDrawY - fovR, fovR*2, fovR*2)
        }

        ; --- SELECT BEST TARGET by priority ---
        if aimCandidates.Length > 0 {
            ; If sticky locked and target still in candidates, keep it
            if CFG["AimLocked"] && AimTarget.locked && CFG["AimPriority"] != "Balanced" {
                for c in aimCandidates {
                    if c.ptr = AimTarget.ptr {
                        bestAimX := c.sx, bestAimY := c.sy
                        bestAimName := c.name, bestAimPtr := c.ptr
                        bestAimWX := c.wx, bestAimWY := c.wy, bestAimWZ := c.wz
                        bestAimFound := true
                        break
                    }
                }
            }

            ; If no sticky match, pick by priority
            if !bestAimFound {
                pri := CFG["AimPriority"]
                bestScore := 999999
                for c in aimCandidates {
                    if pri = "Balanced"
                        ; Cursor-first with a meaningful distance preference.
                        ; A centered target beats a much farther-off-crosshair target.
                        ; Distances are normalized independently to avoid huge range settings
                        ; making physical proximity effectively irrelevant.
                        score := 0.50 * (c.fovDist / Max(1.0, CFG["AimFOV"]))
                            + 0.50 * Min(1.0, c.dist3D / 250.0)
                    else if pri = "Distance"
                        score := c.dist3D
                    else if pri = "Health"
                        score := c.hp
                    else  ; Crosshair
                        score := c.fovDist
                    if score < bestScore {
                        bestScore := score
                        bestAimX := c.sx, bestAimY := c.sy
                        bestAimName := c.name, bestAimPtr := c.ptr
                        bestAimWX := c.wx, bestAimWY := c.wy, bestAimWZ := c.wz
                        bestAimFound := true
                    }
                }
            }
        }

        ; Apply aim if key is held and target found
        aimKeyHeld := GetKeyState(CFG["AimKey"], "P")
        if aimKeyHeld && bestAimFound {
            if AimTarget.ptr != bestAimPtr {
                AimTarget.resX := 0.0
                AimTarget.resY := 0.0
            }
            AimTarget.sx := bestAimX
            AimTarget.sy := bestAimY
            AimTarget.wx := bestAimWX
            AimTarget.wy := bestAimWY
            AimTarget.wz := bestAimWZ
            AimTarget.name := bestAimName
            AimTarget.locked := true
            AimTarget.ptr := bestAimPtr

            if CFG["FOVFollowMouse"] {
                ; --- CURSOR MODE ---
                CoordMode("Mouse", "Screen")
                MouseGetPos(&curX, &curY)
                dCurX := bestAimX - curX
                dCurY := bestAimY - curY
                curDist := Sqrt(dCurX*dCurX + dCurY*dCurY)
                if curDist > 2 {
                    if CFG["SilentAim"] {
                        fX := (dCurX * CFG["SilentStrength"]) + AimTarget.resX
                        fY := (dCurY * CFG["SilentStrength"]) + AimTarget.resY
                        stepX := Integer(fX)
                        stepY := Integer(fY)
                        AimTarget.resX := fX - stepX
                        AimTarget.resY := fY - stepY
                        DllCall("SetCursorPos", "Int", curX + stepX, "Int", curY + stepY)
                    } else {
                        smooth := Max(CFG["AimSmooth"], 1)
                        fX := (dCurX / smooth) + AimTarget.resX
                        fY := (dCurY / smooth) + AimTarget.resY
                        
                        stepX := Integer(fX)
                        stepY := Integer(fY)
                        
                        AimTarget.resX := fX - stepX
                        AimTarget.resY := fY - stepY
                        
                        newX := curX + stepX
                        newY := curY + stepY
                        DllCall("SetCursorPos", "Int", newX, "Int", newY)
                    }
                }
            } else {
                ; --- CAMERA MODE ---
                moveX := bestAimX - ScreenW/2
                moveY := bestAimY - ScreenH/2
                moveDist := Sqrt(moveX*moveX + moveY*moveY)
                if moveDist > 2 {
                    speed := Max(CFG["AimSpeed"], 0.1)
                    if CFG["SilentAim"] {
                        fX := (moveX * speed * CFG["SilentStrength"]) + AimTarget.resX
                        fY := (moveY * speed * CFG["SilentStrength"]) + AimTarget.resY
                        sX := Integer(fX)
                        sY := Integer(fY)
                        AimTarget.resX := fX - sX
                        AimTarget.resY := fY - sY
                        sX := Max(Min(sX, 150), -150)
                        sY := Max(Min(sY, 150), -150)
                        DllCall("mouse_event", "UInt", 0x0001, "Int", sX, "Int", sY, "UInt", 0, "UPtr", 0)
                    } else {
                        smooth := Max(CFG["AimSmooth"], 1)
                        fX := ((moveX / smooth) * speed) + AimTarget.resX
                        fY := ((moveY / smooth) * speed) + AimTarget.resY
                        
                        sX := Integer(fX)
                        sY := Integer(fY)
                        
                        AimTarget.resX := fX - sX
                        AimTarget.resY := fY - sY
                        
                        sX := Max(Min(sX, 80), -80)
                        sY := Max(Min(sY, 80), -80)
                        DllCall("mouse_event", "UInt", 0x0001, "Int", sX, "Int", sY, "UInt", 0, "UPtr", 0)
                    }
                }
            }
        }
        ; Note: key release handled pre-loop

        ; Draw target info text
        if AimTarget.locked && AimTarget.name != "" {
            tgtText := "\x1F3AF " AimTarget.name
            GdipDrawStr(G, tgtText, hFont, hFormat, pBrushName
                , fovDrawX - 100, fovDrawY + CFG["AimFOV"] + 10, 200, 20)
        }
    }

    ; Aim debug (PERF: only built while the diagnostics window is open)
    if dbgOn && CFG["AimEnabled"] {
        dbg .= "--- AIM ---`n"
        if bestAimFound {
            dbg .= "Target: " bestAimName " FOVdist=" Round(bestAimDist) "`n"
            dbg .= "TgtScreen: " Round(bestAimX) "," Round(bestAimY) "`n"
            dX := Round(bestAimX - ScreenW/2)
            dY := Round(bestAimY - ScreenH/2)
            dbg .= "Delta: " dX "," dY
            smooth := Max(CFG["AimSmooth"], 1)
            speed := Max(CFG["AimSpeed"], 0.1)
            dbg .= " → move: " Round((dX / smooth) * speed) "," Round((dY / smooth) * speed) "`n"
        } else {
            dbg .= "No target in FOV`n"
        }
        dbg .= "Key: " CFG["AimKey"] " held=" GetKeyState(CFG["AimKey"], "P")
        dbg .= " locked=" AimTarget.locked "`n"
    }

    if CFG["SafeESP"]
        VantaRenderSafeESP(vmBuf.Ptr, vpW, vpH, localX, localY, localZ)

    dbg .= "Rendered: " rendered "`n"
    UpdateVantaDebug(dbg)

    VantaPresent()
}

; ============================================================
;  INSTANCE TREE HELPERS
; ============================================================
GetHumanoidRootPart(charModel) {
    global OFF
    if !charModel
        return 0
    ; Try via Humanoid -> HumanoidRootPart offset first
    humanoid := FindChildByClassName(charModel, "Humanoid")
    if !humanoid
        humanoid := FindChildByName(charModel, "Humanoid")
    if humanoid {
        hrpPtr := ReadPtr(humanoid + OFF["Hum_RootPart"])
        if hrpPtr
            return hrpPtr
    }
    ; Fallback: search by name (for custom rigs like Rivals)
    names := ["HumanoidRootPart", "Torso", "UpperTorso", "Hitbox", "Head", "Core"]
    Loop names.Length {
        part := FindChildByName(charModel, names[A_Index])
        if part
            return part
    }
    return 0
}

ReadPartPosition(part) {
    global OFF
    ; BasePart -> Primitive -> Position (3 floats), read with one call instead of three
    prim := ReadPtr(part + OFF["BP_Primitive"])
    if !prim
        return {x: 0.0, y: 0.0, z: 0.0}
    if !VantaReadPos(prim, &x, &y, &z)
        return {x: 0.0, y: 0.0, z: 0.0}
    return {x: x, y: y, z: z}
}

; Named-part lookup: direct model children first, then common nested rig containers.
; Does not change player discovery or the existing root fallback.
FindAvatarPart(model, partName) {
    part := FindChildByName(model, partName)
    if part
        return part
    for folderName in ["Character", "Rig", "Body", "Avatar", "Parts"] {
        folder := FindChildByName(model, folderName)
        if folder {
            part := FindChildByName(folder, partName)
            if part
                return part
        }
    }
    return 0
}

GetMeasuredAvatarBox(model, vm, vpW, vpH) {
    ; Use only actual named avatar parts, never the HumanoidRootPart hitbox.
    ; Head top and foot bottoms define vertical extents. Use torso for width.
    head := FindAvatarPart(model, "Head")
    if !head
        return {ok: false, reason: "Head not found (direct or nested)"}
    hp := ReadPartPosition(head)
    hs := ReadPartSize(head)
    if (hs.y <= 0 || hs.y > 5)
        return {ok: false, reason: "Head size invalid"}
    topPt := WorldToScreen(hp.x, hp.y + hs.y / 2, hp.z, vm, vpW, vpH)
    if !topPt.vis
        return {ok: false, reason: "Head projection invalid"}

    footY := 1.0e9
    footX := hp.x, footZ := hp.z
    footCount := 0
    for partName in ["LeftFoot", "RightFoot", "Left Leg", "Right Leg", "LeftLowerLeg", "RightLowerLeg"] {
        part := FindAvatarPart(model, partName)
        if !part
            continue
        fp := ReadPartPosition(part)
        fs := ReadPartSize(part)
        if (fs.y <= 0 || fs.y > 8)
            continue
        y := fp.y - fs.y / 2
        if (y < footY) {
            footY := y
            footX := fp.x, footZ := fp.z
        }
        footCount++
    }
    if !footCount
        return {ok: false, reason: "Feet/legs not found"}
    bottomPt := WorldToScreen(footX, footY, footZ, vm, vpW, vpH)
    if !bottomPt.vis
        return {ok: false, reason: "Feet projection invalid"}
    top := Min(topPt.y, bottomPt.y) - 2
    bottom := Max(topPt.y, bottomPt.y) + 2
    height := bottom - top
    if (height < 8 || height > vpH * 2)
        return {ok: false, reason: "Projected height invalid"}

    ; Use a conservative width derived from measured avatar height. Unlike
    ; the old fallback, the center follows the measured head and feet.
    cx := (topPt.x + bottomPt.x) / 2
    width := height * 0.48
    return {ok: true, left: cx - width/2, right: cx + width/2
        , top: top, bottom: bottom, cx: cx, reason: "head+feet"}
}

VantaGetCachedBodyPart(model, partName) {
    global VantaPartCache
    if !model
        return 0
    if !VantaPartCache.Has(model)
        VantaPartCache[model] := Map()
    parts := VantaPartCache[model]
    if parts.Has(partName)
        return parts[partName]
    ; Cache misses too: most rigs only contain one naming convention.
    part := FindChildByName(model, partName)
    parts[partName] := part
    return part
}

GetCharacterScreenBounds(model, partNames, vm, vpW, vpH) {
    ; Project the 8 corners of each actual body part. Ignore accessories and
    ; the root hitbox, which often extend beyond the visible character.
    left := 1.0e9, top := 1.0e9, right := -1.0e9, bottom := -1.0e9
    visibleParts := 0
    for partName in partNames {
        part := VantaGetCachedBodyPart(model, partName)
        if !part
            continue
        pos := ReadPartPosition(part)
        size := ReadPartSize(part)
        if (size.x <= 0 || size.y <= 0 || size.z <= 0 || size.x > 12 || size.y > 12 || size.z > 12)
            continue
        ; Axis-aligned part extents are an approximation for rotated limbs.
        ; Ignore wildly oversized custom collision/hitbox parts.
        halfX := size.x / 2, halfY := size.y / 2, halfZ := size.z / 2
        validCorners := 0
        Loop 8 {
            i := A_Index - 1
            x := pos.x + ((i & 1) ? halfX : -halfX)
            y := pos.y + ((i & 2) ? halfY : -halfY)
            z := pos.z + ((i & 4) ? halfZ : -halfZ)
            pt := WorldToScreen(x, y, z, vm, vpW, vpH)
            if !pt.vis
                continue
            ; Exclude extreme projection spikes near the camera plane.
            if (Abs(pt.x) > vpW * 3 || Abs(pt.y) > vpH * 3)
                continue
            left := Min(left, pt.x), right := Max(right, pt.x)
            top := Min(top, pt.y), bottom := Max(bottom, pt.y)
            validCorners++
        }
        if validCorners >= 4
            visibleParts++
    }
    if visibleParts < 2 || right <= left || bottom <= top
        return {ok: false}
    ; Small screen-space margin for the drawn rectangle.
    return {ok: true, left: left - 2, top: top - 2, right: right + 2, bottom: bottom + 2}
}

DrawBoneLine(p1, p2, vmBufPtr, vpW, vpH, G, pPenSkeleton) {
    if !p1 || !p2
        return
    pos1 := ReadPartPosition(p1)
    pos2 := ReadPartPosition(p2)
    if pos1.x=0 || pos2.x=0
        return
    s1 := WorldToScreen(pos1.x, pos1.y, pos1.z, vmBufPtr, vpW, vpH)
    s2 := WorldToScreen(pos2.x, pos2.y, pos2.z, vmBufPtr, vpW, vpH)
    if s1.vis && s2.vis
        GdipDrawLine(G, pPenSkeleton, s1.x, s1.y, s2.x, s2.y)
}

ReadPartSize(part) {
    global OFF
    prim := ReadPtr(part + OFF["BP_Primitive"])
    if !prim
        return {x: 2.0, y: 5.5, z: 2.0}
    VantaRead3F(prim + OFF["Prim_Size"], &x, &y, &z)
    return {x: x, y: y, z: z}
}

FindChildByName(parent, targetName) {
    global hProcess, OFF
    if !parent
        return 0
    ; Double-deref children: Instance+ChildrenStart -> vecPtr -> start/end; 16-byte entries
    vecPtr := ReadPtr(parent + OFF["ChildrenStart"])
    if !vecPtr
        return 0
    childStart := ReadPtr(vecPtr)
    childEnd   := ReadPtr(vecPtr + OFF["ChildrenEnd"])
    if !childStart || !childEnd || (childEnd <= childStart)
        return 0
    count := Min((childEnd - childStart) // 16, 500)
    Loop count {
        child := ReadPtr(childStart + (A_Index - 1) * 16)
        if !child
            continue
        ; Name is indirect: Instance+Name -> ptr -> std::string
        if ReadInstanceName(child) = targetName
            return child
    }
    return 0
}

FindChildByClassName(parent, targetClass) {
    global hProcess, OFF
    if !parent
        return 0
    vecPtr := ReadPtr(parent + OFF["ChildrenStart"])
    if !vecPtr
        return 0
    childStart := ReadPtr(vecPtr)
    childEnd   := ReadPtr(vecPtr + OFF["ChildrenEnd"])
    if !childStart || !childEnd || (childEnd <= childStart)
        return 0
    count := Min((childEnd - childStart) // 16, 500)
    Loop count {
        child := ReadPtr(childStart + (A_Index - 1) * 16)
        if !child
            continue
        desc := ReadPtr(child + OFF["ClassDescriptor"])
        if !desc
            continue
        ; ClassName is also indirect: ClassDesc+ClassName -> ptr -> std::string
        namePtr := ReadPtr(desc + OFF["ClassName"])
        if !namePtr
            continue
        if ReadRbxString(namePtr) = targetClass
            return child
    }
    return 0
}

; ============================================================
;  WORLD TO SCREEN (ViewMatrix projection)
; ============================================================
WorldToScreen(wx, wy, wz, pVM, vpW, vpH) {
    global RobloxClientX, RobloxClientY, RobloxClientW, RobloxClientH
    ; Row-major 4x4 view-projection matrix
    ; Row 3 = perspective/w row
    m30 := NumGet(pVM, 48, "Float")
    m31 := NumGet(pVM, 52, "Float")
    m32 := NumGet(pVM, 56, "Float")
    m33 := NumGet(pVM, 60, "Float")

    w := m30 * wx + m31 * wy + m32 * wz + m33
    if w < 0.001
        return {x: 0, y: 0, vis: false}

    ; Row 0 = X clip
    m00 := NumGet(pVM,  0, "Float")
    m01 := NumGet(pVM,  4, "Float")
    m02 := NumGet(pVM,  8, "Float")
    m03 := NumGet(pVM, 12, "Float")

    ; Row 1 = Y clip
    m10 := NumGet(pVM, 16, "Float")
    m11 := NumGet(pVM, 20, "Float")
    m12 := NumGet(pVM, 24, "Float")
    m13 := NumGet(pVM, 28, "Float")

    x := m00 * wx + m01 * wy + m02 * wz + m03
    y := m10 * wx + m11 * wy + m12 * wz + m13

    ndcX := x / w
    ndcY := y / w

    return {
        x: RobloxClientX + (RobloxClientW / 2) * (1 + ndcX),
        y: RobloxClientY + (RobloxClientH / 2) * (1 - ndcY),
        vis: true
    }
}

; ============================================================
;  LOW-LEVEL MEMORY READ
; ============================================================
RPM(hProc, addr, pBuf, size) {
    bytesRead := 0
    DllCall("ReadProcessMemory", "Ptr", hProc, "Ptr", addr, "Ptr", pBuf, "UPtr", size, "UPtr*", &bytesRead)
    return bytesRead
}

; PERF: these run hundreds of times per frame, so they reuse one static buffer instead of
; allocating a new Buffer per read. A failed read returns 0, exactly as before.
ReadPtr(addr) {
    global hProcess
    static buf := Buffer(8, 0)
    return DllCall("ReadProcessMemory", "Ptr", hProcess, "Ptr", addr, "Ptr", buf.Ptr, "UPtr", 8, "Ptr", 0, "Int")
        ? NumGet(buf, 0, "UInt64") : 0
}

ReadF32(addr) {
    global hProcess
    static buf := Buffer(4, 0)
    return DllCall("ReadProcessMemory", "Ptr", hProcess, "Ptr", addr, "Ptr", buf.Ptr, "UPtr", 4, "Ptr", 0, "Int")
        ? NumGet(buf, 0, "Float") : 0.0
}

ReadI32(addr) {
    global hProcess
    static buf := Buffer(4, 0)
    return DllCall("ReadProcessMemory", "Ptr", hProcess, "Ptr", addr, "Ptr", buf.Ptr, "UPtr", 4, "Ptr", 0, "Int")
        ? NumGet(buf, 0, "Int") : 0
}
WPM(hProcess, address, pBuffer, size) {
    bytesWritten := 0
    return DllCall("WriteProcessMemory", "Ptr", hProcess, "Ptr", address, "Ptr", pBuffer, "UInt", size, "PtrP", &bytesWritten)
}

WriteVec3(addr, x, y, z) {
    global hProcess
    if !IsNumber(x)
        x := 0.0
    if !IsNumber(y)
        y := 0.0
    if !IsNumber(z)
        z := 0.0
    buf := Buffer(12, 0)
    NumPut("Float", Float(x), buf, 0)
    NumPut("Float", Float(y), buf, 4)
    NumPut("Float", Float(z), buf, 8)
    WPM(hProcess, addr, buf.Ptr, 12)
}

WriteF32(addr, val) {
    global hProcess
    if !IsNumber(val)
        val := 0.0
    buf := Buffer(4, 0)
    NumPut("Float", Float(val), buf, 0)
    WPM(hProcess, addr, buf.Ptr, 4)
}

WriteI8(addr, val) {
    global hProcess
    if !IsNumber(val)
        val := 0
    buf := Buffer(1, 0)
    NumPut("UChar", Integer(val), buf, 0)
    WPM(hProcess, addr, buf.Ptr, 1)
}

WriteI32(addr, val) {
    global hProcess
    if !IsNumber(val)
        val := 0
    buf := Buffer(4, 0)
    NumPut("Int", Integer(val), buf, 0)
    WPM(hProcess, addr, buf.Ptr, 4)
}

ReadRbxString(addr) {
    global hProcess
    if !addr || addr < 0x10000
        return ""

    strStruct := Buffer(32, 0)
    if !RPM(hProcess, addr, strStruct.Ptr, 32)
        return ""

    strLen := NumGet(strStruct, 16, "UInt64")
    capacity := NumGet(strStruct, 24, "UInt64")

    ; Sanity
    if strLen <= 0 || strLen > 256 || capacity > 0xFFFFFFFF
        return ""

    if capacity <= 15 {
        ; SSO: inline in first 16 bytes — extract ASCII byte by byte
        return ExtractASCII(strStruct.Ptr, Min(strLen, 15))
    }

    ; Heap pointer
    strPtr := NumGet(strStruct, 0, "UInt64")
    if strPtr < 0x10000 || strPtr > 0x7FFFFFFFFFFF
        return ""

    readLen := Min(strLen, 127)
    strBuf := Buffer(readLen + 1, 0)
    if !RPM(hProcess, strPtr, strBuf.Ptr, readLen)
        return ""
    return ExtractASCII(strBuf.Ptr, readLen)
}

; Safe ASCII extraction — no StrGet, no crash
ExtractASCII(ptr, maxLen) {
    result := ""
    Loop maxLen {
        ch := NumGet(ptr, A_Index - 1, "UChar")
        if ch = 0
            break
        if ch < 32 || ch > 126
            return result  ; stop at non-printable
        result .= Chr(ch)
    }
    return result
}

; Read Instance name: Instance+Name -> pointer -> std::string
ReadInstanceClass(instance) {
    global OFF
    if !instance || !OFF.Has("ClassDescriptor") || !OFF.Has("ClassName")
        return ""
    descriptor := ReadPtr(instance + OFF["ClassDescriptor"])
    if !descriptor
        return ""
    field := descriptor + OFF["ClassName"]
    indirect := ReadPtr(field)
    if indirect >= 0x10000 && indirect < 0x7FFFFFFFFFFF {
        name := ReadRbxString(indirect)
        if name != ""
            return name
    }
    return ReadRbxString(field)
}

ProbeInstanceNameOffset(workspacePtr, playersPtr) {
    ; Avoid guessing an offset: the same candidate must decode both
    ; known service names. Never writes to Roblox process memory.
    if !workspacePtr || !playersPtr
        return 0
    Loop 64 {
        candidate := 0x20 + (A_Index - 1) * 8
        w := ReadNameAtOffset(workspacePtr, candidate)
        if w != "Workspace"
            continue
        p := ReadNameAtOffset(playersPtr, candidate)
        if p = "Players"
            return candidate
    }
    return 0
}

ReadNameAtOffset(instance, candidate) {
    if !instance
        return ""
    field := instance + candidate
    namePtr := ReadPtr(field)
    if namePtr >= 0x10000 && namePtr < 0x7FFFFFFFFFFF {
        result := ReadRbxString(namePtr)
        if result != ""
            return result
    }
    return ReadRbxString(field)
}

ReadInstanceName(instance) {
    global OFF
    if !instance || !OFF.Has("InstanceName") || !OFF["InstanceName"]
        return ""
    field := instance + OFF["InstanceName"]
    ; Roblox builds can store a pointer to a string object, or the
    ; string object inline. Only accept plausible, printable names.
    namePtr := ReadPtr(field)
    if namePtr >= 0x10000 && namePtr < 0x7FFFFFFFFFFF {
        name := ReadRbxString(namePtr)
        if name != ""
            return name
    }
    return ReadRbxString(field)
}

; ============================================================
;  MODULE BASE VIA TOOLHELP
; ============================================================
GetModuleBase(pid, moduleName) {
    ; TH32CS_SNAPMODULE | TH32CS_SNAPMODULE32
    hSnap := DllCall("CreateToolhelp32Snapshot", "UInt", 0x18, "UInt", pid, "Ptr")
    if hSnap = -1 || hSnap = 0
        return 0

    ; MODULEENTRY32W on x64:
    ;   dwSize:         4 bytes @ 0
    ;   th32ModuleID:   4 bytes @ 4
    ;   th32ProcessID:  4 bytes @ 8
    ;   GlblcntUsage:   4 bytes @ 12
    ;   ProccntUsage:   4 bytes @ 16
    ;   (padding):      4 bytes @ 20
    ;   modBaseAddr:    8 bytes @ 24  <-- pointer
    ;   modBaseSize:    4 bytes @ 32
    ;   (padding):      4 bytes @ 36
    ;   hModule:        8 bytes @ 40  <-- pointer
    ;   szModule[256]:  512 bytes @ 48
    ;   szExePath[260]: 520 bytes @ 560
    ;   Total: 1080 bytes
    meSize := 1080
    me := Buffer(meSize, 0)
    NumPut("UInt", meSize, me, 0)

    if !DllCall("Module32FirstW", "Ptr", hSnap, "Ptr", me.Ptr) {
        DllCall("CloseHandle", "Ptr", hSnap)
        return 0
    }

    Loop {
        szModule := StrGet(me.Ptr + 48, 256, "UTF-16")
        if szModule = moduleName {
            base := NumGet(me, 24, "UPtr")  ; modBaseAddr @ offset 24
            DllCall("CloseHandle", "Ptr", hSnap)
            return base
        }
        if !DllCall("Module32NextW", "Ptr", hSnap, "Ptr", me.Ptr)
            break
    }

    DllCall("CloseHandle", "Ptr", hSnap)
    return 0
}

; ============================================================
;  UI CALLBACKS
; ============================================================
ToggleESP() {
    global ESPEnabled, chkEnabled, ctlStatus
    ESPEnabled := !ESPEnabled
    chkEnabled.Value := ESPEnabled
    ctlStatus.Text := "Status: ESP " (ESPEnabled ? "ENABLED ✓" : "DISABLED ✗")
    ToolTip("ESP: " (ESPEnabled ? "ON" : "OFF"), 10, 10)
    SetTimer(() => ToolTip(), -1500)
}

ToggleDebug() {
    global CFG, chkDebug, VantaDebugGui, VantaDebugLastTick
    CFG["ShowDebug"] := !CFG["ShowDebug"]
    chkDebug.Value := CFG["ShowDebug"]
    VantaDebugLastTick := 0
    if CFG["ShowDebug"] {
        EnsureVantaDebugWindow()
        VantaDebugGui.Show("NA")
        UpdateVantaDebug("Waiting for next ESP frame...", true)
    } else if IsObject(VantaDebugGui) {
        VantaDebugGui.Hide()
    }
}

EnsureVantaDebugWindow() {
    global VantaDebugGui, VantaDebugText
    if IsObject(VantaDebugGui)
        return
    VantaDebugGui := Gui("+AlwaysOnTop +ToolWindow +Resize", "VANTA | ESP Diagnostics (F3)")
    VantaDebugGui.BackColor := "151515"
    VantaDebugGui.SetFont("s10 cFFFFFF", "Consolas")
    VantaDebugText := VantaDebugGui.Add("Edit", "x10 y10 w570 h380 ReadOnly -Wrap VScroll", "Waiting for ESP data...")
    VantaDebugGui.OnEvent("Close", (*) => ToggleDebug())
    VantaDebugGui.OnEvent("Size", (guiObj, minMax, w, h) => VantaDebugText.Move(10, 10, Max(100, w-20), Max(70, h-20)))
    VantaDebugGui.Show("x20 y80 w590 h400 NA")
}

UpdateVantaDebug(info, force := false) {
    global CFG, VantaDebugText, VantaDebugLastTick
    if !CFG["ShowDebug"]
        return
    if !force && A_TickCount - VantaDebugLastTick < 1000
        return
    EnsureVantaDebugWindow()
    VantaDebugLastTick := A_TickCount
    ; Cap the text to avoid unbounded diagnostic output from large servers.
    VantaDebugText.Value := SubStr(info, 1, 12000)
}

ToggleUI() {
    global settingsGui
    static uiVisible := true
    uiVisible := !uiVisible
    if uiVisible
        settingsGui.Show()
    else
        settingsGui.Hide()
}

ChangeSilentAimToggleKey(*) {
    global CFG, ddlSilentToggle
    oldKey := CFG["SilentAimToggleKey"]
    newKey := ddlSilentToggle.Text
    if (newKey = oldKey)
        return
    if (newKey = CFG["BoneCycleKey"]) {
        MsgBox("That key is already used for bone cycling.", "VANTA")
        ddlSilentToggle.Text := oldKey
        return
    }
    try HotKey(oldKey, "Off")
    CFG["SilentAimToggleKey"] := newKey
    HotKey(newKey, (*) => ToggleAim(), "On")
}

ToggleAim() {
    global CFG, chkAimEnabled, ctlStatus
    CFG["AimEnabled"] := !CFG["AimEnabled"]
    chkAimEnabled.Value := CFG["AimEnabled"]
    ctlStatus.Text := "  ● Aimbot " (CFG["AimEnabled"] ? "ENABLED" : "DISABLED")
}


; F8 cycles target body parts while keeping the GUI dropdown in sync.
VantaCycleAimBone() {
    global CFG, ddlBone
    bones := ["Head", "Neck", "Torso", "Pelvis", "Random"]
    current := CFG["AimBone"]
    nextIndex := 1
    for index, name in bones {
        if name = current {
            nextIndex := Mod(index, bones.Length) + 1
            break
        }
    }
    CFG["AimBone"] := bones[nextIndex]
    ddlBone.Choose(nextIndex)
    ToolTip("VANTA target: " CFG["AimBone"] "  [" CFG["BoneCycleKey"] " to cycle]")
    SetTimer(() => ToolTip(), -1000)
    SaveConfig()
}

VantaESPAlpha(color) {
    global CFG
    alpha := (color >> 24) & 255
    alpha := Round(alpha * Max(0, Min(100, CFG["ESPOpacity"])) / 100)
    return (alpha << 24) | (color & 0xFFFFFF)
}

VantaSetESPOpacity(value) {
    global CFG, lblESPOpacity
    global pPenBox, pPenSnapline, pPenSkeleton
    global pBrushName, pBrushHealth, pBrushHealthBg, pBrushDist, pBrushShadow
    CFG["ESPOpacity"] := value
    lblESPOpacity.Text := value "%"
    ; Replace cached drawing resources only when slider changes.
    GdipDeletePen(pPenBox)
    pPenBox := GdipCreatePen(VantaESPAlpha(CFG["BoxColor"]), CFG["BoxThickness"])
    GdipDeletePen(pPenSnapline)
    pPenSnapline := GdipCreatePen(VantaESPAlpha(CFG["SnaplineColor"]), 1)
    GdipDeletePen(pPenSkeleton)
    pPenSkeleton := GdipCreatePen(VantaESPAlpha(CFG["SkeletonColor"]), 1)
    GdipDeleteBrush(pBrushName)
    pBrushName := GdipCreateSolidBrush(VantaESPAlpha(CFG["NameColor"]))
    GdipDeleteBrush(pBrushHealth)
    pBrushHealth := GdipCreateSolidBrush(VantaESPAlpha(CFG["HealthColor"]))
    GdipDeleteBrush(pBrushHealthBg)
    pBrushHealthBg := GdipCreateSolidBrush(VantaESPAlpha(CFG["HealthBgColor"]))
    GdipDeleteBrush(pBrushDist)
    pBrushDist := GdipCreateSolidBrush(VantaESPAlpha(0xFFCCCCCC))
    GdipDeleteBrush(pBrushShadow)
    pBrushShadow := GdipCreateSolidBrush(VantaESPAlpha(0xC0000000))
    SaveConfig()
}

VantaSetOverlayOpacity(value) {
    global CFG, lblOverlayOpacity, VantaForceFull
    VantaForceFull := true      ; the blend value applies on the next update: re-present everything
    CFG["OverlayOpacity"] := value
    lblOverlayOpacity.Text := value "%"
    SaveConfig()
}

VantaChangeBoneCycleKey(ctrl, *) {
    global CFG, ddlBoneCycleKey
    oldKey := CFG["BoneCycleKey"]
    newKey := ctrl.Text
    reserved := ["F1", "F2", "F3", "F4", "F5", "F6", "F11"]
    for key in reserved {
        if (newKey = key) {
            MsgBox("That key is reserved for another VANTA feature.", "VANTA")
            ctrl.Text := oldKey
            return
        }
    }
    if (newKey = CFG["SilentAimToggleKey"]) {
        MsgBox("That key is already used for the Silent Aim toggle.", "VANTA")
        ctrl.Text := oldKey
        return
    }
    if (newKey = oldKey)
        return
    try HotKey(oldKey, "Off")
    CFG["BoneCycleKey"] := newKey
    HotKey(newKey, (*) => VantaCycleAimBone(), "On")
    SaveConfig()
}

SaveConfig() {
    global CFG, Whitelist
    try FileDelete("config.ini")
    for k, v in CFG
        IniWrite(v, "config.ini", "Settings", k)
    ; Store manual teammates independently of the game's Team property.
    names := ""
    for key, displayName in Whitelist
        names .= (names = "" ? "" : "|") displayName
    IniWrite(names, "config.ini", "ManualTeammates", "Usernames")
}

LoadConfig() {
    global CFG, Whitelist
    if !FileExist("config.ini")
        return
    for k, v in CFG {
        try {
            val := IniRead("config.ini", "Settings", k)
            if IsNumber(val) {
                if InStr(val, ".")
                    CFG[k] := Float(val)
                else
                    CFG[k] := Integer(val)
            } else {
                if val = "true" || val = "True" || val = "1"
                    CFG[k] := true
                else if val = "false" || val = "False" || val = "0"
                    CFG[k] := false
                else
                    CFG[k] := val
            }
        }
    }
    try {
        savedNames := IniRead("config.ini", "ManualTeammates", "Usernames", "")
        for name in StrSplit(savedNames, "|") {
            name := Trim(name)
            if name != ""
                Whitelist[StrLower(name)] := name
        }
    }
}

VantaSetESPColor(kind, name) {
    global CFG, pPenBox, pPenSkeleton
    colors := Map("Red", 0xFFFF2020, "Green", 0xFF00FF40, "White", 0xFFFFFFFF
        , "Orange", 0xFFFFA500, "Cyan", 0xFF00FFFF, "Purple", 0xFFB060FF)
    if !colors.Has(name)
        return
    if (kind = "box") {
        CFG["BoxColor"] := colors[name]
        GdipDeletePen(pPenBox)
        pPenBox := GdipCreatePen(CFG["BoxColor"], 1)
    } else {
        CFG["SkeletonColor"] := colors[name]
        GdipDeletePen(pPenSkeleton)
        pPenSkeleton := GdipCreatePen(VantaESPAlpha(CFG["SkeletonColor"]), 1)
    }
}

CleanupAndExit() {
    global
    DllCall("winmm\timeEndPeriod", "UInt", 1)
    SaveConfig()
    SetTimer(ESPLoop, 0)
    GdipDeletePen(pPenBox)
    GdipDeletePen(pPenSkeleton)
    GdipDeletePen(pPenSnapline)
    GdipDeletePen(pPenFOV)
    GdipDeletePen(pPenAimTarget)
    GdipDeleteBrush(pBrushName)
    GdipDeleteBrush(pBrushHealth)
    GdipDeleteBrush(pBrushHealthBg)
    GdipDeleteBrush(pBrushDist)
    GdipDeleteBrush(pBrushShadow)
    GdipDeleteBrush(pBrushSafeIntact)
    GdipDeleteBrush(pBrushSafeBroken)
    GdipDeleteBrush(pBrushClear)
    GdipDeletePen(pPenSafeIntact)
    GdipDeletePen(pPenSafeBroken)
    GdipDeleteFont(hFont)
    GdipDeleteFont(hFontSmall)
    GdipDeleteFontFamily(hFamily)
    GdipDeleteStringFormat(hFormat)
    DllCall("SelectObject", "Ptr", hdcMem, "Ptr", obm)
    DllCall("DeleteObject", "Ptr", hbm)
    DllCall("DeleteDC", "Ptr", hdcMem)
    GdipDeleteGraphics(G)
    GdipShutdown(pToken)
    if hProcess
        DllCall("CloseHandle", "Ptr", hProcess)
    ExitApp
}

; ============================================================
;  GDI+ WRAPPERS (self-contained, no external lib)
; ============================================================
GdipStartup() {
    si := Buffer(24, 0)
    NumPut("UInt", 1, si, 0)
    token := 0
    DllCall("gdiplus\GdiplusStartup", "UPtr*", &token, "Ptr", si.Ptr, "Ptr", 0)
    return token
}

GdipShutdown(token) {
    DllCall("gdiplus\GdiplusShutdown", "UPtr", token)
}

GdipGraphicsFromHDC(hdc) {
    p := 0
    DllCall("gdiplus\GdipCreateFromHDC", "Ptr", hdc, "Ptr*", &p)
    return p
}

GdipDeleteGraphics(p) {
    DllCall("gdiplus\GdipDeleteGraphics", "Ptr", p)
}

GdipSetSmoothingMode(p, m) {
    DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", p, "Int", m)
}

GdipSetTextRenderingHint(p, h) {
    DllCall("gdiplus\GdipSetTextRenderingHint", "Ptr", p, "Int", h)
}

GdipGraphicsClear(p, c) {
    DllCall("gdiplus\GdipGraphicsClear", "Ptr", p, "UInt", c)
}

GdipCreatePen(c, w) {
    pen := 0
    DllCall("gdiplus\GdipCreatePen1", "UInt", c, "Float", w, "Int", 2, "Ptr*", &pen)
    return pen
}

GdipDeletePen(p) {
    DllCall("gdiplus\GdipDeletePen", "Ptr", p)
}

GdipCreateSolidBrush(c) {
    b := 0
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", c, "Ptr*", &b)
    return b
}

GdipDeleteBrush(b) {
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", b)
}

; VANTA-style compact corner hitbox: 8 crisp corner strokes, no fill.
VantaDrawCornerBox(g, pen, x, y, w, h) {
    if w < 3 || h < 4
        return
    cx := Max(3, Min(w * 0.25, 14))
    cy := Max(3, Min(h * 0.25, 14))
    GdipDrawLine(g, pen, x, y, x + cx, y)
    GdipDrawLine(g, pen, x, y, x, y + cy)
    GdipDrawLine(g, pen, x + w - cx, y, x + w, y)
    GdipDrawLine(g, pen, x + w, y, x + w, y + cy)
    GdipDrawLine(g, pen, x, y + h - cy, x, y + h)
    GdipDrawLine(g, pen, x, y + h, x + cx, y + h)
    GdipDrawLine(g, pen, x + w - cx, y + h, x + w, y + h)
    GdipDrawLine(g, pen, x + w, y + h - cy, x + w, y + h)
}

; The draw wrappers also record the bounding box of everything drawn this frame (VantaD*), so
; only that area has to be erased and handed to the compositor. Margins cover pen width.
GdipDrawRectangle(g, pen, x, y, w, h) {
    global VantaDL, VantaDT, VantaDR, VantaDB
    DllCall("gdiplus\GdipDrawRectangle", "Ptr", g, "Ptr", pen
        , "Float", x, "Float", y, "Float", w, "Float", h)
    if x - 6 < VantaDL
        VantaDL := x - 6
    if y - 6 < VantaDT
        VantaDT := y - 6
    if x + w + 6 > VantaDR
        VantaDR := x + w + 6
    if y + h + 6 > VantaDB
        VantaDB := y + h + 6
}

GdipFillRectangle(g, b, x, y, w, h) {
    global VantaDL, VantaDT, VantaDR, VantaDB
    DllCall("gdiplus\GdipFillRectangle", "Ptr", g, "Ptr", b
        , "Float", x, "Float", y, "Float", w, "Float", h)
    if x - 2 < VantaDL
        VantaDL := x - 2
    if y - 2 < VantaDT
        VantaDT := y - 2
    if x + w + 2 > VantaDR
        VantaDR := x + w + 2
    if y + h + 2 > VantaDB
        VantaDB := y + h + 2
}

GdipDrawLine(g, pen, x1, y1, x2, y2) {
    global VantaDL, VantaDT, VantaDR, VantaDB
    DllCall("gdiplus\GdipDrawLine", "Ptr", g, "Ptr", pen
        , "Float", x1, "Float", y1, "Float", x2, "Float", y2)
    lo := x1 < x2 ? x1 : x2
    hi := x1 < x2 ? x2 : x1
    if lo - 6 < VantaDL
        VantaDL := lo - 6
    if hi + 6 > VantaDR
        VantaDR := hi + 6
    lo := y1 < y2 ? y1 : y2
    hi := y1 < y2 ? y2 : y1
    if lo - 6 < VantaDT
        VantaDT := lo - 6
    if hi + 6 > VantaDB
        VantaDB := hi + 6
}

GdipDrawEllipse(g, pen, x, y, w, h) {
    global VantaDL, VantaDT, VantaDR, VantaDB
    DllCall("gdiplus\GdipDrawEllipseI", "Ptr", g, "Ptr", pen
        , "Int", Round(x), "Int", Round(y), "Int", Round(w), "Int", Round(h))
    if x - 6 < VantaDL
        VantaDL := x - 6
    if y - 6 < VantaDT
        VantaDT := y - 6
    if x + w + 6 > VantaDR
        VantaDR := x + w + 6
    if y + h + 6 > VantaDB
        VantaDB := y + h + 6
}

GdipFillEllipse(g, brush, x, y, w, h) {
    global VantaDL, VantaDT, VantaDR, VantaDB
    DllCall("gdiplus\GdipFillEllipseI", "Ptr", g, "Ptr", brush
        , "Int", Round(x), "Int", Round(y), "Int", Round(w), "Int", Round(h))
    if x - 3 < VantaDL
        VantaDL := x - 3
    if y - 3 < VantaDT
        VantaDT := y - 3
    if x + w + 3 > VantaDR
        VantaDR := x + w + 3
    if y + h + 3 > VantaDB
        VantaDB := y + h + 3
}

GdipCreateFontFamily(name) {
    f := 0
    DllCall("gdiplus\GdipCreateFontFamilyFromName", "WStr", name, "Ptr", 0, "Ptr*", &f)
    return f
}

GdipDeleteFontFamily(f) {
    DllCall("gdiplus\GdipDeleteFontFamily", "Ptr", f)
}

GdipCreateFont(fam, size, style) {
    f := 0
    DllCall("gdiplus\GdipCreateFont", "Ptr", fam, "Float", size, "Int", style, "Int", 2, "Ptr*", &f)
    return f
}

GdipDeleteFont(f) {
    DllCall("gdiplus\GdipDeleteFont", "Ptr", f)
}

GdipCreateStringFormat(flags) {
    f := 0
    DllCall("gdiplus\GdipCreateStringFormat", "Int", flags, "UInt", 0, "Ptr*", &f)
    return f
}

GdipSetStringFormatAlign(f, a) {
    DllCall("gdiplus\GdipSetStringFormatAlign", "Ptr", f, "Int", a)
}

GdipDeleteStringFormat(f) {
    DllCall("gdiplus\GdipDeleteStringFormat", "Ptr", f)
}

GdipDrawStr(g, str, font, fmt, brush, x, y, w, h) {
    global VantaDL, VantaDT, VantaDR, VantaDB
    static rc := Buffer(16, 0)
    NumPut("Float", x, rc, 0)
    NumPut("Float", y, rc, 4)
    NumPut("Float", w, rc, 8)
    NumPut("Float", h, rc, 12)
    DllCall("gdiplus\GdipDrawString", "Ptr", g, "WStr", str, "Int", -1
        , "Ptr", font, "Ptr", rc.Ptr, "Ptr", fmt, "Ptr", brush)
    if x - 6 < VantaDL
        VantaDL := x - 6
    if y - 6 < VantaDT
        VantaDT := y - 6
    if x + w + 6 > VantaDR
        VantaDR := x + w + 6
    if y + h + 6 > VantaDB
        VantaDB := y + h + 6
}

CreateDIBSection(w, h) {
    bi := Buffer(40, 0)
    NumPut("UInt", 40, bi, 0)
    NumPut("Int", w, bi, 4)
    NumPut("Int", -h, bi, 8)
    NumPut("UShort", 1, bi, 12)
    NumPut("UShort", 32, bi, 14)
    pBits := 0
    return DllCall("CreateDIBSection", "Ptr", 0, "Ptr", bi.Ptr, "UInt", 0
        , "UPtr*", &pBits, "Ptr", 0, "UInt", 0, "Ptr")
}

UpdateLayeredWin(hwnd, hdc, w, h) {
    global CFG
    ptSrc := Buffer(8, 0)
    sz := Buffer(8, 0)
    NumPut("Int", w, sz, 0)
    NumPut("Int", h, sz, 4)
    bf := Buffer(4, 0)
    NumPut("UChar", 1, bf, 0)
    NumPut("UChar", 0, bf, 1)
    NumPut("UChar", Round(Max(0, Min(100, CFG["OverlayOpacity"])) * 255 / 100), bf, 2)
    NumPut("UChar", 1, bf, 3)
    ptDst := Buffer(8, 0)
    DllCall("UpdateLayeredWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", ptDst.Ptr
        , "Ptr", sz.Ptr, "Ptr", hdc, "Ptr", ptSrc.Ptr, "UInt", 0, "Ptr", bf.Ptr, "UInt", 2)
}


; ============================================================
; VANTA SAFE ESP - external read-only overlay
; Uses the validated safe tree, position reader and BoolValue.Value=0xA0.
; F11 toggles markers. Safe pointers refreshed every 250 ms.
; ============================================================
VantaToggleSafeESP() {
    global CFG, chkSafeESP
    CFG["SafeESP"] := !CFG["SafeESP"]
    chkSafeESP.Value := CFG["SafeESP"]
    ToolTip("Safe ESP: " (CFG["SafeESP"] ? "ON" : "OFF"), 20, 45)
    SetTimer(() => ToolTip(), -1100)
}

VantaRefreshSafeCache() {
    global Workspace, OFF, PID, VantaSafeCache, VantaSafeLastScan, VantaSafeLastState, VantaSafeCachePID
    now := A_TickCount
    if PID != VantaSafeCachePID {
        VantaSafeCache := []
        VantaSafeCachePID := PID
        VantaSafeLastScan := 0
        VantaSafeLastState := 0
    }
    if !Workspace || !OFF.Has("ChildrenStart") || !OFF.Has("ChildrenEnd")
        return
    ; Structure scan: finds every safe and caches its pointers. It decodes the name of every
    ; child, so it runs every 2 s instead of every 250 ms (that cost used to hitch the overlay).
    if now - VantaSafeLastScan >= 2000 {
        VantaSafeLastScan := now
        found := []
        mapPtr := FindChildByName(Workspace, "Map")
        folder := mapPtr ? FindChildByName(mapPtr, "BredMakurz") : 0
        if !folder {
            VantaSafeCache := []
            return
        }
        vec := ReadPtr(folder + OFF["ChildrenStart"])
        first := vec ? ReadPtr(vec) : 0
        last := vec ? ReadPtr(vec + OFF["ChildrenEnd"]) : 0
        if !first || last <= first || last - first > 1000000
            return
        Loop Min((last - first) // 16, 500) {
            safe := ReadPtr(first + (A_Index - 1) * 16)
            if !safe
                continue
            name := ReadInstanceName(safe)
            kind := SubStr(name, 1, 9) = "SmallSafe" ? "Small" : (SubStr(name, 1, 10) = "MediumSafe" ? "Medium" : "")
            if kind = ""
                continue
            part := FindChildByName(safe, "PosPart")
            if !part
                part := FindChildByName(safe, "HingePart")
            values := FindChildByName(safe, "Values")
            brokenObj := values ? FindChildByName(values, "Broken") : 0
            if part && brokenObj {
                prim := ReadPtr(part + OFF["BP_Primitive"])
                if prim
                    found.Push({name: name, kind: kind, part: part, brokenObj: brokenObj, prim: prim
                        , raw: 0, x: 0.0, y: 0.0, z: 0.0, ok: false})
            }
        }
        VantaSafeCache := found
        VantaSafeLastState := 0
    }
    ; State refresh: broken flag and position, 8 times a second with one small read each.
    ; The per-frame renderer reuses these values, so it makes no memory reads of its own.
    if now - VantaSafeLastState >= 120 {
        VantaSafeLastState := now
        for item in VantaSafeCache {
            item.ok := false
            if !VantaReadByte(item.brokenObj + 0xA0, &raw)
                continue
            if raw != 0 && raw != 1
                continue
            if !VantaReadPos(item.prim, &sx, &sy, &sz)
                continue
            if (sx = 0 && sy = 0 && sz = 0)
                continue
            if Abs(sx) > 1000000 || Abs(sy) > 1000000 || Abs(sz) > 1000000
                continue
            item.raw := raw
            item.x := sx
            item.y := sy
            item.z := sz
            item.ok := true
        }
    }
}

VantaRenderSafeESP(vm, vpW, vpH, lx, ly, lz) {
    global CFG, G, hFontSmall, hFormat
    global pBrushSafeIntact, pBrushSafeBroken, pPenSafeIntact, pPenSafeBroken
    global VantaSafeCache, RobloxClientX, RobloxClientY, RobloxClientW, RobloxClientH
    VantaRefreshSafeCache()
    if VantaSafeCache.Length = 0
        return
    ; View matrix rows are read once for the whole list. The projection is the same maths as
    ; WorldToScreen (desktop coordinates), without creating an object per safe per frame.
    m00 := NumGet(vm, 0, "Float"), m01 := NumGet(vm, 4, "Float"), m02 := NumGet(vm, 8, "Float"), m03 := NumGet(vm, 12, "Float")
    m10 := NumGet(vm, 16, "Float"), m11 := NumGet(vm, 20, "Float"), m12 := NumGet(vm, 24, "Float"), m13 := NumGet(vm, 28, "Float")
    m30 := NumGet(vm, 48, "Float"), m31 := NumGet(vm, 52, "Float"), m32 := NumGet(vm, 56, "Float"), m33 := NumGet(vm, 60, "Float")
    hw := RobloxClientW / 2, hh := RobloxClientH / 2
    ox := RobloxClientX + hw, oy := RobloxClientY + hh
    maxDist := CFG["SafeMaxDistance"]
    showBroken := CFG["SafeShowBroken"]
    for item in VantaSafeCache {
        if !item.ok
            continue
        raw := item.raw
        if raw = 1 && !showBroken
            continue
        wx := item.x, wy := item.y, wz := item.z
        dx := wx - lx, dy := wy - ly, dz := wz - lz
        dist := Sqrt(dx*dx + dy*dy + dz*dz)
        if dist > maxDist
            continue
        w := m30 * wx + m31 * wy + m32 * wz + m33
        if w < 0.001
            continue
        sx := ox + hw * ((m00 * wx + m01 * wy + m02 * wz + m03) / w)
        sy := oy - hh * ((m10 * wx + m11 * wy + m12 * wz + m13) / w)
        if sx < RobloxClientX || sy < RobloxClientY
            continue
        if sx > RobloxClientX + RobloxClientW || sy > RobloxClientY + RobloxClientH
            continue
        brush := raw = 0 ? pBrushSafeIntact : pBrushSafeBroken
        pen := raw = 0 ? pPenSafeIntact : pPenSafeBroken
        ; Perspective-inspired distance scaling: nearby safes are prominent,
        ; distant safes are tiny. Uses distance rather than a fixed 10px circle.
        radius := Max(1.5, Min(9.0, 1.5 + 9.0 / (1 + dist / 85.0)))
        diameter := Round(radius * 2)
        centerOffset := Floor(diameter / 2)
        GdipDrawEllipse(G, pen, Round(sx) - centerOffset, Round(sy) - centerOffset, diameter, diameter)
        ; Hide far-away labels to prevent a wall of identical-looking text.
        ; Dots remain visible up to the configured maximum distance.
        if dist <= 700 {
            status := raw = 0 ? "Intact" : "Broken"
            label := item.kind " Safe | " status " | " Round(dist) "s"
            GdipDrawStr(G, label, hFontSmall, hFormat, brush, sx - 105, sy - 26, 210, 20)
        }
    }
}

; ============================================================
;  PERFORMANCE HELPERS (optimized build)
; ============================================================

; ---- pacing -------------------------------------------------
VantaQueryRefreshHz() {
    hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
    hz := 60
    if hdc {
        hz := DllCall("GetDeviceCaps", "Ptr", hdc, "Int", 116, "Int")    ; VREFRESH
        DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)
    }
    return (hz >= 30 && hz <= 1000) ? hz : 60
}

; Timer period for active drawing: one frame per display refresh (or CFG["TargetFPS"]).
VantaActivePeriod() {
    global CFG, VantaRefreshHz
    fps := (IsNumber(CFG["TargetFPS"]) && CFG["TargetFPS"] > 0) ? CFG["TargetFPS"] : VantaRefreshHz
    return Max(1, Floor(1000 / fps))
}

; Re-arms the ESPLoop timer only when the period actually changes.
VantaSetPace(ms) {
    global VantaPaceMs
    if ms = VantaPaceMs
        return
    VantaPaceMs := ms
    SetTimer(ESPLoop, ms)
}

; Writes the status label only when the text changed (a GUI update per frame is not free).
VantaStatus(text) {
    global ctlStatus
    static last := ""
    if text == last
        return
    last := text
    ctlStatus.Text := text
}

; ---- frame begin / present ----------------------------------
VantaBeginFrame() {
    global G, CFG, pBrushClear
    global RobloxClientX, RobloxClientY, RobloxClientW, RobloxClientH
    global VantaForceFull, VantaDirtyOK, VantaPHas, VantaPL, VantaPT, VantaPR, VantaPB
    DllCall("gdiplus\GdipResetClip", "Ptr", G)
    if VantaForceFull || !VantaDirtyOK || !CFG["FastPresent"] {
        GdipGraphicsClear(G, 0x00000000)                      ; same full clear as the original
    } else if VantaPHas {
        VantaClearRect(VantaPL, VantaPT, VantaPR, VantaPB)    ; only what was drawn last frame
    }
    DllCall("gdiplus\GdipSetClipRectI", "Ptr", G, "Int", RobloxClientX
        , "Int", RobloxClientY, "Int", RobloxClientW, "Int", RobloxClientH, "Int", 0)
}

; Erases a rectangle to fully transparent using SourceCopy, so it does not depend on how
; GdipGraphicsClear treats clip regions.
VantaClearRect(l, t, r, b) {
    global G, ScreenW, ScreenH, pBrushClear
    l := Max(0, Floor(l)), t := Max(0, Floor(t))
    r := Min(ScreenW, Ceil(r)), b := Min(ScreenH, Ceil(b))
    if r <= l || b <= t
        return
    DllCall("gdiplus\GdipSetCompositingMode", "Ptr", G, "Int", 1)     ; SourceCopy
    DllCall("gdiplus\GdipFillRectangleI", "Ptr", G, "Ptr", pBrushClear
        , "Int", l, "Int", t, "Int", r - l, "Int", b - t)
    DllCall("gdiplus\GdipSetCompositingMode", "Ptr", G, "Int", 0)     ; SourceOver
}

; Hands the finished frame to the compositor. Only the union of last frame's and this frame's
; drawing is updated, and nothing at all is sent when nothing was or is on screen.
VantaPresent() {
    global ScreenW, ScreenH, hwndESP, hdcMem, CFG
    global VantaDL, VantaDT, VantaDR, VantaDB, VantaPL, VantaPT, VantaPR, VantaPB
    global VantaPHas, VantaForceFull, VantaDirtyOK
    has := (VantaDL < VantaDR && VantaDT < VantaDB)
    if !VantaDirtyOK || !CFG["FastPresent"] {
        UpdateLayeredWin(hwndESP, hdcMem, ScreenW, ScreenH)
        VantaForceFull := true       ; the next fast frame starts from a fully presented state
        VantaPHas := false
        VantaDL := 1.0e9, VantaDT := 1.0e9, VantaDR := -1.0e9, VantaDB := -1.0e9
        return
    }
    if !VantaForceFull && !has && !VantaPHas
        return
    if VantaForceFull {
        l := 0, t := 0, r := ScreenW, b := ScreenH
    } else {
        l := 1.0e9, t := 1.0e9, r := -1.0e9, b := -1.0e9
        if VantaPHas {
            l := VantaPL, t := VantaPT, r := VantaPR, b := VantaPB
        }
        if has {
            if VantaDL < l
                l := VantaDL
            if VantaDT < t
                t := VantaDT
            if VantaDR > r
                r := VantaDR
            if VantaDB > b
                b := VantaDB
        }
        l := Max(0, Floor(l)), t := Max(0, Floor(t))
        r := Min(ScreenW, Ceil(r)), b := Min(ScreenH, Ceil(b))
    }
    if r > l && b > t {
        if !VantaULWDirty(l, t, r, b) {
            ; UpdateLayeredWindowIndirect is unavailable or refused: use the original full update
            ; from now on.
            VantaDirtyOK := false
            UpdateLayeredWin(hwndESP, hdcMem, ScreenW, ScreenH)
        }
    }
    VantaForceFull := false
    VantaPHas := has
    if has {
        VantaPL := VantaDL, VantaPT := VantaDT, VantaPR := VantaDR, VantaPB := VantaDB
    }
    VantaDL := 1.0e9, VantaDT := 1.0e9, VantaDR := -1.0e9, VantaDB := -1.0e9
}

; UpdateLayeredWindowIndirect with a dirty rectangle (x64 UPDATELAYEREDWINDOWINFO, 80 bytes).
VantaULWDirty(l, t, r, b) {
    global hwndESP, hdcMem, ScreenW, ScreenH, CFG
    static info := Buffer(80, 0)
    static ptDst := Buffer(8, 0)
    static ptSrc := Buffer(8, 0)
    static sz := Buffer(8, 0)
    static bf := Buffer(4, 0)
    static rcDirty := Buffer(16, 0)
    NumPut("Int", ScreenW, sz, 0)
    NumPut("Int", ScreenH, sz, 4)
    NumPut("UChar", 0, bf, 0)                    ; AC_SRC_OVER
    NumPut("UChar", 0, bf, 1)
    NumPut("UChar", Round(Max(0, Min(100, CFG["OverlayOpacity"])) * 255 / 100), bf, 2)
    NumPut("UChar", 1, bf, 3)                    ; AC_SRC_ALPHA
    NumPut("Int", l, rcDirty, 0)
    NumPut("Int", t, rcDirty, 4)
    NumPut("Int", r, rcDirty, 8)
    NumPut("Int", b, rcDirty, 12)
    NumPut("UInt", 80, info, 0)                  ; cbSize
    NumPut("Ptr", 0, info, 8)                    ; hdcDst
    NumPut("Ptr", ptDst.Ptr, info, 16)           ; pptDst
    NumPut("Ptr", sz.Ptr, info, 24)              ; psize
    NumPut("Ptr", hdcMem, info, 32)              ; hdcSrc
    NumPut("Ptr", ptSrc.Ptr, info, 40)           ; pptSrc
    NumPut("UInt", 0, info, 48)                  ; crKey
    NumPut("Ptr", bf.Ptr, info, 56)              ; pblend
    NumPut("UInt", 2, info, 64)                  ; ULW_ALPHA
    NumPut("Ptr", rcDirty.Ptr, info, 72)         ; prcDirty
    return DllCall("UpdateLayeredWindowIndirect", "Ptr", hwndESP, "Ptr", info.Ptr, "Int")
}

; ---- small readers ------------------------------------------
VantaRead3F(addr, &x, &y, &z) {
    global hProcess
    static buf := Buffer(12, 0)
    if !DllCall("ReadProcessMemory", "Ptr", hProcess, "Ptr", addr, "Ptr", buf.Ptr, "UPtr", 12, "Ptr", 0, "Int") {
        x := 0.0, y := 0.0, z := 0.0
        return false
    }
    x := NumGet(buf, 0, "Float"), y := NumGet(buf, 4, "Float"), z := NumGet(buf, 8, "Float")
    return true
}

; Position of a Primitive (not of a part): one 12-byte read.
VantaReadPos(prim, &x, &y, &z) {
    global OFF
    if !prim {
        x := 0.0, y := 0.0, z := 0.0
        return false
    }
    return VantaRead3F(prim + OFF["Prim_Position"], &x, &y, &z)
}

VantaReadByte(addr, &b) {
    global hProcess
    static buf := Buffer(1, 0)
    if !DllCall("ReadProcessMemory", "Ptr", hProcess, "Ptr", addr, "Ptr", buf.Ptr, "UPtr", 1, "Ptr", 0, "Int") {
        b := 0
        return false
    }
    b := NumGet(buf, 0, "UChar")
    return true
}

; Reads an Instance's whole child array (16-byte records, pointer first) in one call.
; Returns the Buffer (or 0) and sets count.
VantaReadChildren(parent, &count, maxCount := 500) {
    global OFF, hProcess
    count := 0
    if !parent
        return 0
    vecPtr := ReadPtr(parent + OFF["ChildrenStart"])
    if !vecPtr
        return 0
    childStart := ReadPtr(vecPtr)
    childEnd := ReadPtr(vecPtr + OFF["ChildrenEnd"])
    if !childStart || !childEnd || childEnd <= childStart
        return 0
    n := Min((childEnd - childStart) // 16, maxCount)
    buf := Buffer(n * 16, 0)
    if !RPM(hProcess, childStart, buf.Ptr, n * 16)
        return 0
    count := n
    return buf
}

; Same search order as the original inline fallback (Workspace, then Characters, Live, Players).
VantaFindFallbackChar(workspace, pName) {
    charModel := FindChildByName(workspace, pName)
    if !charModel {
        folderChars := FindChildByName(workspace, "Characters")
        if folderChars
            charModel := FindChildByName(folderChars, pName)
    }
    if !charModel {
        folderLive := FindChildByName(workspace, "Live")
        if folderLive
            charModel := FindChildByName(folderLive, pName)
    }
    if !charModel {
        folderPlayers := FindChildByName(workspace, "Players")
        if folderPlayers
            charModel := FindChildByName(folderPlayers, pName)
    }
    return charModel
}

; ---- rig cache ----------------------------------------------
; A rig record holds everything about a character that does not change from frame to frame:
; humanoid, root part, and for each body part its Primitive pointer and size. Per frame only
; positions are read (one 12-byte read per part). Records refresh every 5 to 7.5 s, sooner
; while incomplete (the character may still be loading) and when a position read fails.
VantaBuildRig(model, now, attempts) {
    global OFF, VantaBodySet
    rig := {model: model, hrp: 0, hrpPrim: 0, hrpSize: {x: 2.0, y: 5.5, z: 2.0}, humanoid: 0
        , parts: [], hp: 100.0, maxHp: 100.0, hpTick: 0
        , rebuildAt: 0, lastUsed: now, measuredRetry: 0, attempts: attempts}
    rig.humanoid := FindChildByClassName(model, "Humanoid")
    rig.hrp := GetHumanoidRootPart(model)
    if rig.hrp {
        rig.hrpPrim := ReadPtr(rig.hrp + OFF["BP_Primitive"])
        if rig.hrpPrim
            rig.hrpSize := ReadPartSize(rig.hrp)
    }
    ; One pass over the model's children instead of one full scan per body-part name.
    buf := VantaReadChildren(model, &n)
    if buf {
        seen := Map()
        seen.CaseSense := "Off"
        Loop n {
            child := NumGet(buf, (A_Index - 1) * 16, "UInt64")
            if !child
                continue
            nm := ReadInstanceName(child)
            if nm = "" || !VantaBodySet.Has(nm) || seen.Has(nm)
                continue
            seen[nm] := true
            prim := ReadPtr(child + OFF["BP_Primitive"])
            if !prim
                continue
            psz := ReadPartSize(child)
            if (psz.x <= 0 || psz.y <= 0 || psz.z <= 0 || psz.x > 12 || psz.y > 12 || psz.z > 12)
                continue
            rig.parts.Push({prim: prim, hx: psz.x / 2, hy: psz.y / 2, hz: psz.z / 2})
        }
    }
    if rig.hrp && rig.parts.Length >= 6 {
        rig.attempts := 0
        rig.rebuildAt := now + 5000 + Random(0, 2500)
    } else {
        rig.attempts := attempts + 1
        rig.rebuildAt := now + Min(400 * (2 ** Min(attempts, 4)), 5000)
    }
    return rig
}

VantaGetRig(model, now) {
    global VantaRigCache
    rig := VantaRigCache.Has(model) ? VantaRigCache[model] : 0
    if rig && now < rig.rebuildAt {
        rig.lastUsed := now
        return rig
    }
    rig := VantaBuildRig(model, now, rig ? rig.attempts : 0)
    VantaRigCache[model] := rig
    return rig
}

VantaPruneRigs(now) {
    global VantaRigCache
    stale := []
    for model, rig in VantaRigCache {
        if now - rig.lastUsed > 10000
            stale.Push(model)
    }
    for model in stale
        VantaRigCache.Delete(model)
}

; Screen-space bounds of a character from its cached body parts.
; Near players: all 8 corners of every part, as before, but computed incrementally from the
; part centre (clip-space deltas per half-extent) with the matrix read once. In a numeric
; comparison against the original per-corner projection this matched to about 1e-11 px.
; Far players (beyond CFG["LodDistance"]): every part is projected once and its screen extent
; derived from the half-extent deltas. Measured against the original on simulated R15 rigs:
; median 0.4 px, 95th percentile about 1.5 px at 300 studs, 0.8 px at 600 studs.
VantaRigBounds(rig, vm, vpW, vpH, far) {
    global OFF, hProcess, RobloxClientX, RobloxClientY, RobloxClientW, RobloxClientH
    static pb := Buffer(12, 0)
    m00 := NumGet(vm, 0, "Float"), m01 := NumGet(vm, 4, "Float"), m02 := NumGet(vm, 8, "Float"), m03 := NumGet(vm, 12, "Float")
    m10 := NumGet(vm, 16, "Float"), m11 := NumGet(vm, 20, "Float"), m12 := NumGet(vm, 24, "Float"), m13 := NumGet(vm, 28, "Float")
    m30 := NumGet(vm, 48, "Float"), m31 := NumGet(vm, 52, "Float"), m32 := NumGet(vm, 56, "Float"), m33 := NumGet(vm, 60, "Float")
    hw := RobloxClientW / 2, hh := RobloxClientH / 2
    ox := RobloxClientX + hw, oy := RobloxClientY + hh
    limX := vpW * 3, limY := vpH * 3
    posOff := OFF["Prim_Position"]
    left := 1.0e9, top := 1.0e9, right := -1.0e9, bottom := -1.0e9
    visibleParts := 0
    for part in rig.parts {
        if !DllCall("ReadProcessMemory", "Ptr", hProcess, "Ptr", part.prim + posOff, "Ptr", pb.Ptr, "UPtr", 12, "Ptr", 0, "Int")
            continue
        px := NumGet(pb, 0, "Float"), py := NumGet(pb, 4, "Float"), pz := NumGet(pb, 8, "Float")
        hx := part.hx, hy := part.hy, hz := part.hz
        X0 := m00 * px + m01 * py + m02 * pz + m03
        Y0 := m10 * px + m11 * py + m12 * pz + m13
        W0 := m30 * px + m31 * py + m32 * pz + m33
        aX := m00 * hx, bX := m01 * hy, cX := m02 * hz
        aY := m10 * hx, bY := m11 * hy, cY := m12 * hz
        if far {
            if W0 < 0.001
                continue
            inv := 1.0 / W0
            ccx := ox + hw * X0 * inv
            ccy := oy - hh * Y0 * inv
            if Abs(ccx) > limX || Abs(ccy) > limY
                continue
            ex := hw * (Abs(aX) + Abs(bX) + Abs(cX)) * inv
            ey := hh * (Abs(aY) + Abs(bY) + Abs(cY)) * inv
            if ccx - ex < left
                left := ccx - ex
            if ccx + ex > right
                right := ccx + ex
            if ccy - ey < top
                top := ccy - ey
            if ccy + ey > bottom
                bottom := ccy + ey
            visibleParts++
            continue
        }
        aW := m30 * hx, bW := m31 * hy, cW := m32 * hz
        valid := 0
        Loop 2 {
            sgz := A_Index * 2 - 3
            Wz := W0 + sgz * cW, Xz := X0 + sgz * cX, Yz := Y0 + sgz * cY
            Loop 2 {
                sgy := A_Index * 2 - 3
                Wy := Wz + sgy * bW, Xy := Xz + sgy * bX, Yy := Yz + sgy * bY
                Loop 2 {
                    sgx := A_Index * 2 - 3
                    w := Wy + sgx * aW
                    if w < 0.001
                        continue
                    inv := 1.0 / w
                    x := ox + hw * (Xy + sgx * aX) * inv
                    y := oy - hh * (Yy + sgx * aY) * inv
                    if Abs(x) > limX || Abs(y) > limY
                        continue
                    if x < left
                        left := x
                    if x > right
                        right := x
                    if y < top
                        top := y
                    if y > bottom
                        bottom := y
                    valid++
                }
            }
        }
        if valid >= 4
            visibleParts++
    }
    if visibleParts < 2 || right <= left || bottom <= top
        return {ok: false}
    return {ok: true, left: left - 2, top: top - 2, right: right + 2, bottom: bottom + 2}
}
