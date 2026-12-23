; ============================================================================
; com_objects.asm - Pure x86-64 COM objects & event handlers for WebView2
; Assemble: nasm -f win64 com_objects.asm -o com_objects.obj
; ============================================================================

bits 64
default rel

%include "win64.inc"

extern CoTaskMemAlloc
extern CoTaskMemFree
extern lstrlenW
extern lstrcpyW
extern InvalidateRect
extern PostMessageW
extern GetWindowTextW

extern g_hwnd
extern g_pEnv
extern g_tabs
extern g_activeTab
extern g_hwndAddress
extern g_addressFocused
extern g_isStarting
extern Tab_OnEnvironmentReady
extern Tab_OnControllerReady
extern Tab_OpenNew
extern Tab_UpdateWindowTitle
extern Tab_SetAddressText
extern Tab_UpdateNavState

global g_envOptions
global g_envCompletedHandler
global g_trySuspendHandler
global g_ctrlHandlers
global g_titleHandlers
global g_navStartHandlers
global g_navDoneHandlers
global g_srcChangedHandlers
global g_newWinHandlers
global Com_InitPerTabHandlers

; ============================================================================
; GUID definitions (exact UUIDs extracted from WebView2.h 1.0.4402.50)
; ============================================================================
section .rdata align=16

IID_IUnknown:
    dd 0x00000000
    dw 0x0000, 0x0000
    db 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46

IID_ICoreWebView2EnvironmentOptions:
    ; 2fde08a8-1e9a-4766-8c05-95a9ceb9d1c5
    dd 0x2FDE08A8
    dw 0x1E9A, 0x4766
    db 0x8C, 0x05, 0x95, 0xA9, 0xCE, 0xB9, 0xD1, 0xC5

IID_EnvCompletedHandler:
    ; 4e8a3389-c9d8-4bd2-b6b5-124fee6cc14d
    dd 0x4E8A3389
    dw 0xC9D8, 0x4BD2
    db 0xB6, 0xB5, 0x12, 0x4F, 0xEE, 0x6C, 0xC1, 0x4D

IID_CtrlCompletedHandler:
    ; 6c4819f3-c9b7-4260-8127-c9f5bde7f68c
    dd 0x6C4819F3
    dw 0xC9B7, 0x4260
    db 0x81, 0x27, 0xC9, 0xF5, 0xBD, 0xE7, 0xF6, 0x8C

IID_TitleChangedHandler:
    ; f5f2b923-953e-4042-9f95-f3a118e1afd4
    dd 0xF5F2B923
    dw 0x953E, 0x4042
    db 0x9F, 0x95, 0xF3, 0xA1, 0x18, 0xE1, 0xAF, 0xD4

IID_NavStartingHandler:
    ; 9adbe429-f36d-432b-9ddc-f8881fbd76e3
    dd 0x9ADBE429
    dw 0xF36D, 0x432B
    db 0x9D, 0xDC, 0xF8, 0x88, 0x1F, 0xBD, 0x76, 0xE3

IID_NavCompletedHandler:
    ; d33a35bf-1c49-4f98-93ab-006e0533fe1c
    dd 0xD33A35BF
    dw 0x1C49, 0x4F98
    db 0x93, 0xAB, 0x00, 0x6E, 0x05, 0x33, 0xFE, 0x1C

IID_SourceChangedHandler:
    ; 3c067f9f-5388-4772-8b48-79f7ef1ab37c
    dd 0x3C067F9F
    dw 0x5388, 0x4772
    db 0x8B, 0x48, 0x79, 0xF7, 0xEF, 0x1A, 0xB3, 0x7C

IID_NewWindowHandler:
    ; d4c185fe-c81c-4989-97af-2d3fa7ab5651
    dd 0xD4C185FE
    dw 0xC81C, 0x4989
    db 0x97, 0xAF, 0x2D, 0x3F, 0xA7, 0xAB, 0x56, 0x51

IID_TrySuspendHandler:
    ; 00f206a7-9d17-4605-91f6-4e8e4de192e3
    dd 0x00F206A7
    dw 0x9D17, 0x4605
    db 0x91, 0xF6, 0x4E, 0x8E, 0x4D, 0xE1, 0x92, 0xE3

