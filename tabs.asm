; ============================================================================
; tabs.asm - Tab lifecycle, URL/search routing, and 2 GB RAM suspension logic
; Assemble: nasm -f win64 tabs.asm -o tabs.obj
; ============================================================================

bits 64
default rel

%include "win64.inc"

extern GetTickCount64
extern GetClientRect
extern InvalidateRect
extern SetWindowTextW
extern SetFocus
extern SetProcessWorkingSetSize
extern GetCurrentProcess
extern WideCharToMultiByte
extern lstrlenW
extern lstrcpyW

extern g_hwnd
extern g_hwndAddress
extern g_pEnv
extern g_addressFocused
extern g_ctrlHandlers
extern g_titleHandlers
extern g_navStartHandlers
extern g_navDoneHandlers
extern g_srcChangedHandlers
extern g_newWinHandlers
extern g_trySuspendHandler
extern UI_RecalcTabLayout

global g_tabs
global g_tabOrder
global g_tabCount
global g_activeTab
global Tab_OpenNew
global Tab_Activate
global Tab_Close
global Tab_NavigateActive
global Tab_RefreshOrStop
global Tab_GoBack
global Tab_GoForward
global Tab_UpdateNavState
global Tab_Cycle
global Tab_ResizeActive
global Tab_SuspendIdle
global Tab_OnEnvironmentReady
global Tab_OnControllerReady
global Tab_UpdateWindowTitle
global Tab_SetAddressText
global Tab_TrimMemory

section .rdata align=8

strNewTab:
    dw __utf16__("New Tab"), 0
strAppTitle:
    dw __utf16__("FeatherBrowse"), 0
strTitleSep:
    dw __utf16__(" - FeatherBrowse"), 0
strHttpPrefix:
    dw __utf16__("http://"), 0
strHttpsPrefix:
    dw __utf16__("https://"), 0
strLocalhost:
    dw __utf16__("localhost"), 0
strDdgLitePrefix:
    dw __utf16__("https://lite.duckduckgo.com/lite/?q="), 0
strEmpty:
    dw 0

; Tiny zero-JavaScript Start Page (instant startup on Pentium N3700)
strStartHtml:
    dw __utf16__("<!doctype html><html><head><meta charset='utf-8'><title>New Tab</title><style>*{box-sizing:border-box}html,body{margin:0;height:100%;background:#f8fafc;color:#0f172a;font-family:'Segoe UI',sans-serif}.w{min-height:100%;display:flex;align-items:center;justify-content:center;padding:24px}.b{width:100%;max-width:520px}h1{margin:0 0 18px;font-size:24px;font-weight:600;text-align:center}form{display:flex;gap:8px}input{flex:1;height:42px;padding:0 14px;border:1px solid #cbd5e1;border-radius:6px;background:#fff;font-size:15px;outline:none}input:focus{border-color:#1d4ed8}button{height:42px;padding:0 18px;border:0;border-radius:6px;background:#0f172a;color:#fff;font-size:14px;font-weight:600;cursor:pointer}</style></head><body><div class='w'><div class='b'><h1>FeatherBrowse</h1><form action='https://lite.duckduckgo.com/lite/' method='get'><input name='q' placeholder='Search the web' autofocus><button type='submit'>Search</button></form></div></div></body></html>"), 0

; IID_ICoreWebView2_3 = A0D6DF20-3B92-416D-AA0C-437A9C727857
align 16
IID_ICoreWebView2_3:
    dd 0xA0D6DF20
    dw 0x3B92, 0x416D
    db 0xAA, 0x0C, 0x43, 0x7A, 0x9C, 0x72, 0x78, 0x57

section .data align=8
g_activeTab:    dq -1
g_tabCount:     dd 0

section .bss align=16
g_tabs:         resb (MAX_TABS * TAB_STRUCT_SIZE)
g_tabOrder:     resd MAX_TABS               ; ordered list of slot indices
g_urlBuf:       resw MAX_URL_CHARS          ; scratch resolved URL buffer
g_titleBuf:     resw (MAX_TITLE_CHARS + 32)
g_utf8Buf:      resb 1024
g_pendingUrl:   resw MAX_URL_CHARS          ; initial URL before env finishes

section .text

; Internal helper: rax = &g_tabs[rcx]
TabPtr:
    imul rax, rcx, TAB_STRUCT_SIZE
    lea rdx, [g_tabs]
    add rax, rdx
    ret

; Internal helper: copy wide string (rcx=src, rdx=dst, r8d=maxChars)
CopyWideN:
    xor r9d, r9d
    dec r8d
