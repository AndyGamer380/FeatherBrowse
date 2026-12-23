; ============================================================================
; main.asm - Entry point, WebView2Loader dynamic boot, WndProc, message loop
; Pure x86-64 NASM Assembly for Windows 10 (assembled with NASM + w64devkit)
; ============================================================================

bits 64
default rel

%include "win64.inc"

extern ExitProcess
extern GetModuleHandleW
extern GetModuleFileNameW
extern CreateDirectoryW
extern LoadLibraryW
extern GetProcAddress
extern SetProcessDPIAware
extern CoInitializeEx
extern CoUninitialize
extern RegisterClassExW
extern CreateWindowExW
extern ShowWindow
extern UpdateWindow
extern GetMessageW
extern TranslateMessage
extern DispatchMessageW
extern DefWindowProcW
extern PostQuitMessage
extern BeginPaint
extern EndPaint
extern GetClientRect
extern MoveWindow
extern GetKeyState
extern SetTimer
extern KillTimer
extern SetFocus
extern SendMessageW
extern SetWindowLongPtrW
extern LoadCursorW
extern LoadIconW
extern CreateFontW
extern DeleteObject
extern CreateSolidBrush
extern SetBkColor
extern SetTextColor
extern MessageBoxW
extern ShellExecuteW
extern SHGetFolderPathW
extern lstrlenW
extern lstrcpyW
extern lstrcatW

extern Com_InitPerTabHandlers
extern g_envOptions
extern g_envCompletedHandler
extern Tab_OpenNew
extern Tab_Close
extern Tab_RefreshOrStop
extern Tab_GoBack
extern Tab_GoForward
extern Tab_Cycle
extern Tab_ResizeActive
extern Tab_SuspendIdle
extern g_activeTab
extern UI_RecalcTabLayout
extern UI_PaintHeader
extern UI_OnMouseMove
extern UI_OnMouseLeave
extern UI_OnMouseDown
extern UI_OnDoubleClick
extern UI_OnSetCursor
extern UI_EditSubclassProc

global main
global g_hwnd
global g_hwndAddress
global g_origEditProc
global g_hFontUi
global g_pEnv
global g_addressFocused
global g_isStarting

section .rdata align=8
strClassName:       dw __utf16__("FeatherBrowseAsmWnd"), 0
strAppName:         dw __utf16__("FeatherBrowse"), 0
strEditClass:       dw __utf16__("EDIT"), 0
strPlaceholder:     dw __utf16__("Search or enter website address"), 0
strFontName:        dw __utf16__("Segoe UI"), 0
strLoaderDll:       dw __utf16__("WebView2Loader.dll"), 0
strLoaderSubdir:    dw __utf16__("runtimes\win-x64\native\WebView2Loader.dll"), 0
strCreateEnvProc:   db "CreateCoreWebView2EnvironmentWithOptions", 0
strProfileSuffix:   dw __utf16__("\FeatherBrowse"), 0
strProfileLeaf:     dw __utf16__("\FeatherBrowse\Profile"), 0
strInstallerName:   dw __utf16__("MicrosoftEdgeWebview2Setup.exe"), 0
strOpenVerb:        dw __utf16__("open"), 0
strMissingLoader:   dw __utf16__("WebView2Loader.dll was not found beside FeatherBrowseAsm.exe."), 0
strMissingRuntime:  dw __utf16__("Windows 10 WebView2 Runtime is not installed. Run the bundled MicrosoftEdgeWebview2Setup.exe installer now?"), 0
strEnvError:        dw __utf16__("Could not initialize the WebView2 browser engine."), 0

section .data align=8
g_hwnd:             dq 0
g_hwndAddress:      dq 0
g_origEditProc:     dq 0
g_hFontUi:          dq 0
g_hBrushAddr:       dq 0
g_pEnv:             dq 0
g_addressFocused:   dd 0
g_isStarting:       dd 1

section .bss align=16
g_hInstance:        resq 1
g_profileDir:       resw 512
g_exeDir:           resw 512
g_pathBuf:          resw 512
g_wndClass:         resb 80             ; WNDCLASSEXW (80 bytes on Win64)
g_msg:              resb 48             ; MSG (48 bytes on Win64)
g_paintStruct:      resb 72             ; PAINTSTRUCT (72 bytes on Win64)