; Low-RAM / Low-GPU flags tuned for 2 GB RAM, 130 MB GPU, Intel Pentium N3700
strBrowserArgs:
    dw __utf16__("--disable-gpu --disable-gpu-compositing --disable-gpu-rasterization --disable-webgl --disable-accelerated-2d-canvas --js-flags=--max-old-space-size=96 --process-per-site --renderer-process-limit=3 --disable-extensions --disable-background-networking --disable-component-update --disable-sync --disable-translate --disable-default-apps --disable-features=msEdgeSidebarV2,msHubApps,msUndersideButton,msShoppingAssistant,Translate,MediaRouter,OptimizationHints,AutofillServerCommunication,msEdgeCollections --disk-cache-size=20971520 --media-cache-size=10485760 --no-first-run --no-default-browser-check"), 0

; Baseline version accepted by every modern Evergreen WebView2 Runtime
strCompatVersion:
    dw __utf16__("89.0.721.0"), 0

strDataPrefix:
    dw __utf16__("data:"), 0
strAboutBlank:
    dw __utf16__("about:blank"), 0
strUntitled:
    dw __utf16__("Untitled"), 0

; --- Vtables (every method matches WebView2.h byte offsets) ---
align 8
vtblEnvOptions:
    dq EnvOpt_QI
    dq Com_AddRef
    dq Com_Release
    dq EnvOpt_get_AdditionalBrowserArguments
    dq EnvOpt_put_S_OK
    dq EnvOpt_get_NullStr
    dq EnvOpt_put_S_OK
    dq EnvOpt_get_TargetCompatVersion
    dq EnvOpt_put_S_OK
    dq EnvOpt_get_AllowSSO
    dq EnvOpt_put_S_OK

align 8
vtblEnvCompleted:
    dq Handler_QI_Generic
    dq Com_AddRef
    dq Com_Release
    dq EnvCompleted_Invoke

align 8
vtblCtrlCompleted:
    dq Handler_QI_Generic
    dq Com_AddRef
    dq Com_Release
    dq CtrlCompleted_Invoke

align 8
vtblTitleChanged:
    dq Handler_QI_Generic
    dq Com_AddRef
    dq Com_Release
    dq TitleChanged_Invoke

align 8
vtblNavStarting:
    dq Handler_QI_Generic
    dq Com_AddRef
    dq Com_Release
    dq NavStarting_Invoke

align 8
vtblNavCompleted:
    dq Handler_QI_Generic
    dq Com_AddRef
    dq Com_Release
    dq NavCompleted_Invoke

align 8
vtblSourceChanged:
    dq Handler_QI_Generic
    dq Com_AddRef
    dq Com_Release
    dq SourceChanged_Invoke

align 8
vtblNewWindow:
    dq Handler_QI_Generic
    dq Com_AddRef
    dq Com_Release
    dq NewWindow_Invoke

align 8
vtblTrySuspend:
    dq Handler_QI_Generic
    dq Com_AddRef
    dq Com_Release
    dq TrySuspend_Invoke

; ============================================================================
; Static COM object instances (zero dynamic allocation overhead)
; Layout: [+0] vtbl*, [+8] refCount(dq), [+16] tabIndex(dq), [+24] iid*(dq)
; ============================================================================
section .data align=8

g_envOptions:
    dq vtblEnvOptions
    dq 1
    dq 0
    dq IID_ICoreWebView2EnvironmentOptions

g_envCompletedHandler:
    dq vtblEnvCompleted
    dq 1
    dq 0
    dq IID_EnvCompletedHandler

g_trySuspendHandler:
    dq vtblTrySuspend
    dq 1
    dq 0
    dq IID_TrySuspendHandler

section .bss align=8
; Each per-tab handler is 32 bytes: [vtbl, refCount, tabIndex, iidPtr]
g_ctrlHandlers:         resb (MAX_TABS * 32)
g_titleHandlers:        resb (MAX_TABS * 32)
g_navStartHandlers:     resb (MAX_TABS * 32)
g_navDoneHandlers:      resb (MAX_TABS * 32)
g_srcChangedHandlers:   resb (MAX_TABS * 32)
g_newWinHandlers:       resb (MAX_TABS * 32)

section .text

; ============================================================================
; Com_InitPerTabHandlers - initialize all static handler structs for MAX_TABS
; ============================================================================
Com_InitPerTabHandlers:
    xor ecx, ecx