.loop:
    cmp r9d, r8d
    jge .term
    mov ax, [rcx + r9*2]
    test ax, ax
    jz .term
    mov [rdx + r9*2], ax
    inc r9d
    jmp .loop
.term:
    mov word [rdx + r9*2], 0
    ret

; Internal helper: case-insensitive ASCII prefix check (rcx=str, rdx=prefix)
StartsWithI:
.loop:
    movzx r8d, word [rdx]
    test r8d, r8d
    jz .yes
    movzx r9d, word [rcx]
    test r9d, r9d
    jz .no
    cmp r8d, 'A'
    jb .a
    cmp r8d, 'Z'
    ja .a
    add r8d, 32
.a:
    cmp r9d, 'A'
    jb .b
    cmp r9d, 'Z'
    ja .b
    add r9d, 32
.b:
    cmp r8d, r9d
    jne .no
    add rcx, 2
    add rdx, 2
    jmp .loop
.yes:
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; Internal helper: hex digit ASCII in al for nibble in cl
HexNibble:
    and ecx, 0x0F
    cmp ecx, 9
    jbe .dig
    add ecx, ('A' - 10)
    mov eax, ecx
    ret
.dig:
    add ecx, '0'
    mov eax, ecx
    ret

; ============================================================================
; ResolveInputToUrl - converts raw input (rcx) into UTF-16 URL in g_urlBuf
; Returns eax = 1 if start page requested (empty), 0 if g_urlBuf has URL
; ============================================================================
ResolveInputToUrl:
    push rbx
    push rsi
    push rdi
    push r12
    sub rsp, 72                 ; 32 + 72 = 104 -> rsp%16==0 (8 args for WideCharToMultiByte)

    mov rsi, rcx
    ; Skip leading spaces/tabs
.trim:
    mov ax, [rsi]
    cmp ax, ' '
    je .adv
    cmp ax, 9
    je .adv
    jmp .trimmed
.adv:
    add rsi, 2
    jmp .trim
.trimmed:
    cmp word [rsi], 0
    je .is_start

    ; Already http:// or https://?
    mov rcx, rsi
    lea rdx, [strHttpPrefix]
    call StartsWithI
    test eax, eax
    jnz .copy_direct

    mov rcx, rsi
    lea rdx, [strHttpsPrefix]
    call StartsWithI
    test eax, eax
    jnz .copy_direct

    ; Check if input has space or dot
    xor r10d, r10d              ; hasSpace
    xor r11d, r11d              ; hasDot
    mov rcx, rsi
.scan:
    mov ax, [rcx]
    test ax, ax
    jz .scanned
    cmp ax, ' '
    jne .chkdot
    mov r10d, 1
.chkdot:
    cmp ax, '.'
    jne .nxt
    mov r11d, 1
.nxt:
    add rcx, 2
    jmp .scan
.scanned:
    test r10d, r10d
    jnz .search                 ; spaces -> search query

    ; localhost -> http://
    mov rcx, rsi
    lea rdx, [strLocalhost]
    call StartsWithI
    test eax, eax
    jnz .prepend_http

    ; domain with dot -> https://
    test r11d, r11d
    jz .search

.prepend_https:
    lea rcx, [strHttpsPrefix]
    lea rdi, [g_urlBuf]
    call .append_w
    mov rcx, rsi
    call .append_w
    mov word [rdi], 0
    xor eax, eax
    jmp .out

.prepend_http:
    lea rcx, [strHttpPrefix]
    lea rdi, [g_urlBuf]
    call .append_w
    mov rcx, rsi
    call .append_w
    mov word [rdi], 0
    xor eax, eax
    jmp .out

.copy_direct:
    mov rcx, rsi
    lea rdx, [g_urlBuf]
    mov r8d, MAX_URL_CHARS
    call CopyWideN
    xor eax, eax
    jmp .out

.search:
    ; Convert UTF-16 query to UTF-8 and URL-encode onto DuckDuckGo Lite URL
    mov ecx, 65001              ; CP_UTF8
    xor edx, edx
    mov r8, rsi
    mov r9d, -1
    lea rax, [g_utf8Buf]
    mov [rsp + 32], rax         ; lpMultiByteStr
    mov dword [rsp + 40], 512   ; cbMultiByte
    mov qword [rsp + 48], 0     ; lpDefaultChar
    mov qword [rsp + 56], 0     ; lpUsedDefaultChar
    call WideCharToMultiByte
    ; Copy prefix
    lea rcx, [strDdgLitePrefix]
    lea rdi, [g_urlBuf]
    call .append_w

    lea rbx, [g_utf8Buf]
    lea r12, [g_urlBuf + (MAX_URL_CHARS - 8) * 2]