section .text

; ============================================================================
; main - zero-CRT Windows entry point (ld -e main --subsystem windows)
; ============================================================================
main:
    sub rsp, 40                 ; entry%16==8, 40 -> rsp%16==0

    ; Crisp text on 125%/150% laptop displays
    call SetProcessDPIAware

    ; STA COM required by WebView2
    xor ecx, ecx
    mov edx, COINIT_APARTMENTTHREADED
    call CoInitializeEx

    call Com_InitPerTabHandlers

    xor ecx, ecx
    call GetModuleHandleW
    mov [g_hInstance], rax

    ; Create UI font (Segoe UI, -15px ~= 9.5pt @ 96dpi)
    ; CreateFontW takes 14 args -> allocate extra stack in helper
    call CreateUiFont

    ; Create background brush for search box
    mov ecx, CLR_ADDR_BG
    call CreateSolidBrush
    mov [g_hBrushAddr], rax

    ; Register main window class
    mov dword [g_wndClass + 0], 80                      ; cbSize
    mov dword [g_wndClass + 4], (CS_HREDRAW | CS_VREDRAW | CS_DBLCLKS)
    lea rax, [WndProc]
    mov [g_wndClass + 8], rax                           ; lpfnWndProc
    mov dword [g_wndClass + 16], 0                      ; cbClsExtra
    mov dword [g_wndClass + 20], 0                      ; cbWndExtra
    mov rax, [g_hInstance]
    mov [g_wndClass + 24], rax                          ; hInstance
    ; Optional icon id 101 from resources.rc (falls back cleanly if null)
    mov rcx, [g_hInstance]
    mov edx, 101
    call LoadIconW
    mov [g_wndClass + 32], rax                          ; hIcon
    xor ecx, ecx
    mov edx, IDC_ARROW
    call LoadCursorW
    mov [g_wndClass + 40], rax                          ; hCursor
    mov qword [g_wndClass + 48], 0                      ; hbrBackground (we paint everything)
    mov qword [g_wndClass + 56], 0                      ; lpszMenuName
    lea rax, [strClassName]
    mov [g_wndClass + 64], rax                          ; lpszClassName
    mov rax, [g_wndClass + 32]
    mov [g_wndClass + 72], rax                          ; hIconSm

    lea rcx, [g_wndClass]
    call RegisterClassExW

    ; Create main window (1040 x 680)
    sub rsp, 64
    xor ecx, ecx                                        ; dwExStyle
    lea rdx, [strClassName]
    lea r8, [strAppName]
    mov r9d, (WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN)
    mov dword [rsp + 32], CW_USEDEFAULT                 ; X
    mov dword [rsp + 40], CW_USEDEFAULT                 ; Y
    mov dword [rsp + 48], 1040                          ; Width
    mov dword [rsp + 56], 680                           ; Height
    mov qword [rsp + 64], 0                             ; hWndParent
    mov qword [rsp + 72], 0                             ; hMenu
    mov rax, [g_hInstance]
    mov [rsp + 80], rax                                 ; hInstance
    mov qword [rsp + 88], 0                             ; lpParam
    call CreateWindowExW
    add rsp, 64

    mov [g_hwnd], rax
    test rax, rax
    jz .exit

    mov rcx, rax
    mov edx, SW_SHOWNORMAL
    call ShowWindow
    mov rcx, [g_hwnd]
    call UpdateWindow

    ; Open initial blank Start Tab & initialize WebView2 environment
    xor ecx, ecx
    mov edx, TRUE
    call Tab_OpenNew

    call InitWebView2Environment

    ; Focus search bar on launch
    mov rcx, [g_hwndAddress]
    call SetFocus

    ; Standard Win32 message loop with global keyboard shortcuts