.loop:
    cmp ecx, MAX_TABS
    jge .done
    mov rax, rcx
    shl rax, 5                  ; offset = i * 32

    lea rdx, [g_ctrlHandlers]
    add rdx, rax
    lea r8, [vtblCtrlCompleted]
    mov [rdx + 0], r8
    mov qword [rdx + 8], 1
    mov [rdx + 16], rcx
    lea r8, [IID_CtrlCompletedHandler]
    mov [rdx + 24], r8

    lea rdx, [g_titleHandlers]
    add rdx, rax
    lea r8, [vtblTitleChanged]
    mov [rdx + 0], r8
    mov qword [rdx + 8], 1
    mov [rdx + 16], rcx
    lea r8, [IID_TitleChangedHandler]
    mov [rdx + 24], r8

    lea rdx, [g_navStartHandlers]
    add rdx, rax
    lea r8, [vtblNavStarting]
    mov [rdx + 0], r8
    mov qword [rdx + 8], 1
    mov [rdx + 16], rcx
    lea r8, [IID_NavStartingHandler]
    mov [rdx + 24], r8

    lea rdx, [g_navDoneHandlers]
    add rdx, rax
    lea r8, [vtblNavCompleted]
    mov [rdx + 0], r8
    mov qword [rdx + 8], 1
    mov [rdx + 16], rcx
    lea r8, [IID_NavCompletedHandler]
    mov [rdx + 24], r8

    lea rdx, [g_srcChangedHandlers]
    add rdx, rax
    lea r8, [vtblSourceChanged]
    mov [rdx + 0], r8
    mov qword [rdx + 8], 1
    mov [rdx + 16], rcx
    lea r8, [IID_SourceChangedHandler]
    mov [rdx + 24], r8

    lea rdx, [g_newWinHandlers]
    add rdx, rax
    lea r8, [vtblNewWindow]
    mov [rdx + 0], r8
    mov qword [rdx + 8], 1
    mov [rdx + 16], rcx
    lea r8, [IID_NewWindowHandler]
    mov [rdx + 24], r8

    inc ecx
    jmp .loop
.done:
    ret

; ============================================================================
; Shared IUnknown helpers (static objects never free themselves)
; ============================================================================
Com_AddRef:
    lock inc qword [rcx + 8]
    mov eax, [rcx + 8]
    ret

Com_Release:
    mov eax, [rcx + 8]
    cmp eax, 1
    jle .floor
    lock dec qword [rcx + 8]
    mov eax, [rcx + 8]
    ret
.floor:
    mov eax, 1
    ret

; Helper: compare two 16-byte GUIDs (r9 = a, r10 = b) -> ZF=1 if equal
Guid_Equal:
    mov rax, [r9]
    cmp rax, [r10]
    jne .ne
    mov rax, [r9 + 8]
    cmp rax, [r10 + 8]
.ne:
    ret

; Generic QueryInterface for static objects storing expected IID* at [rcx+24]
Handler_QI_Generic:
EnvOpt_QI:
    test r8, r8
    jz .null_ptr
    mov qword [r8], 0
    mov r9, rdx
    lea r10, [IID_IUnknown]
    call Guid_Equal
    je .match
    mov r9, rdx
    mov r10, [rcx + 24]
    call Guid_Equal
    je .match
    mov eax, E_NOINTERFACE
    ret
.match:
    mov [r8], rcx
    lock inc qword [rcx + 8]
    xor eax, eax                ; S_OK
    ret
.null_ptr:
    mov eax, E_POINTER
    ret

; Helper: allocate UTF-16 copy using CoTaskMemAlloc (rcx = src, rdx = LPWSTR*)
AllocComWideString:
    ; entry: rsp%16==8
    push rbx
    push rsi
    sub rsp, 40                 ; 16 + 40 = 56 -> rsp%16==0
    mov rsi, rcx
    mov rbx, rdx
    test rbx, rbx
    jz .bad_ptr
    mov qword [rbx], 0
    mov rcx, rsi
    call lstrlenW
    inc eax                     ; include null terminator
    shl eax, 1                  ; bytes
    mov ecx, eax
    call CoTaskMemAlloc
    test rax, rax
    jz .oom
    mov [rbx], rax
    mov rcx, rax
    mov rdx, rsi
    call lstrcpyW
    xor eax, eax                ; S_OK
    jmp .out
.bad_ptr:
    mov eax, E_POINTER
    jmp .out
.oom:
    mov eax, 0x8007000E         ; E_OUTOFMEMORY
.out:
    add rsp, 40
    pop rsi
    pop rbx
    ret

; ============================================================================
; ICoreWebView2EnvironmentOptions methods
; ============================================================================
EnvOpt_get_AdditionalBrowserArguments:
    ; rcx = this, rdx = LPWSTR* out
    lea rcx, [strBrowserArgs]
    jmp AllocComWideString

EnvOpt_get_TargetCompatVersion:
    lea rcx, [strCompatVersion]
    jmp AllocComWideString