.enc:
    movzx eax, byte [rbx]
    test eax, eax
    jz .enc_done
    cmp rdi, r12
    jge .enc_done
    ; Unreserved RFC3986 chars
    cmp eax, 'A'
    jb .chk_dig
    cmp eax, 'Z'
    jbe .emit_raw
    cmp eax, 'a'
    jb .chk_sym
    cmp eax, 'z'
    jbe .emit_raw
.chk_dig:
    cmp eax, '0'
    jb .chk_sym
    cmp eax, '9'
    jbe .emit_raw
.chk_sym:
    cmp eax, '-'
    je .emit_raw
    cmp eax, '_'
    je .emit_raw
    cmp eax, '.'
    je .emit_raw
    cmp eax, ' '
    je .emit_plus
    ; %XX
    mov word [rdi], '%'
    add rdi, 2
    mov ecx, eax
    shr ecx, 4
    call HexNibble
    movzx ax, al
    mov [rdi], ax
    add rdi, 2
    movzx ecx, byte [rbx]
    call HexNibble
    movzx ax, al
    mov [rdi], ax
    add rdi, 2
    inc rbx
    jmp .enc
.emit_plus:
    mov word [rdi], '+'
    add rdi, 2
    inc rbx
    jmp .enc
.emit_raw:
    mov [rdi], ax
    add rdi, 2
    inc rbx
    jmp .enc
.enc_done:
    mov word [rdi], 0
    xor eax, eax
    jmp .out

.is_start:
    mov eax, 1
.out:
    add rsp, 72
    pop r12
    pop rdi
    pop rsi
    pop rbx
    ret

; local helper: append wide string in rcx to rdi
.append_w:
    mov ax, [rcx]
    test ax, ax
    jz .aw_done
    mov [rdi], ax
    add rcx, 2
    add rdi, 2
    jmp .append_w
.aw_done:
    ret

; ============================================================================
; Tab_SetAddressText - update search bar text (rcx = LPCWSTR)
; ============================================================================
Tab_SetAddressText:
    sub rsp, 40
    mov rdx, rcx
    mov rcx, [g_hwndAddress]
    test rcx, rcx
    jz .done
    call SetWindowTextW
.done:
    add rsp, 40
    ret

; ============================================================================
; Tab_UpdateWindowTitle - sync native Windows title bar with active tab
; ============================================================================
Tab_UpdateWindowTitle:
    push rbx
    sub rsp, 32
    mov rcx, [g_activeTab]
    test rcx, rcx
    js .base
    call TabPtr
    mov rbx, rax
    cmp dword [rbx + TAB_IS_START], 1
    je .base
    cmp word [rbx + TAB_TITLE_W], 0
    je .base
    lea rcx, [rbx + TAB_TITLE_W]
    lea rdx, [g_titleBuf]
    mov r8d, MAX_TITLE_CHARS
    call CopyWideN
    lea rcx, [g_titleBuf]
    call lstrlenW
    lea rdx, [g_titleBuf]
    lea rcx, [rdx + rax*2]
    lea rdx, [strTitleSep]
    call lstrcpyW
    mov rcx, [g_hwnd]
    lea rdx, [g_titleBuf]
    call SetWindowTextW
    jmp .done
.base:
    mov rcx, [g_hwnd]
    lea rdx, [strAppTitle]
    call SetWindowTextW
.done:
    add rsp, 32
    pop rbx
    ret

; ============================================================================
; Tab_OnEnvironmentReady - WebView2 env is ready; create controllers for tabs
; ============================================================================
Tab_OnEnvironmentReady:
    push rbx
    push rdi
    sub rsp, 40
    xor ebx, ebx
.loop:
    cmp ebx, MAX_TABS
    jge .done
    mov ecx, ebx
    call TabPtr
    mov rdi, rax
    cmp dword [rdi + TAB_ACTIVE_FLAG], 1
    jne .next
    cmp qword [rdi + TAB_CONTROLLER], 0
    jne .next
    cmp dword [rdi + TAB_IS_CREATING], 1
    je .next
    mov ecx, ebx
    call RequestControllerForTab
.next:
    inc ebx
    jmp .loop
.done:
    add rsp, 40
    pop rdi
    pop rbx
    ret