.msg_loop:
    lea rcx, [g_msg]
    xor edx, edx
    xor r8d, r8d
    xor r9d, r9d
    call GetMessageW
    test eax, eax
    jle .done

    ; Intercept browser shortcuts BEFORE DispatchMessageW
    cmp dword [g_msg + 8], WM_KEYDOWN
    jne .dispatch
    call HandleGlobalShortcut
    test eax, eax
    jnz .msg_loop

.dispatch:
    lea rcx, [g_msg]
    call TranslateMessage
    lea rcx, [g_msg]
    call DispatchMessageW
    jmp .msg_loop

.done:
    call CoUninitialize
.exit:
    xor ecx, ecx
    call ExitProcess

; ============================================================================
; CreateUiFont - calls CreateFontW with 14 arguments cleanly
; ============================================================================
CreateUiFont:
    sub rsp, 120                ; 14 args -> 14*8=112, round to 120 (entry%16==8 -> rsp%16==0)
    mov ecx, -15                                        ; cHeight
    xor edx, edx                                        ; cWidth
    xor r8d, r8d                                        ; cEscapement
    xor r9d, r9d                                        ; cOrientation
    mov dword [rsp + 32], FW_NORMAL                     ; cWeight
    mov dword [rsp + 40], 0                             ; bItalic
    mov dword [rsp + 48], 0                             ; bUnderline
    mov dword [rsp + 56], 0                             ; bStrikeOut
    mov dword [rsp + 64], DEFAULT_CHARSET               ; iCharSet
    mov dword [rsp + 72], 0                             ; iOutPrecision
    mov dword [rsp + 80], 0                             ; iClipPrecision
    mov dword [rsp + 88], CLEARTYPE_QUALITY             ; iQuality
    mov dword [rsp + 96], 0                             ; iPitchAndFamily
    lea rax, [strFontName]
    mov [rsp + 104], rax                                ; pszFaceName
    call CreateFontW
    mov [g_hFontUi], rax
    add rsp, 120
    ret

; ============================================================================
; HandleGlobalShortcut - Ctrl+T, Ctrl+W, Ctrl+R/F5, Ctrl+L, Ctrl+Tab
; Returns eax = 1 if handled, 0 otherwise
; ============================================================================
HandleGlobalShortcut:
    sub rsp, 40
    mov rax, [g_msg + 16]       ; wParam (virtual key)

    cmp eax, VK_F5
    je .do_refresh

    ; Alt+Left / Alt+Right (Back / Forward)
    mov ecx, VK_MENU
    call GetKeyState
    test ax, 0x8000
    jz .chk_ctrl
    mov rax, [g_msg + 16]
    cmp eax, VK_LEFT
    je .do_back
    cmp eax, VK_RIGHT
    je .do_forward

.chk_ctrl:
    ; Check Ctrl key state
    mov ecx, VK_CONTROL
    call GetKeyState
    test ax, 0x8000
    jz .not_handled

    mov rax, [g_msg + 16]
    cmp eax, VK_T
    je .do_new_tab
    cmp eax, VK_W
    je .do_close_tab
    cmp eax, VK_R
    je .do_refresh
    cmp eax, VK_L
    je .do_focus_addr
    cmp eax, VK_TAB
    je .do_cycle
    jmp .not_handled

.do_new_tab:
    xor ecx, ecx
    mov edx, TRUE
    call Tab_OpenNew
    mov rcx, [g_hwndAddress]
    call SetFocus
    mov eax, 1
    jmp .out

.do_close_tab:
    mov rcx, [g_activeTab]
    test rcx, rcx
    js .handled
    call Tab_Close
.handled:
    mov eax, 1
    jmp .out

.do_refresh:
    call Tab_RefreshOrStop
    mov eax, 1
    jmp .out

.do_back:
    call Tab_GoBack
    mov eax, 1
    jmp .out

.do_forward:
    call Tab_GoForward
    mov eax, 1
    jmp .out

.do_focus_addr:
    mov rcx, [g_hwndAddress]
    call SetFocus
    mov rcx, [g_hwndAddress]
    mov edx, EM_SETSEL
    xor r8d, r8d
    mov r9, -1
    call SendMessageW
    mov eax, 1
    jmp .out