EnvOpt_get_NullStr:
    test rdx, rdx
    jz .ptr_err
    mov qword [rdx], 0
    xor eax, eax
    ret
.ptr_err:
    mov eax, E_POINTER
    ret

EnvOpt_get_AllowSSO:
    test rdx, rdx
    jz .ptr_err
    mov dword [rdx], 0          ; FALSE
    xor eax, eax
    ret
.ptr_err:
    mov eax, E_POINTER
    ret

EnvOpt_put_S_OK:
    xor eax, eax
    ret

; ============================================================================
; Helper: check if wide string begins with prefix (case-insensitive ASCII)
; rcx = str, rdx = prefix -> eax = 1 if match, 0 otherwise
; ============================================================================
WideStartsWithI:
.loop:
    movzx r8d, word [rdx]
    test r8d, r8d
    jz .yes
    movzx r9d, word [rcx]
    test r9d, r9d
    jz .no
    cmp r8d, 'A'
    jb .c1
    cmp r8d, 'Z'
    ja .c1
    add r8d, 32
.c1:
    cmp r9d, 'A'
    jb .c2
    cmp r9d, 'Z'
    ja .c2
    add r9d, 32
.c2:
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

; Helper: tab struct pointer in rax from index in rcx
GetTabPtr:
    imul rax, rcx, TAB_STRUCT_SIZE
    lea rdx, [g_tabs]
    add rax, rdx
    ret

; ============================================================================
; Event Handler Invoke implementations
; ============================================================================

; EnvCompleted(this=rcx, hr=edx, env=r8)
EnvCompleted_Invoke:
    sub rsp, 40
    test edx, edx
    js .fail
    test r8, r8
    jz .fail
    mov [g_pEnv], r8
    mov rcx, r8
    COM_CALL rcx, VT_AddRef
    call Tab_OnEnvironmentReady
.fail:
    xor eax, eax
    add rsp, 40
    ret

; CtrlCompleted(this=rcx, hr=edx, ctrl=r8)
CtrlCompleted_Invoke:
    push rbx
    sub rsp, 32                 ; 8 + 32 = 40 (entry 8 -> 0!)
    mov rbx, [rcx + 16]         ; tabIndex
    test edx, edx
    js .done
    test r8, r8
    jz .done
    mov rcx, rbx
    mov rdx, r8
    call Tab_OnControllerReady
.done:
    xor eax, eax
    add rsp, 32
    pop rbx
    ret

; TitleChanged(this=rcx, sender=rdx, args=r8)
TitleChanged_Invoke:
    push rbx
    push rsi
    push rdi
    sub rsp, 48                 ; 24 + 48 = 72 (entry 8 -> rsp%16==0); [rsp+32]=LPWSTR
    mov rbx, [rcx + 16]         ; tabIndex
    mov rsi, rdx                ; ICoreWebView2*
    mov rcx, rbx
    call GetTabPtr
    mov rdi, rax
    cmp dword [rdi + TAB_ACTIVE_FLAG], 0
    je .done
    mov qword [rsp + 32], 0
    mov rcx, rsi
    lea rdx, [rsp + 32]
    COM_CALL rcx, VT_WV_get_DocumentTitle
    test eax, eax
    js .done
    mov rcx, [rsp + 32]
    test rcx, rcx
    jz .done
    cmp word [rcx], 0
    je .free
    ; copy up to MAX_TITLE_CHARS - 1 wide chars
    lea rdx, [rdi + TAB_TITLE_W]
    xor r8d, r8d
.copy:
    cmp r8d, MAX_TITLE_CHARS - 1
    jge .term
    mov ax, [rcx + r8*2]
    test ax, ax
    jz .term
    mov [rdx + r8*2], ax
    inc r8d
    jmp .copy
.term:
    mov word [rdx + r8*2], 0
.free:
    mov rcx, [rsp + 32]
    call CoTaskMemFree
    mov rcx, [g_hwnd]
    xor edx, edx
    xor r8d, r8d
    call InvalidateRect
    cmp rbx, [g_activeTab]
    jne .done
    call Tab_UpdateWindowTitle
.done:
    xor eax, eax
    add rsp, 48
    pop rdi
    pop rsi
    pop rbx
    ret

; NavStarting(this=rcx, sender=rdx, args=r8)
NavStarting_Invoke:
    push rbx
    push rdi
    sub rsp, 40                 ; 16 + 40 = 56
    mov rbx, [rcx + 16]
    mov rcx, rbx
    call GetTabPtr
    mov rdi, rax
    cmp dword [rdi + TAB_ACTIVE_FLAG], 0
    je .done
    mov dword [rdi + TAB_IS_LOADING], 1
    cmp rbx, [g_activeTab]
    jne .done
    mov rcx, [g_hwnd]
    xor edx, edx
    xor r8d, r8d
    call InvalidateRect