; Internal: call env->CreateCoreWebView2Controller(g_hwnd, &g_ctrlHandlers[rcx])
RequestControllerForTab:
    push rbx
    push rdi
    sub rsp, 40
    mov rbx, rcx
    mov rcx, [g_pEnv]
    test rcx, rcx
    jz .done
    mov rcx, rbx
    call TabPtr
    mov rdi, rax
    mov dword [rdi + TAB_IS_CREATING], 1
    mov rcx, [g_pEnv]
    mov rdx, [g_hwnd]
    mov rax, rbx
    shl rax, 5
    lea r8, [g_ctrlHandlers]
    add r8, rax
    COM_CALL rcx, VT_Env_CreateController
.done:
    add rsp, 40
    pop rdi
    pop rbx
    ret

; ============================================================================
; Tab_OnControllerReady(tabIndex=rcx, controller=rdx)
; ============================================================================
Tab_OnControllerReady:
    push rbx
    push rsi
    push rdi
    push r12
    sub rsp, 56                 ; 32 + 56 = 88 -> rsp%16==0; [rsp+32]=token/settings/core
    mov rbx, rcx
    mov rsi, rdx
    mov rcx, rbx
    call TabPtr
    mov rdi, rax
    mov dword [rdi + TAB_IS_CREATING], 0

    cmp dword [rdi + TAB_ACTIVE_FLAG], 0
    je .close_unused

    mov [rdi + TAB_CONTROLLER], rsi
    mov rcx, rsi
    COM_CALL rcx, VT_AddRef

    ; Get ICoreWebView2*
    mov qword [rsp + 32], 0
    mov rcx, rsi
    lea rdx, [rsp + 32]
    COM_CALL rcx, VT_Ctrl_get_CoreWebView2
    test eax, eax
    js .done
    mov r12, [rsp + 32]
    mov [rdi + TAB_CORE], r12

    ; Apply low-memory settings (disable status bar & devtools)
    mov qword [rsp + 32], 0
    mov rcx, r12
    lea rdx, [rsp + 32]
    COM_CALL rcx, VT_WV_get_Settings
    test eax, eax
    js .events
    mov rax, [rsp + 32]
    test rax, rax
    jz .events
    push rax
    sub rsp, 40
    mov rcx, rax
    xor edx, edx
    COM_CALL rcx, VT_Set_put_IsStatusBarEnabled
    mov rcx, [rsp + 40]
    xor edx, edx
    COM_CALL rcx, VT_Set_put_AreDevToolsEnabled
    mov rcx, [rsp + 40]
    mov edx, TRUE
    COM_CALL rcx, VT_Set_put_AreDefaultContextMenus
    mov rcx, [rsp + 40]
    COM_CALL rcx, VT_Release
    add rsp, 40
    pop rax

.events:
    ; Register all 5 event handlers using pre-initialized static COM structs
    mov rax, rbx
    shl rax, 5
    lea r8, [rsp + 40]          ; EventRegistrationToken out

    mov rcx, r12
    lea rdx, [g_titleHandlers]
    add rdx, rax
    COM_CALL rcx, VT_WV_add_DocumentTitleChanged

    mov rax, rbx
    shl rax, 5
    mov rcx, r12
    lea rdx, [g_navStartHandlers]
    add rdx, rax
    lea r8, [rsp + 40]
    COM_CALL rcx, VT_WV_add_NavigationStarting

    mov rax, rbx
    shl rax, 5
    mov rcx, r12
    lea rdx, [g_navDoneHandlers]
    add rdx, rax
    lea r8, [rsp + 40]
    COM_CALL rcx, VT_WV_add_NavigationCompleted

    mov rax, rbx
    shl rax, 5
    mov rcx, r12
    lea rdx, [g_srcChangedHandlers]
    add rdx, rax
    lea r8, [rsp + 40]
    COM_CALL rcx, VT_WV_add_SourceChanged

    mov rax, rbx
    shl rax, 5
    mov rcx, r12
    lea rdx, [g_newWinHandlers]
    add rdx, rax
    lea r8, [rsp + 40]
    COM_CALL rcx, VT_WV_add_NewWindowRequested

    ; Visibility & bounds
    cmp rbx, [g_activeTab]
    jne .hide
    call Tab_ResizeActive
    mov rcx, rsi
    mov edx, TRUE
    COM_CALL rcx, VT_Ctrl_put_IsVisible
    jmp .initial_nav
.hide:
    mov rcx, rsi
    xor edx, edx
    COM_CALL rcx, VT_Ctrl_put_IsVisible

.initial_nav:
    cmp dword [rdi + TAB_IS_START], 1
    je .load_start
    mov rcx, r12
    lea rdx, [rdi + TAB_URL_W]
    COM_CALL rcx, VT_WV_Navigate
    jmp .done
.load_start:
    mov rcx, r12
    lea rdx, [strStartHtml]
    COM_CALL rcx, VT_WV_NavigateToString
    jmp .done