.do_cycle:
    mov ecx, VK_SHIFT
    call GetKeyState
    test ax, 0x8000
    jz .cycle_next
    mov ecx, -1
    jmp .cycle_go
.cycle_next:
    mov ecx, 1
.cycle_go:
    call Tab_Cycle
    mov eax, 1
    jmp .out

.not_handled:
    xor eax, eax
.out:
    add rsp, 40
    ret

; ============================================================================
; GetExeDirectory - fills g_exeDir with directory containing our .exe
; ============================================================================
GetExeDirectory:
    sub rsp, 40
    xor ecx, ecx
    lea rdx, [g_exeDir]
    mov r8d, 512
    call GetModuleFileNameW
    lea rcx, [g_exeDir]
    mov rdx, rcx
    test eax, eax
    jz .done
    lea r8, [rcx + rax*2]
.scan:
    cmp r8, rdx
    jle .done
    sub r8, 2
    cmp word [r8], '\'
    jne .scan
    mov word [r8 + 2], 0
.done:
    add rsp, 40
    ret

; ============================================================================
; InitWebView2Environment - loads WebView2Loader.dll & calls CreateEnvironment
; ============================================================================
InitWebView2Environment:
    push rbx
    sub rsp, 48                 ; 8 + 48 = 56 -> rsp%16==0

    call GetExeDirectory

    ; Build profile directory under %LocalAppData%\FeatherBrowse\Profile
    xor ecx, ecx
    mov edx, CSIDL_LOCAL_APPDATA
    xor r8d, r8d
    xor r9d, r9d
    lea rax, [g_profileDir]
    mov [rsp + 32], rax
    call SHGetFolderPathW

    lea rcx, [g_profileDir]
    lea rdx, [strProfileSuffix]
    call lstrcatW
    lea rcx, [g_profileDir]
    xor edx, edx
    call CreateDirectoryW

    lea rcx, [g_profileDir]
    call lstrlenW
    lea rdx, [g_profileDir]
    lea rcx, [rdx + rax*2]
    mov word [rcx + 0], '\'
    mov word [rcx + 2], 'P'
    mov word [rcx + 4], 'r'
    mov word [rcx + 6], 'o'
    mov word [rcx + 8], 'f'
    mov word [rcx + 10], 'i'
    mov word [rcx + 12], 'l'
    mov word [rcx + 14], 'e'
    mov word [rcx + 16], 0
    lea rcx, [g_profileDir]
    xor edx, edx
    call CreateDirectoryW

    ; Try loading WebView2Loader.dll from beside EXE first
    lea rcx, [g_exeDir]
    lea rdx, [g_pathBuf]
    call lstrcpyW
    lea rcx, [g_pathBuf]
    lea rdx, [strLoaderDll]
    call lstrcatW
    lea rcx, [g_pathBuf]
    call LoadLibraryW
    test rax, rax
    jnz .loaded

    ; Fallback: runtimes\win-x64\native\WebView2Loader.dll
    lea rcx, [g_exeDir]
    lea rdx, [g_pathBuf]
    call lstrcpyW
    lea rcx, [g_pathBuf]
    lea rdx, [strLoaderSubdir]
    call lstrcatW
    lea rcx, [g_pathBuf]
    call LoadLibraryW
    test rax, rax
    jnz .loaded

    ; Missing WebView2Loader.dll
    mov rcx, [g_hwnd]
    lea rdx, [strMissingLoader]
    lea r8, [strAppName]
    mov r9d, (MB_OK | MB_ICONERROR)
    call MessageBoxW
    jmp .done