.done:
    xor eax, eax
    add rsp, 40
    pop rdi
    pop rbx
    ret

; NavCompleted(this=rcx, sender=rdx, args=r8)
NavCompleted_Invoke:
    push rbx
    push rdi
    sub rsp, 40
    mov rbx, [rcx + 16]
    mov rcx, rbx
    call GetTabPtr
    mov rdi, rax
    cmp dword [rdi + TAB_ACTIVE_FLAG], 0
    je .done
    mov dword [rdi + TAB_IS_LOADING], 0
    cmp rbx, [g_activeTab]
    jne .done
    call Tab_UpdateNavState
    mov rcx, [g_hwnd]
    xor edx, edx
    xor r8d, r8d
    call InvalidateRect
.done:
    xor eax, eax
    add rsp, 40
    pop rdi
    pop rbx
    ret

; SourceChanged(this=rcx, sender=rdx, args=r8)
SourceChanged_Invoke:
    push rbx
    push rsi
    push rdi
    sub rsp, 48
    mov rbx, [rcx + 16]
    mov rsi, rdx
    mov rcx, rbx
    call GetTabPtr
    mov rdi, rax
    cmp dword [rdi + TAB_ACTIVE_FLAG], 0
    je .done
    mov qword [rsp + 32], 0
    mov rcx, rsi
    lea rdx, [rsp + 32]
    COM_CALL rcx, VT_WV_get_Source
    test eax, eax
    js .done
    mov rsi, [rsp + 32]
    test rsi, rsi
    jz .done
    ; Ignore data: and about:blank (keep local Start Page clean)
    mov rcx, rsi
    lea rdx, [strDataPrefix]
    call WideStartsWithI
    test eax, eax
    jnz .free
    mov rcx, rsi
    lea rdx, [strAboutBlank]
    call WideStartsWithI
    test eax, eax
    jnz .free
    mov dword [rdi + TAB_IS_START], 0
    ; Copy URL into tab struct
    lea rdx, [rdi + TAB_URL_W]
    xor r8d, r8d
.copy:
    cmp r8d, MAX_URL_CHARS - 1
    jge .term
    mov ax, [rsi + r8*2]
    test ax, ax
    jz .term
    mov [rdx + r8*2], ax
    inc r8d
    jmp .copy
.term:
    mov word [rdx + r8*2], 0
    cmp rbx, [g_activeTab]
    jne .free
    call Tab_UpdateNavState
    mov rcx, [g_hwnd]
    xor edx, edx
    xor r8d, r8d
    call InvalidateRect
    cmp dword [g_addressFocused], 0
    jne .free
    lea rcx, [rdi + TAB_URL_W]
    call Tab_SetAddressText
.free:
    mov rcx, rsi
    call CoTaskMemFree
.done:
    xor eax, eax
    add rsp, 48
    pop rdi
    pop rsi
    pop rbx
    ret

; NewWindow(this=rcx, sender=rdx, args=r8)
; Intercept target="_blank" links and open inside a new FeatherBrowse tab.
NewWindow_Invoke:
    push rbx
    push rsi
    sub rsp, 56                 ; 16 + 56 = 72 -> rsp%16==0; [rsp+32]=LPWSTR
    mov rsi, r8                 ; ICoreWebView2NewWindowRequestedEventArgs*
    test rsi, rsi
    jz .done
    ; args->put_Handled(TRUE)
    mov rcx, rsi
    mov edx, TRUE
    COM_CALL rcx, VT_NW_put_Handled
    ; args->get_Uri(&uri)
    mov qword [rsp + 32], 0
    mov rcx, rsi
    lea rdx, [rsp + 32]
    COM_CALL rcx, VT_NW_get_Uri
    test eax, eax
    js .done
    mov rbx, [rsp + 32]
    test rbx, rbx
    jz .done
    cmp word [rbx], 0
    je .free
    mov rcx, rbx
    mov edx, TRUE
    call Tab_OpenNew
.free:
    mov rcx, rbx
    call CoTaskMemFree
.done:
    xor eax, eax
    add rsp, 56
    pop rsi
    pop rbx
    ret

; TrySuspendCompleted(this=rcx, hr=edx, succeeded=r8d)
TrySuspend_Invoke:
    xor eax, eax
    ret