.close_unused:
    mov rcx, rsi
    COM_CALL rcx, VT_Ctrl_Close
.done:
    add rsp, 56
    pop r12
    pop rdi
    pop rsi
    pop rbx
    ret

; ============================================================================
; Tab_OpenNew(initialUrl=rcx (nullable), activate=edx)
; ============================================================================
Tab_OpenNew:
    push rbx
    push rsi
    push rdi
    sub rsp, 48                 ; 24 + 48 = 72 -> rsp%16==0
    mov rsi, rcx                ; initialUrl
    mov [rsp + 32], edx         ; activate flag

    ; Find free tab slot
    xor ebx, ebx
.find:
    cmp ebx, MAX_TABS
    jge .full
    mov ecx, ebx
    call TabPtr
    cmp dword [rax + TAB_ACTIVE_FLAG], 0
    je .found
    inc ebx
    jmp .find
.full:
    jmp .done

.found:
    mov rdi, rax
    mov dword [rdi + TAB_ACTIVE_FLAG], 1
    mov dword [rdi + TAB_IS_START], 1
    mov dword [rdi + TAB_IS_LOADING], 0
    mov dword [rdi + TAB_IS_SUSPENDED], 0
    mov dword [rdi + TAB_IS_CREATING], 0
    mov dword [rdi + TAB_CAN_GO_BACK], 0
    mov dword [rdi + TAB_CAN_GO_FORWARD], 0
    mov qword [rdi + TAB_CONTROLLER], 0
    mov qword [rdi + TAB_CORE], 0
    call GetTickCount64
    mov [rdi + TAB_LAST_ACTIVE_MS], rax

    lea rcx, [strNewTab]
    lea rdx, [rdi + TAB_TITLE_W]
    mov r8d, MAX_TITLE_CHARS
    call CopyWideN
    mov word [rdi + TAB_URL_W], 0

    test rsi, rsi
    jz .add_order
    cmp word [rsi], 0
    je .add_order
    mov dword [rdi + TAB_IS_START], 0
    mov rcx, rsi
    lea rdx, [rdi + TAB_URL_W]
    mov r8d, MAX_URL_CHARS
    call CopyWideN

.add_order:
    mov eax, [g_tabCount]
    lea rcx, [g_tabOrder]
    mov [rcx + rax*4], ebx
    inc eax
    mov [g_tabCount], eax

    call UI_RecalcTabLayout
    cmp dword [rsp + 32], 0
    je .maybe_ctrl
    mov ecx, ebx
    call Tab_Activate

.maybe_ctrl:
    cmp qword [g_pEnv], 0
    je .redraw
    mov ecx, ebx
    call RequestControllerForTab

.redraw:
    mov rcx, [g_hwnd]
    xor edx, edx
    xor r8d, r8d
    call InvalidateRect
.done:
    add rsp, 48
    pop rdi
    pop rsi
    pop rbx
    ret

; ============================================================================
; Tab_Activate(slotIndex=rcx)
; ============================================================================
Tab_Activate:
    push rbx
    push rdi
    push rsi
    sub rsp, 48                 ; 24 + 48 = 72 -> rsp%16==0
    mov rbx, rcx
    mov rcx, rbx
    call TabPtr
    mov rdi, rax
    cmp dword [rdi + TAB_ACTIVE_FLAG], 0
    je .done

    ; Hide previous tab
    mov rax, [g_activeTab]
    cmp rax, rbx
    je .same
    test rax, rax
    js .same
    mov rcx, rax
    call TabPtr
    mov rsi, rax
    call GetTickCount64
    mov [rsi + TAB_LAST_ACTIVE_MS], rax
    mov rcx, [rsi + TAB_CONTROLLER]
    test rcx, rcx
    jz .same
    xor edx, edx
    COM_CALL rcx, VT_Ctrl_put_IsVisible

.same:
    mov [g_activeTab], rbx
    call GetTickCount64
    mov [rdi + TAB_LAST_ACTIVE_MS], rax

    ; Resume if suspended
    cmp dword [rdi + TAB_IS_SUSPENDED], 1
    jne .show
    mov rcx, [rdi + TAB_CORE]
    test rcx, rcx
    jz .show
    lea rdx, [IID_ICoreWebView2_3]
    lea r8, [rsp + 32]
    mov qword [rsp + 32], 0
    COM_CALL rcx, VT_QueryInterface
    test eax, eax
    js .clr_susp
    mov rcx, [rsp + 32]
    test rcx, rcx
    jz .clr_susp
    COM_CALL rcx, VT_WV3_Resume
    mov rcx, [rsp + 32]
    COM_CALL rcx, VT_Release