.loaded:
    mov rcx, rax
    lea rdx, [strCreateEnvProc]
    call GetProcAddress
    test rax, rax
    jz .env_fail
    mov rbx, rax

    ; CreateCoreWebView2EnvironmentWithOptions(NULL, profileDir, &envOptions, &envHandler)
    xor ecx, ecx
    lea rdx, [g_profileDir]
    lea r8, [g_envOptions]
    lea r9, [g_envCompletedHandler]
    call rbx
    test eax, eax
    jns .done

    ; If WebView2 Runtime is missing (HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND) = 0x80070002)
    cmp eax, 0x80070002
    jne .env_fail

    mov rcx, [g_hwnd]
    lea rdx, [strMissingRuntime]
    lea r8, [strAppName]
    mov r9d, (MB_YESNO | MB_ICONINFORMATION)
    call MessageBoxW
    cmp eax, IDYES
    jne .done

    lea rcx, [g_exeDir]
    lea rdx, [g_pathBuf]
    call lstrcpyW
    lea rcx, [g_pathBuf]
    lea rdx, [strInstallerName]
    call lstrcatW

    sub rsp, 16
    mov rcx, [g_hwnd]
    lea rdx, [strOpenVerb]
    lea r8, [g_pathBuf]
    xor r9d, r9d
    mov qword [rsp + 32], 0
    mov dword [rsp + 40], SW_SHOWNORMAL
    call ShellExecuteW
    add rsp, 16
    jmp .done

.env_fail:
    mov rcx, [g_hwnd]
    lea rdx, [strEnvError]
    lea r8, [strAppName]
    mov r9d, (MB_OK | MB_ICONERROR)
    call MessageBoxW

.done:
    add rsp, 48
    pop rbx
    ret

; ============================================================================
; WndProc - Main window procedure
; ============================================================================
WndProc:
    ; rcx=hwnd, edx=msg, r8=wParam, r9=lParam
    push rbx
    push rsi
    push rdi
    push r12
    sub rsp, 40                 ; 32 + 40 = 72 -> rsp%16==0
    mov rbx, rcx
    mov esi, edx
    mov rdi, r8
    mov r12, r9

    cmp esi, WM_CREATE
    je .on_create
    cmp esi, WM_SIZE
    je .on_size
    cmp esi, WM_PAINT
    je .on_paint
    cmp esi, WM_ERASEBKGND
    je .ret_one
    cmp esi, WM_CTLCOLOREDIT
    je .on_ctlcoloredit
    cmp esi, WM_MOUSEMOVE
    je .on_mousemove
    cmp esi, WM_MOUSELEAVE
    je .on_mouseleave
    cmp esi, WM_LBUTTONDOWN
    je .on_lbuttondown
    cmp esi, WM_MBUTTONDOWN
    je .on_mbuttondown
    cmp esi, WM_LBUTTONDBLCLK
    je .on_dblclick
    cmp esi, WM_SETCURSOR
    je .on_setcursor
    cmp esi, WM_GETMINMAXINFO
    je .on_minmax
    cmp esi, WM_TIMER
    je .on_timer
    cmp esi, WM_DESTROY
    je .on_destroy
    jmp .default

.on_create:
    ; Save hwnd early so UI_RecalcTabLayout works inside WM_CREATE
    mov [g_hwnd], rbx

    ; Create the unified Search / Address EDIT control (the ONLY child Win32 control)
    sub rsp, 64
    xor ecx, ecx
    lea rdx, [strEditClass]
    xor r8d, r8d
    mov r9d, (WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_LEFT | ES_AUTOHSCROLL)
    mov dword [rsp + 32], ADDR_FRAME_X + 10
    mov dword [rsp + 40], ADDR_FRAME_Y + 6
    mov dword [rsp + 48], 600
    mov dword [rsp + 56], 20
    mov [rsp + 64], rbx
    mov qword [rsp + 72], 1001
    mov rax, [g_hInstance]
    mov [rsp + 80], rax
    mov qword [rsp + 88], 0
    call CreateWindowExW
    add rsp, 64
    mov [g_hwndAddress], rax

    ; Apply Segoe UI font & placeholder text
    mov rcx, rax
    mov edx, WM_SETFONT
    mov r8, [g_hFontUi]
    mov r9, TRUE
    call SendMessageW

    mov rcx, [g_hwndAddress]
    mov edx, EM_SETCUEBANNER
    mov r8, TRUE
    lea r9, [strPlaceholder]
    call SendMessageW

    ; Subclass EDIT control for Enter / Escape / focus border
    mov rcx, [g_hwndAddress]
    mov edx, GWLP_WNDPROC
    lea r8, [UI_EditSubclassProc]
    call SetWindowLongPtrW
    mov [g_origEditProc], rax

    ; Periodic timer to suspend idle background tabs (45s) on 2 GB RAM laptops
    mov rcx, rbx
    mov edx, MEMORY_TIMER_ID
    mov r8d, MEMORY_TIMER_MS
    xor r9d, r9d
    call SetTimer
    jmp .ret_zero

