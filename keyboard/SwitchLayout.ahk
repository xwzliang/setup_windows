#SingleInstance Force

; AutoHotkey's hidden main window starts with the absolute script path.
; Close only sibling layouts, leaving other scripts and checkouts alone.
DetectHiddenWindows true
for layoutName in ["keyboard_setup.ahk", "keyboard_setup_mac_keyboard.ahk", "keyboard_setup_win.ahk"] {
    if layoutName != A_ScriptName && (id := WinExist(A_ScriptDir "\" layoutName " - AutoHotkey v ahk_class AutoHotkey"))
        WinClose id
}