.clr_susp:
    mov dword [rdi + TAB_IS_SUSPENDED], 0

.show:
    cmp qword [rdi + TAB_CONTROLLER], 0
    je .ui
    call Tab_ResizeActive
    mov rcx, [rdi + TAB_CONTROLLER]
    mov edx, TRUE
    COM_CALL rcx, VT_Ctrl_put_IsVisible

.ui:
    cmp dword [rdi + TAB_IS_START], 1
    je .empty_addr
    lea rcx, [rdi + TAB_URL_W]
    call Tab_SetAddressText
    jmp .title
.empty_addr:
    lea rcx, [strEmpty]
    call Tab_SetAddressText
.title:
    call Tab_UpdateNavState
    call Tab_UpdateWindowTitle
    mov rcx, [g_hwnd]
    xor edx, edx
    xor r8d, r8d
    call InvalidateRect
.done:
    add rsp, 48
    pop rsi
    pop rdi
    pop rbx
    ret

; ============================================================================
; Tab_Close(slotIndex=rcx)
; ============================================================================
Tab_Close:
    push rbx
    push rsi
    push rdi
    sub rsp, 40
    mov rbx, rcx

    ; Find position inside g_tabOrder
    mov ecx, [g_tabCount]
    xor esi, esi
.find:
    cmp esi, ecx
    jge .done
    lea rax, [g_tabOrder]
    cmp [rax + rsi*4], ebx
    je .found
    inc esi
    jmp .find

.found:
    ; Close & release COM controller/core
    mov rcx, rbx
    call TabPtr
    mov rdi, rax
    mov dword [rdi + TAB_ACTIVE_FLAG], 0

    mov rcx, [rdi + TAB_CORE]
    test rcx, rcx
    jz .chk_ctrl
    COM_CALL rcx, VT_Release
    mov qword [rdi + TAB_CORE], 0
.chk_ctrl:
    mov rcx, [rdi + TAB_CONTROLLER]
    test rcx, rcx
    jz .shift
    COM_CALL rcx, VT_Ctrl_Close
    mov rcx, [rdi + TAB_CONTROLLER]
    COM_CALL rcx, VT_Release
    mov qword [rdi + TAB_CONTROLLER], 0

.shift:
    mov ecx, [g_tabCount]
    dec ecx
    mov [g_tabCount], ecx
    lea rdx, [g_tabOrder]
.sh_loop:
    cmp esi, ecx
    jge .shifted
    mov eax, [rdx + rsi*4 + 4]
    mov [rdx + rsi*4], eax
    inc esi
    jmp .sh_loop
.shifted:
    cmp dword [g_tabCount], 0
    jg .pick_next
    mov qword [g_activeTab], -1
    xor ecx, ecx
    mov edx, TRUE
    call Tab_OpenNew
    jmp .trim
.pick_next:
    cmp rbx, [g_activeTab]
    jne .layout
    mov eax, [g_tabCount]
    dec eax
    lea rdx, [g_tabOrder]
    mov ecx, [rdx + rax*4]
    call Tab_Activate
.layout:
    call UI_RecalcTabLayout
    mov rcx, [g_hwnd]
    xor edx, edx
    xor r8d, r8d
    call InvalidateRect
.trim:
    call Tab_TrimMemory
.done:
    add rsp, 40
    pop rdi
    pop rsi
    pop rbx
    ret

; ============================================================================
; Tab_NavigateActive(rawInput=rcx)
; ============================================================================
Tab_NavigateActive:
    push rbx
    push rdi
    sub rsp, 40
    mov rax, [g_activeTab]
    test rax, rax
    js .done
    mov rbx, rax
    call ResolveInputToUrl
    test eax, eax
    jnz .show_start

    mov rcx, rbx
    call TabPtr
    mov rdi, rax
    mov dword [rdi + TAB_IS_START], 0
    lea rcx, [g_urlBuf]
    lea rdx, [rdi + TAB_URL_W]
    mov r8d, MAX_URL_CHARS
    call CopyWideN

    lea rcx, [rdi + TAB_URL_W]
    call Tab_SetAddressText

    mov rcx, [rdi + TAB_CORE]
    test rcx, rcx
    jz .done
    lea rdx, [rdi + TAB_URL_W]
    COM_CALL rcx, VT_WV_Navigate
    jmp .done