.on_size:
    ; r12 = MAKELPARAM(width, height)
    movzx eax, r12w
    sub eax, ADDR_FRAME_X + ADDR_RIGHT_PAD + 20
    cmp eax, 40
    jge .ew_ok
    mov eax, 40
.ew_ok:
    sub rsp, 16
    mov rcx, [g_hwndAddress]
    mov edx, ADDR_FRAME_X + 10
    mov r8d, ADDR_FRAME_Y + 6
    mov r9d, eax
    mov dword [rsp + 32], 18
    mov dword [rsp + 40], TRUE
    call MoveWindow
    add rsp, 16

    call UI_RecalcTabLayout
    call Tab_ResizeActive
    jmp .ret_zero

.on_paint:
    mov rcx, rbx
    lea rdx, [g_paintStruct]
    call BeginPaint
    mov r12, rax                ; hdc
    sub rsp, 48                 ; 32 shadow space + 16 RECT (keeps rsp%16==0)
    mov rcx, rbx
    lea rdx, [rsp + 32]         ; RECT safely above callee shadow space
    call GetClientRect
    mov edx, [rsp + 32 + 8]     ; client width (RECT.right)
    add rsp, 48
    mov rcx, r12
    call UI_PaintHeader
    mov rcx, rbx
    lea rdx, [g_paintStruct]
    call EndPaint
    jmp .ret_zero

.on_ctlcoloredit:
    ; Seamless #F8FAFC background inside the search EDIT control
    mov rcx, rdi                ; hdcEdit
    mov edx, CLR_ADDR_BG
    call SetBkColor
    mov rcx, rdi
    mov edx, CLR_TEXT_PRIMARY
    call SetTextColor
    mov rax, [g_hBrushAddr]
    jmp .out

.on_mousemove:
    movsx ecx, r12w
    shr r12, 16
    movsx edx, r12w
    call UI_OnMouseMove
    jmp .ret_zero

.on_mouseleave:
    call UI_OnMouseLeave
    jmp .ret_zero

.on_lbuttondown:
    movsx ecx, r12w
    shr r12, 16
    movsx edx, r12w
    xor r8d, r8d
    call UI_OnMouseDown
    jmp .ret_zero

.on_mbuttondown:
    movsx ecx, r12w
    shr r12, 16
    movsx edx, r12w
    mov r8d, 1
    call UI_OnMouseDown
    jmp .ret_zero

.on_dblclick:
    movsx ecx, r12w
    shr r12, 16
    movsx edx, r12w
    call UI_OnDoubleClick
    jmp .ret_zero

.on_setcursor:
    call UI_OnSetCursor
    test eax, eax
    jnz .ret_one
    jmp .default

.on_minmax:
    ; Enforce minimum window size 420x320 (ptMinTrackSize at offset 24)
    mov dword [r12 + 24], 420
    mov dword [r12 + 28], 320
    jmp .ret_zero

.on_timer:
    cmp rdi, MEMORY_TIMER_ID
    jne .ret_zero
    call Tab_SuspendIdle
    jmp .ret_zero

.on_destroy:
    mov rcx, rbx
    mov edx, MEMORY_TIMER_ID
    call KillTimer
    mov rcx, [g_hFontUi]
    call DeleteObject
    mov rcx, [g_hBrushAddr]
    call DeleteObject
    xor ecx, ecx
    call PostQuitMessage
    jmp .ret_zero

.ret_one:
    mov eax, 1
    jmp .out

.ret_zero:
    xor eax, eax
    jmp .out

.default:
    mov rcx, rbx
    mov edx, esi
    mov r8, rdi
    mov r9, r12
    call DefWindowProcW

.out:
    add rsp, 40
    pop r12
    pop rdi
    pop rsi
    pop rbx
    ret