.show_start:
    mov rcx, rbx
    call TabPtr
    mov rdi, rax
    mov dword [rdi + TAB_IS_START], 1
    mov word [rdi + TAB_URL_W], 0
    lea rcx, [strNewTab]
    lea rdx, [rdi + TAB_TITLE_W]
    mov r8d, MAX_TITLE_CHARS
    call CopyWideN
    lea rcx, [strEmpty]
    call Tab_SetAddressText
    call Tab_UpdateWindowTitle
    mov rcx, [rdi + TAB_CORE]
    test rcx, rcx
    jz .redraw
    lea rdx, [strStartHtml]
    COM_CALL rcx, VT_WV_NavigateToString
.redraw:
    mov rcx, [g_hwnd]
    xor edx, edx
    xor r8d, r8d
    call InvalidateRect
.done:
    add rsp, 40
    pop rdi
    pop rbx
    ret

; ============================================================================
; Tab_RefreshOrStop - reloads active tab or stops if loading
; ============================================================================
Tab_RefreshOrStop:
    push rdi
    sub rsp, 32
    mov rax, [g_activeTab]
    test rax, rax
    js .done
    mov rcx, rax
    call TabPtr
    mov rdi, rax
    mov rcx, [rdi + TAB_CORE]
    test rcx, rcx
    jz .done
    cmp dword [rdi + TAB_IS_LOADING], 1
    je .stop
    cmp dword [rdi + TAB_IS_START], 1
    je .reload_start
    COM_CALL rcx, VT_WV_Reload
    jmp .done
.reload_start:
    lea rdx, [strStartHtml]
    COM_CALL rcx, VT_WV_NavigateToString
    jmp .done
.stop:
    COM_CALL rcx, VT_WV_Stop
    mov dword [rdi + TAB_IS_LOADING], 0
    mov rcx, [g_hwnd]
    xor edx, edx
    xor r8d, r8d
    call InvalidateRect
.done:
    add rsp, 32
    pop rdi
    ret

; ============================================================================
; Tab_UpdateNavState - query WebView2 get_CanGoBack / get_CanGoForward
; ============================================================================
Tab_UpdateNavState:
    push rdi
    sub rsp, 48                 ; 8 + 48 = 56 -> rsp%16==0; [rsp+32]=BOOL canBack, [rsp+36]=BOOL canFwd
    mov rax, [g_activeTab]
    test rax, rax
    js .done
    mov rcx, rax
    call TabPtr
    mov rdi, rax
    mov rcx, [rdi + TAB_CORE]
    test rcx, rcx
    jz .clear

    mov dword [rsp + 32], 0
    lea rdx, [rsp + 32]
    COM_CALL rcx, VT_WV_get_CanGoBack
    xor eax, eax
    cmp dword [rsp + 32], 0
    setne al
    mov [rdi + TAB_CAN_GO_BACK], eax

    mov dword [rsp + 36], 0
    mov rcx, [rdi + TAB_CORE]
    lea rdx, [rsp + 36]
    COM_CALL rcx, VT_WV_get_CanGoForward
    xor eax, eax
    cmp dword [rsp + 36], 0
    setne al
    mov [rdi + TAB_CAN_GO_FORWARD], eax
    jmp .done
.clear:
    mov dword [rdi + TAB_CAN_GO_BACK], 0
    mov dword [rdi + TAB_CAN_GO_FORWARD], 0
.done:
    add rsp, 48
    pop rdi
    ret

; ============================================================================
; Tab_GoBack - navigate active tab to previous URL in history
; ============================================================================
Tab_GoBack:
    push rdi
    sub rsp, 48
    mov rax, [g_activeTab]
    test rax, rax
    js .done
    mov rcx, rax
    call TabPtr
    mov rdi, rax
    mov rcx, [rdi + TAB_CORE]
    test rcx, rcx
    jz .done
    mov dword [rsp + 32], 0
    lea rdx, [rsp + 32]
    COM_CALL rcx, VT_WV_get_CanGoBack
    test eax, eax
    js .done
    cmp dword [rsp + 32], 0
    je .done
    mov rcx, [rdi + TAB_CORE]
    COM_CALL rcx, VT_WV_GoBack
.done:
    add rsp, 48
    pop rdi
    ret

; ============================================================================
; Tab_GoForward - navigate active tab to next URL in history
; ============================================================================
Tab_GoForward:
    push rdi
    sub rsp, 48
    mov rax, [g_activeTab]
    test rax, rax
    js .done
    mov rcx, rax
    call TabPtr
    mov rdi, rax
    mov rcx, [rdi + TAB_CORE]
    test rcx, rcx
    jz .done
    mov dword [rsp + 32], 0
    lea rdx, [rsp + 32]
    COM_CALL rcx, VT_WV_get_CanGoForward
    test eax, eax
    js .done
    cmp dword [rsp + 32], 0
    je .done
    mov rcx, [rdi + TAB_CORE]
    COM_CALL rcx, VT_WV_GoForward
.done:
    add rsp, 48
    pop rdi
    ret

; ============================================================================
; Tab_Cycle(direction=ecx: +1 next, -1 prev)
; ============================================================================
Tab_Cycle:
    sub rsp, 40
    mov r8d, [g_tabCount]
    cmp r8d, 2
    jl .done
    mov r9, [g_activeTab]
    lea r10, [g_tabOrder]
    xor eax, eax
.find:
    cmp eax, r8d
    jge .done
    cmp [r10 + rax*4], r9d
    je .found
    inc eax
    jmp .find
.found:
    add eax, ecx
    cmp eax, 0
    jge .chk_hi
    lea eax, [r8d - 1]
    jmp .go
.chk_hi:
    cmp eax, r8d
    jl .go
    xor eax, eax
.go:
    mov ecx, [r10 + rax*4]
    call Tab_Activate
.done:
    add rsp, 40
    ret

; ============================================================================
; Tab_ResizeActive - fit active WebView2 below the 78px minimal header
; ============================================================================
Tab_ResizeActive:
    push rdi
    sub rsp, 48                 ; 8 + 48 = 56 -> [rsp+32] RECT (16 bytes)
    mov rax, [g_activeTab]
    test rax, rax
    js .done
    mov rcx, rax
    call TabPtr
    mov rdi, rax
    cmp qword [rdi + TAB_CONTROLLER], 0
    je .done
    mov rcx, [g_hwnd]
    lea rdx, [rsp + 32]
    call GetClientRect
    mov dword [rsp + 32], 0             ; left = 0
    mov dword [rsp + 36], HEADER_HEIGHT ; top = 78
    ; Microsoft Win64 ABI: 16-byte RECT passed by pointer in RDX
    mov rcx, [rdi + TAB_CONTROLLER]
    lea rdx, [rsp + 32]
    COM_CALL rcx, VT_Ctrl_put_Bounds
.done:
    add rsp, 48
    pop rdi
    ret

; ============================================================================
; Tab_SuspendIdle - sleep inactive background tabs after 45s (2 GB RAM mode)
; ============================================================================
Tab_SuspendIdle:
    push rbx
    push rsi
    push rdi
    push r12
    sub rsp, 56                 ; 32 + 56 = 88 -> rsp%16==0
    call GetTickCount64
    mov r12, rax                ; now
    xor esi, esi                ; suspendedAny
    xor ebx, ebx
.loop:
    cmp ebx, MAX_TABS
    jge .after
    movsxd rax, ebx
    cmp rax, [g_activeTab]
    je .next
    mov ecx, ebx
    call TabPtr
    mov rdi, rax
    cmp dword [rdi + TAB_ACTIVE_FLAG], 1
    jne .next
    cmp dword [rdi + TAB_IS_SUSPENDED], 1
    je .next
    cmp dword [rdi + TAB_IS_START], 1
    je .next
    cmp dword [rdi + TAB_IS_LOADING], 1
    je .next
    mov rcx, [rdi + TAB_CORE]
    test rcx, rcx
    jz .next
    mov rax, r12
    sub rax, [rdi + TAB_LAST_ACTIVE_MS]
    cmp rax, SUSPEND_AFTER_MS
    jb .next
    ; QueryInterface for ICoreWebView2_3 -> TrySuspend
    mov qword [rsp + 32], 0
    lea rdx, [IID_ICoreWebView2_3]
    lea r8, [rsp + 32]
    COM_CALL rcx, VT_QueryInterface
    test eax, eax
    js .next
    mov rcx, [rsp + 32]
    test rcx, rcx
    jz .next
    lea rdx, [g_trySuspendHandler]
    COM_CALL rcx, VT_WV3_TrySuspend
    mov rcx, [rsp + 32]
    COM_CALL rcx, VT_Release
    mov dword [rdi + TAB_IS_SUSPENDED], 1
    mov esi, 1
.next:
    inc ebx
    jmp .loop
.after:
    test esi, esi
    jz .done
    call Tab_TrimMemory
.done:
    add rsp, 56
    pop r12
    pop rdi
    pop rsi
    pop rbx
    ret

; ============================================================================
; Tab_TrimMemory - ask Windows to reclaim unused working set pages
; ============================================================================
Tab_TrimMemory:
    sub rsp, 40
    call GetCurrentProcess
    mov rcx, rax
    mov rdx, -1
    mov r8, -1
    call SetProcessWorkingSetSize
    add rsp, 40
    ret
