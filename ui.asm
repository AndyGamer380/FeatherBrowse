; ============================================================================
; ui.asm - Minimal Win32 GDI renderer for tabs, refresh button, and search bar
; Assemble: nasm -f win64 ui.asm -o ui.obj
; ============================================================================

bits 64
default rel

%include "win64.inc"

extern GetClientRect
extern CreateSolidBrush
extern CreatePen
extern SelectObject
extern DeleteObject
extern FillRect
extern MoveToEx
extern LineTo
extern Arc
extern Rectangle
extern SetBkMode
extern SetTextColor
extern DrawTextW
extern InvalidateRect
extern TrackMouseEvent
extern LoadCursorW
extern SetCursor
extern GetWindowTextW
extern CallWindowProcW
extern SendMessageW
extern SetFocus

extern g_hwnd
extern g_hwndAddress
extern g_origEditProc
extern g_hFontUi
extern g_tabs
extern g_tabOrder
extern g_tabCount
extern g_activeTab
extern g_addressFocused
extern Tab_OpenNew
extern Tab_Activate
extern Tab_Close
extern Tab_NavigateActive
extern Tab_RefreshOrStop
extern Tab_GoBack
extern Tab_GoForward
extern Tab_SetAddressText

global g_newTabRect
global g_hoverTab
global g_hoverCloseTab
global g_hoverNewTab
global g_hoverBack
global g_hoverForward
global g_hoverRefresh
global UI_RecalcTabLayout
global UI_PaintHeader
global UI_OnMouseMove
global UI_OnMouseLeave
global UI_OnMouseDown
global UI_OnDoubleClick
global UI_OnSetCursor
global UI_EditSubclassProc

section .data align=8
g_hoverTab:         dq -1
g_hoverCloseTab:    dq -1
g_hoverNewTab:      dd 0
g_hoverBack:        dd 0
g_hoverForward:     dd 0
g_hoverRefresh:     dd 0

section .bss align=16
g_newTabRect:       resd 4              ; left, top, right, bottom
g_clientRect:       resd 4
g_inputBuf:         resw MAX_URL_CHARS
g_tme:              resd 6              ; TRACKMOUSEEVENT (24 bytes)

section .text

; Helper: rax = &g_tabs[rcx]
TabPtr:
    imul rax, rcx, TAB_STRUCT_SIZE
    lea rdx, [g_tabs]
    add rax, rdx
    ret

; Helper: test if (x=ecx, y=edx) is inside RECT* (r8) -> eax = 1/0
PtInRectSimple:
    cmp ecx, [r8 + 0]
    jl .no
    cmp ecx, [r8 + 8]
    jge .no
    cmp edx, [r8 + 4]
    jl .no
    cmp edx, [r8 + 12]
    jge .no
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; Helper: DrawLineXY(hdc=rcx, x1=edx, y1=r8d, x2=r9d, y2=[rsp+40])
DrawLineXY:
    push rbx
    push rsi
    push rdi
    sub rsp, 32                 ; entry%16==8, +24 pushes + 32 = +56 -> rsp%16==0
    mov rbx, rcx
    mov esi, r9d
    mov edi, [rsp + 32 + 24 + 40] ; 5th argument y2
    xor r9d, r9d
    call MoveToEx
    mov rcx, rbx
    mov edx, esi
    mov r8d, edi
    call LineTo
    add rsp, 32
    pop rdi
    pop rsi
    pop rbx
    ret

; ============================================================================
; UI_RecalcTabLayout - compute tab bounds & + button inside tab strip
; ============================================================================
UI_RecalcTabLayout:
    push rbx
    push rsi
    push rdi
    sub rsp, 40                 ; 24 + 40 = 64 -> rsp%16==0

    mov rcx, [g_hwnd]
    test rcx, rcx
    jz .done
    lea rdx, [g_clientRect]
    call GetClientRect

    mov eax, [g_clientRect + 8]
    sub eax, TAB_LEFT_PAD
    sub eax, (NEW_TAB_BTN_W + 14)
    cmp eax, TAB_MIN_W
    jge .avail_ok
    mov eax, TAB_MIN_W
.avail_ok:
    mov ecx, [g_tabCount]
    cmp ecx, 1
    jge .cnt_ok
    mov ecx, 1
.cnt_ok:
    xor edx, edx
    div ecx
    cmp eax, TAB_MAX_W
    jle .cap_lo
    mov eax, TAB_MAX_W
.cap_lo:
    cmp eax, TAB_MIN_W
    jge .w_ok
    mov eax, TAB_MIN_W
.w_ok:
    mov edi, eax                ; tabWidth

    mov esi, TAB_LEFT_PAD       ; x cursor
    xor ebx, ebx
.loop:
    cmp ebx, [g_tabCount]
    jge .plus
    lea rax, [g_tabOrder]
    movsxd rcx, dword [rax + rbx*4]
    call TabPtr

    mov [rax + TAB_RECT_LEFT], esi
    mov dword [rax + TAB_RECT_TOP], TAB_TOP_PAD
    lea ecx, [esi + edi]
    mov [rax + TAB_RECT_RIGHT], ecx
    mov dword [rax + TAB_RECT_BOTTOM], TAB_BAR_HEIGHT

    ; Close X button (16x16 on right edge)
    mov edx, ecx
    sub edx, 22
    mov [rax + TAB_CLOSE_LEFT], edx
    add edx, 16
    mov [rax + TAB_CLOSE_RIGHT], edx
    mov dword [rax + TAB_CLOSE_TOP], TAB_TOP_PAD + 7
    mov dword [rax + TAB_CLOSE_BOTTOM], TAB_TOP_PAD + 23

    add esi, edi
    add esi, 2
    inc ebx
    jmp .loop

.plus:
    add esi, 2
    mov [g_newTabRect + 0], esi
    mov dword [g_newTabRect + 4], TAB_TOP_PAD + 2
    lea ecx, [esi + NEW_TAB_BTN_W]
    mov [g_newTabRect + 8], ecx
    mov dword [g_newTabRect + 12], TAB_BAR_HEIGHT - 3

.done:
    add rsp, 40
    pop rdi
    pop rsi
    pop rbx
    ret

; ============================================================================
; UI_PaintHeader(hdc=rcx, width=edx)
; RBP-framed locals prevent any offset bugs across pushes or 9-arg GDI Arc().
; ============================================================================
UI_PaintHeader:
    push rbp
    mov rbp, rsp
    push rbx
    push rsi
    push rdi
    push r12
    push r13
    push r14
    push r15
    ; Pushed 8 regs (64 bytes, so entry%16==8 -> rsp%16==8). Allocate 192 bytes + 8 align = 200 -> rsp%16==0.
    ; Local frame slots relative to RBP (below the 7 saved regs at [rbp-56]):
    ;   [rbp-64]  oldPen
    ;   [rbp-72]  oldFont
    ;   [rbp-80]  brushTabStrip
    ;   [rbp-88]  brushWhite
    ;   [rbp-96]  brushTabHover
    ;   [rbp-104] brushCloseHover
    ;   [rbp-112] brushAddrBg
    ;   [rbp-120] penBorder
    ;   [rbp-128] penPlus
    ;   [rbp-136] penAddr
    ;   [rbp-144] slotIndex
    ;   [rbp-160] rectTmp (16 bytes)
    ;   [rbp-168] penX
    ;   [rbp-172] cyTmp
    ;   Outgoing call args sit safely at [rsp+0..rsp+71] (9 args for Arc!)
    sub rsp, 200

    mov rbx, rcx                ; hdc
    mov r12d, edx               ; clientWidth

    ; Fill tab strip background
    mov ecx, CLR_TAB_STRIP
    call CreateSolidBrush
    mov [rbp - 80], rax

    mov dword [rbp - 160], 0
    mov dword [rbp - 156], 0
    mov [rbp - 152], r12d
    mov dword [rbp - 148], TAB_BAR_HEIGHT
    mov rcx, rbx
    lea rdx, [rbp - 160]
    mov r8, [rbp - 80]
    call FillRect

    ; Fill toolbar background
    mov ecx, CLR_TOOLBAR
    call CreateSolidBrush
    mov [rbp - 88], rax

    mov dword [rbp - 160], 0
    mov dword [rbp - 156], TAB_BAR_HEIGHT
    mov [rbp - 152], r12d
    mov dword [rbp - 148], HEADER_HEIGHT
    mov rcx, rbx
    lea rdx, [rbp - 160]
    mov r8, [rbp - 88]
    call FillRect

    ; Common brushes & border pen
    mov ecx, CLR_TAB_HOVER
    call CreateSolidBrush
    mov [rbp - 96], rax

    mov ecx, CLR_CLOSE_HOVER
    call CreateSolidBrush
    mov [rbp - 104], rax

    mov ecx, PS_SOLID
    mov edx, 1
    mov r8d, CLR_BORDER
    call CreatePen
    mov [rbp - 120], rax

    mov rcx, rbx
    mov rdx, rax
    call SelectObject
    mov [rbp - 64], rax         ; oldPen

    ; Hairlines beneath tab strip and toolbar
    mov rcx, rbx
    xor edx, edx
    mov r8d, TAB_BAR_HEIGHT - 1
    mov r9d, r12d
    mov dword [rsp + 32], TAB_BAR_HEIGHT - 1
    call DrawLineXY

    mov rcx, rbx
    xor edx, edx
    mov r8d, HEADER_HEIGHT - 1
    mov r9d, r12d
    mov dword [rsp + 32], HEADER_HEIGHT - 1
    call DrawLineXY

    ; Font & background mode
    mov rcx, rbx
    mov edx, TRANSPARENT
    call SetBkMode

    mov rcx, rbx
    mov rdx, [g_hFontUi]
    call SelectObject
    mov [rbp - 72], rax         ; oldFont

    ; --- Draw all open tabs ---
    xor r13d, r13d              ; index in g_tabOrder
.tab_loop:
    cmp r13d, [g_tabCount]
    jge .tabs_done
    lea rax, [g_tabOrder]
    movsxd rcx, dword [rax + r13*4]
    mov [rbp - 144], rcx        ; slotIndex
    call TabPtr
    mov r14, rax                ; r14 = &g_tabs[slotIndex]

    ; Fill tab background if active or hovered
    mov rax, [rbp - 144]
    cmp rax, [g_activeTab]
    je .fill_active
    cmp rax, [g_hoverTab]
    je .fill_hover
    jmp .tab_border

.fill_active:
    mov r8, [rbp - 88]
    jmp .do_fill
.fill_hover:
    mov r8, [rbp - 96]
.do_fill:
    mov rcx, rbx
    lea rdx, [r14 + TAB_RECT_LEFT]
    call FillRect

.tab_border:
    mov rcx, rbx
    mov rdx, [rbp - 120]
    call SelectObject

    mov rax, [rbp - 144]
    cmp rax, [g_activeTab]
    jne .inactive_sep

    ; Active tab: top, left, right border
    mov rcx, rbx
    mov edx, [r14 + TAB_RECT_LEFT]
    mov r8d, [r14 + TAB_RECT_TOP]
    mov r9d, [r14 + TAB_RECT_RIGHT]
    mov eax, [r14 + TAB_RECT_TOP]
    mov [rsp + 32], eax
    call DrawLineXY

    mov rcx, rbx
    mov edx, [r14 + TAB_RECT_LEFT]
    mov r8d, [r14 + TAB_RECT_TOP]
    mov r9d, [r14 + TAB_RECT_LEFT]
    mov eax, [r14 + TAB_RECT_BOTTOM]
    mov [rsp + 32], eax
    call DrawLineXY

    mov rcx, rbx
    mov edx, [r14 + TAB_RECT_RIGHT]
    mov r8d, [r14 + TAB_RECT_TOP]
    mov r9d, [r14 + TAB_RECT_RIGHT]
    mov eax, [r14 + TAB_RECT_BOTTOM]
    mov [rsp + 32], eax
    call DrawLineXY
    jmp .tab_text

.inactive_sep:
    mov rcx, rbx
    mov edx, [r14 + TAB_RECT_RIGHT]
    mov r8d, [r14 + TAB_RECT_TOP]
    add r8d, 6
    mov r9d, [r14 + TAB_RECT_RIGHT]
    mov eax, [r14 + TAB_RECT_BOTTOM]
    sub eax, 6
    mov [rsp + 32], eax
    call DrawLineXY

.tab_text:
    mov edx, CLR_TEXT_MUTED
    mov rax, [rbp - 144]
    cmp rax, [g_activeTab]
    jne .set_col
    mov edx, CLR_TEXT_PRIMARY
.set_col:
    mov rcx, rbx
    call SetTextColor

    mov eax, [r14 + TAB_RECT_LEFT]
    add eax, 10
    mov [rbp - 160], eax
    mov eax, [r14 + TAB_RECT_TOP]
    mov [rbp - 156], eax
    mov eax, [r14 + TAB_RECT_RIGHT]
    sub eax, 26
    mov [rbp - 152], eax
    mov eax, [r14 + TAB_RECT_BOTTOM]
    mov [rbp - 148], eax

    mov rcx, rbx
    lea rdx, [r14 + TAB_TITLE_W]
    mov r8d, -1
    lea r9, [rbp - 160]
    mov dword [rsp + 32], (DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX)
    call DrawTextW

    ; Close button hover fill
    mov rax, [rbp - 144]
    cmp rax, [g_hoverCloseTab]
    jne .draw_x
    mov rcx, rbx
    lea rdx, [r14 + TAB_CLOSE_LEFT]
    mov r8, [rbp - 104]
    call FillRect

.draw_x:
    mov r8d, CLR_TEXT_MUTED
    mov rax, [rbp - 144]
    cmp rax, [g_activeTab]
    je .x_dark
    cmp rax, [g_hoverCloseTab]
    jne .x_pen
.x_dark:
    mov r8d, CLR_TEXT_PRIMARY
.x_pen:
    mov ecx, PS_SOLID
    mov edx, 1
    call CreatePen
    mov [rbp - 168], rax
    mov rcx, rbx
    mov rdx, rax
    call SelectObject

    mov rcx, rbx
    mov edx, [r14 + TAB_CLOSE_LEFT]
    add edx, 4
    mov r8d, [r14 + TAB_CLOSE_TOP]
    add r8d, 4
    mov r9d, [r14 + TAB_CLOSE_RIGHT]
    sub r9d, 4
    mov eax, [r14 + TAB_CLOSE_BOTTOM]
    sub eax, 4
    mov [rsp + 32], eax
    call DrawLineXY

    mov rcx, rbx
    mov edx, [r14 + TAB_CLOSE_RIGHT]
    sub edx, 4
    mov r8d, [r14 + TAB_CLOSE_TOP]
    add r8d, 4
    mov r9d, [r14 + TAB_CLOSE_LEFT]
    add r9d, 4
    mov eax, [r14 + TAB_CLOSE_BOTTOM]
    sub eax, 4
    mov [rsp + 32], eax
    call DrawLineXY

    mov rcx, rbx
    mov rdx, [rbp - 120]
    call SelectObject
    mov rcx, [rbp - 168]
    call DeleteObject

    inc r13d
    jmp .tab_loop

.tabs_done:
    mov rcx, rbx
    mov rdx, [rbp - 72]
    call SelectObject

    ; --- New Tab (+) button ---
    cmp dword [g_hoverNewTab], 0
    je .draw_plus
    mov rcx, rbx
    lea rdx, [g_newTabRect]
    mov r8, [rbp - 96]
    call FillRect

.draw_plus:
    mov ecx, PS_SOLID
    mov edx, 2
    mov r8d, CLR_TEXT_PRIMARY
    call CreatePen
    mov [rbp - 128], rax
    mov rcx, rbx
    mov rdx, rax
    call SelectObject

    mov eax, [g_newTabRect + 0]
    add eax, [g_newTabRect + 8]
    sar eax, 1
    mov esi, eax                ; cx
    mov eax, [g_newTabRect + 4]
    add eax, [g_newTabRect + 12]
    sar eax, 1
    mov [rbp - 172], eax        ; cy

    mov rcx, rbx
    lea edx, [esi - 5]
    mov r8d, [rbp - 172]
    lea r9d, [esi + 5]
    mov eax, [rbp - 172]
    mov [rsp + 32], eax
    call DrawLineXY

    mov rcx, rbx
    mov edx, esi
    mov r8d, [rbp - 172]
    sub r8d, 5
    mov r9d, esi
    mov eax, [rbp - 172]
    add eax, 5
    mov [rsp + 32], eax
    call DrawLineXY

    ; --- Back (<-) button ---
    xor esi, esi                ; canGoBack
    xor edi, edi                ; canGoForward
    mov rax, [g_activeTab]
    test rax, rax
    js .nav_state_ok
    mov rcx, rax
    call TabPtr
    mov esi, [rax + TAB_CAN_GO_BACK]
    mov edi, [rax + TAB_CAN_GO_FORWARD]
.nav_state_ok:

    cmp dword [g_hoverBack], 0
    je .draw_back_icon
    test esi, esi
    jz .draw_back_icon
    mov ecx, CLR_REFRESH_HOVER
    call CreateSolidBrush
    mov r15, rax
    mov dword [rbp - 160], BACK_BTN_X
    mov dword [rbp - 156], BACK_BTN_Y
    mov dword [rbp - 152], BACK_BTN_X + BACK_BTN_W
    mov dword [rbp - 148], BACK_BTN_Y + BACK_BTN_H
    mov rcx, rbx
    lea rdx, [rbp - 160]
    mov r8, r15
    call FillRect
    mov rcx, r15
    call DeleteObject

.draw_back_icon:
    mov r8d, CLR_BORDER
    test esi, esi
    jz .mk_back_pen
    mov r8d, CLR_TEXT_PRIMARY
.mk_back_pen:
    mov ecx, PS_SOLID
    mov edx, 2
    call CreatePen
    mov r15, rax
    mov rcx, rbx
    mov rdx, rax
    call SelectObject

    ; Left arrow centered in (BACK_BTN_X, BACK_BTN_Y, 30, 30)
    mov rcx, rbx
    mov edx, BACK_BTN_X + 9
    mov r8d, BACK_BTN_Y + 15
    mov r9d, BACK_BTN_X + 21
    mov dword [rsp + 32], BACK_BTN_Y + 15
    call DrawLineXY
    mov rcx, rbx
    mov edx, BACK_BTN_X + 9
    mov r8d, BACK_BTN_Y + 15
    mov r9d, BACK_BTN_X + 14
    mov dword [rsp + 32], BACK_BTN_Y + 10
    call DrawLineXY
    mov rcx, rbx
    mov edx, BACK_BTN_X + 9
    mov r8d, BACK_BTN_Y + 15
    mov r9d, BACK_BTN_X + 14
    mov dword [rsp + 32], BACK_BTN_Y + 20
    call DrawLineXY

    mov rcx, rbx
    mov rdx, [rbp - 128]
    call SelectObject
    mov rcx, r15
    call DeleteObject

    ; --- Forward (->) button ---
    cmp dword [g_hoverForward], 0
    je .draw_fwd_icon
    test edi, edi
    jz .draw_fwd_icon
    mov ecx, CLR_REFRESH_HOVER
    call CreateSolidBrush
    mov r15, rax
    mov dword [rbp - 160], FWD_BTN_X
    mov dword [rbp - 156], FWD_BTN_Y
    mov dword [rbp - 152], FWD_BTN_X + FWD_BTN_W
    mov dword [rbp - 148], FWD_BTN_Y + FWD_BTN_H
    mov rcx, rbx
    lea rdx, [rbp - 160]
    mov r8, r15
    call FillRect
    mov rcx, r15
    call DeleteObject

.draw_fwd_icon:
    mov r8d, CLR_BORDER
    test edi, edi
    jz .mk_fwd_pen
    mov r8d, CLR_TEXT_PRIMARY
.mk_fwd_pen:
    mov ecx, PS_SOLID
    mov edx, 2
    call CreatePen
    mov r15, rax
    mov rcx, rbx
    mov rdx, rax
    call SelectObject

    ; Right arrow centered in (FWD_BTN_X, FWD_BTN_Y, 30, 30)
    mov rcx, rbx
    mov edx, FWD_BTN_X + 9
    mov r8d, FWD_BTN_Y + 15
    mov r9d, FWD_BTN_X + 21
    mov dword [rsp + 32], FWD_BTN_Y + 15
    call DrawLineXY
    mov rcx, rbx
    mov edx, FWD_BTN_X + 21
    mov r8d, FWD_BTN_Y + 15
    mov r9d, FWD_BTN_X + 16
    mov dword [rsp + 32], FWD_BTN_Y + 10
    call DrawLineXY
    mov rcx, rbx
    mov edx, FWD_BTN_X + 21
    mov r8d, FWD_BTN_Y + 15
    mov r9d, FWD_BTN_X + 16
    mov dword [rsp + 32], FWD_BTN_Y + 20
    call DrawLineXY

    mov rcx, rbx
    mov rdx, [rbp - 128]
    call SelectObject
    mov rcx, r15
    call DeleteObject

    ; --- Refresh / Stop button ---
    cmp dword [g_hoverRefresh], 0
    je .refresh_icon
    mov ecx, CLR_REFRESH_HOVER
    call CreateSolidBrush
    mov r15, rax
    mov dword [rbp - 160], REFRESH_BTN_X
    mov dword [rbp - 156], REFRESH_BTN_Y
    mov dword [rbp - 152], REFRESH_BTN_X + REFRESH_BTN_W
    mov dword [rbp - 148], REFRESH_BTN_Y + REFRESH_BTN_H
    mov rcx, rbx
    lea rdx, [rbp - 160]
    mov r8, r15
    call FillRect
    mov rcx, r15
    call DeleteObject

.refresh_icon:
    mov rax, [g_activeTab]
    test rax, rax
    js .draw_reload
    mov rcx, rax
    call TabPtr
    cmp dword [rax + TAB_IS_LOADING], 1
    jne .draw_reload

    ; Stop (X)
    mov rcx, rbx
    mov edx, REFRESH_BTN_X + 10
    mov r8d, REFRESH_BTN_Y + 10
    mov r9d, REFRESH_BTN_X + 20
    mov dword [rsp + 32], REFRESH_BTN_Y + 20
    call DrawLineXY

    mov rcx, rbx
    mov edx, REFRESH_BTN_X + 20
    mov r8d, REFRESH_BTN_Y + 10
    mov r9d, REFRESH_BTN_X + 10
    mov dword [rsp + 32], REFRESH_BTN_Y + 20
    call DrawLineXY
    jmp .addr_frame

.draw_reload:
    ; Refresh circular arrow via GDI Arc + crisp arrowhead
    mov rcx, rbx
    mov edx, REFRESH_BTN_X + 8
    mov r8d, REFRESH_BTN_Y + 8
    mov r9d, REFRESH_BTN_X + 22
    mov dword [rsp + 32], REFRESH_BTN_Y + 22
    mov dword [rsp + 40], REFRESH_BTN_X + 20
    mov dword [rsp + 48], REFRESH_BTN_Y + 10
    mov dword [rsp + 56], REFRESH_BTN_X + 22
    mov dword [rsp + 64], REFRESH_BTN_Y + 14
    call Arc

    mov rcx, rbx
    mov edx, REFRESH_BTN_X + 19
    mov r8d, REFRESH_BTN_Y + 7
    mov r9d, REFRESH_BTN_X + 21
    mov dword [rsp + 32], REFRESH_BTN_Y + 12
    call DrawLineXY

    mov rcx, rbx
    mov edx, REFRESH_BTN_X + 21
    mov r8d, REFRESH_BTN_Y + 12
    mov r9d, REFRESH_BTN_X + 16
    mov dword [rsp + 32], REFRESH_BTN_Y + 11
    call DrawLineXY

.addr_frame:
    mov r8d, CLR_BORDER
    cmp dword [g_addressFocused], 0
    je .mk_addr_pen
    mov r8d, CLR_ACCENT_BLUE
.mk_addr_pen:
    mov ecx, PS_SOLID
    mov edx, 1
    call CreatePen
    mov [rbp - 136], rax
    mov rcx, rbx
    mov rdx, rax
    call SelectObject

    mov ecx, CLR_ADDR_BG
    call CreateSolidBrush
    mov [rbp - 112], rax
    mov rcx, rbx
    mov rdx, rax
    call SelectObject

    mov r9d, r12d
    sub r9d, ADDR_RIGHT_PAD
    cmp r9d, ADDR_FRAME_X + 60
    jge .aw_ok
    mov r9d, ADDR_FRAME_X + 60
.aw_ok:
    mov rcx, rbx
    mov edx, ADDR_FRAME_X
    mov r8d, ADDR_FRAME_Y
    mov dword [rsp + 32], ADDR_FRAME_Y + ADDR_FRAME_H
    call Rectangle

    ; Restore original pen and clean up GDI objects
    mov rcx, rbx
    mov rdx, [rbp - 64]
    call SelectObject

    mov rcx, [rbp - 80]
    call DeleteObject
    mov rcx, [rbp - 88]
    call DeleteObject
    mov rcx, [rbp - 96]
    call DeleteObject
    mov rcx, [rbp - 104]
    call DeleteObject
    mov rcx, [rbp - 112]
    call DeleteObject
    mov rcx, [rbp - 120]
    call DeleteObject
    mov rcx, [rbp - 128]
    call DeleteObject
    mov rcx, [rbp - 136]
    call DeleteObject

    add rsp, 200
    pop r15
    pop r14
    pop r13
    pop r12
    pop rdi
    pop rsi
    pop rbx
    pop rbp
    ret

; ============================================================================
; Mouse & Cursor handlers
; ============================================================================
UI_OnMouseMove:
    ; ecx = x, edx = y
    push rbx
    push rsi
    push rdi
    push r12
    push r13
    push r14
    push r15
    sub rsp, 64                 ; entry%16==8, +56 pushes = 64 (%16==0), +64 = 128 (%16==0)
    mov r12d, ecx               ; x
    mov r13d, edx               ; y

    mov dword [g_tme + 0], 24
    mov dword [g_tme + 4], TME_LEAVE
    mov rax, [g_hwnd]
    mov [g_tme + 8], rax
    mov dword [g_tme + 16], 0
    lea rcx, [g_tme]
    call TrackMouseEvent

    mov rbx, -1                 ; newHoverTab
    mov rsi, -1                 ; newHoverClose
    xor edi, edi                ; newHoverNewTab
    xor r15d, r15d              ; newHoverRefresh
    mov dword [rsp + 36], 0     ; newHoverBack
    mov dword [rsp + 40], 0     ; newHoverForward

    mov ecx, r12d
    mov edx, r13d
    lea r8, [g_newTabRect]
    call PtInRectSimple
    test eax, eax
    jz .chk_back
    mov edi, 1
    jmp .chk_diff

.chk_back:
    cmp r12d, BACK_BTN_X
    jl .chk_fwd
    cmp r12d, BACK_BTN_X + BACK_BTN_W
    jge .chk_fwd
    cmp r13d, BACK_BTN_Y
    jl .chk_fwd
    cmp r13d, BACK_BTN_Y + BACK_BTN_H
    jge .chk_fwd
    mov dword [rsp + 36], 1
    jmp .chk_diff

.chk_fwd:
    cmp r12d, FWD_BTN_X
    jl .chk_refresh
    cmp r12d, FWD_BTN_X + FWD_BTN_W
    jge .chk_refresh
    cmp r13d, FWD_BTN_Y
    jl .chk_refresh
    cmp r13d, FWD_BTN_Y + FWD_BTN_H
    jge .chk_refresh
    mov dword [rsp + 40], 1
    jmp .chk_diff

.chk_refresh:
    cmp r12d, REFRESH_BTN_X
    jl .chk_tabs
    cmp r12d, REFRESH_BTN_X + REFRESH_BTN_W
    jge .chk_tabs
    cmp r13d, REFRESH_BTN_Y
    jl .chk_tabs
    cmp r13d, REFRESH_BTN_Y + REFRESH_BTN_H
    jge .chk_tabs
    mov r15d, 1
    jmp .chk_diff

.chk_tabs:
    xor r14d, r14d
.tl:
    cmp r14d, [g_tabCount]
    jge .chk_diff
    lea rax, [g_tabOrder]
    movsxd rcx, dword [rax + r14*4]
    mov [rsp + 48], rcx         ; save 8-byte slot safely (outside [rsp+36..43])
    call TabPtr
    push rax
    sub rsp, 8
    mov ecx, r12d
    mov edx, r13d
    lea r8, [rax + TAB_RECT_LEFT]
    call PtInRectSimple
    add rsp, 8
    pop r9
    test eax, eax
    jz .tnext
    mov rbx, [rsp + 48]
    mov ecx, r12d
    mov edx, r13d
    lea r8, [r9 + TAB_CLOSE_LEFT]
    call PtInRectSimple
    test eax, eax
    jz .chk_diff
    mov rsi, rbx
    jmp .chk_diff
.tnext:
    inc r14d
    jmp .tl

.chk_diff:
    mov eax, [rsp + 36]
    mov ecx, [rsp + 40]
    cmp rbx, [g_hoverTab]
    jne .update
    cmp rsi, [g_hoverCloseTab]
    jne .update
    cmp edi, [g_hoverNewTab]
    jne .update
    cmp eax, [g_hoverBack]
    jne .update
    cmp ecx, [g_hoverForward]
    jne .update
    cmp r15d, [g_hoverRefresh]
    jne .update
    jmp .done
.update:
    mov [g_hoverTab], rbx
    mov [g_hoverCloseTab], rsi
    mov [g_hoverNewTab], edi
    mov [g_hoverBack], eax
    mov [g_hoverForward], ecx
    mov [g_hoverRefresh], r15d
    mov rcx, [g_hwnd]
    xor edx, edx
    xor r8d, r8d
    call InvalidateRect
.done:
    add rsp, 64
    pop r15
    pop r14
    pop r13
    pop r12
    pop rdi
    pop rsi
    pop rbx
    ret

UI_OnMouseLeave:
    sub rsp, 40
    mov qword [g_hoverTab], -1
    mov qword [g_hoverCloseTab], -1
    mov dword [g_hoverNewTab], 0
    mov dword [g_hoverBack], 0
    mov dword [g_hoverForward], 0
    mov dword [g_hoverRefresh], 0
    mov rcx, [g_hwnd]
    xor edx, edx
    xor r8d, r8d
    call InvalidateRect
    add rsp, 40
    ret

UI_OnMouseDown:
    ; ecx = x, edx = y, r8d = isMiddleButton (0 = left, 1 = middle)
    push rbx
    push rsi
    push rdi
    push r12
    push r13
    sub rsp, 48
    mov ebx, ecx
    mov esi, edx
    mov r12d, r8d

    test r12d, r12d
    jnz .chk_tabs

    mov ecx, ebx
    mov edx, esi
    lea r8, [g_newTabRect]
    call PtInRectSimple
    test eax, eax
    jz .chk_ref
    xor ecx, ecx
    mov edx, TRUE
    call Tab_OpenNew
    mov rcx, [g_hwndAddress]
    call SetFocus
    jmp .done

.chk_ref:
    cmp ebx, BACK_BTN_X
    jl .chk_fwd_click
    cmp ebx, BACK_BTN_X + BACK_BTN_W
    jge .chk_fwd_click
    cmp esi, BACK_BTN_Y
    jl .chk_fwd_click
    cmp esi, BACK_BTN_Y + BACK_BTN_H
    jge .chk_fwd_click
    call Tab_GoBack
    jmp .done

.chk_fwd_click:
    cmp ebx, FWD_BTN_X
    jl .chk_ref_click
    cmp ebx, FWD_BTN_X + FWD_BTN_W
    jge .chk_ref_click
    cmp esi, FWD_BTN_Y
    jl .chk_ref_click
    cmp esi, FWD_BTN_Y + FWD_BTN_H
    jge .chk_ref_click
    call Tab_GoForward
    jmp .done

.chk_ref_click:
    cmp ebx, REFRESH_BTN_X
    jl .chk_tabs
    cmp ebx, REFRESH_BTN_X + REFRESH_BTN_W
    jge .chk_tabs
    cmp esi, REFRESH_BTN_Y
    jl .chk_tabs
    cmp esi, REFRESH_BTN_Y + REFRESH_BTN_H
    jge .chk_tabs
    call Tab_RefreshOrStop
    jmp .done

.chk_tabs:
    xor edi, edi
.tl:
    cmp edi, [g_tabCount]
    jge .done
    lea rax, [g_tabOrder]
    movsxd r13, dword [rax + rdi*4]
    mov rcx, r13
    call TabPtr
    mov [rsp + 32], rax
    mov ecx, ebx
    mov edx, esi
    lea r8, [rax + TAB_RECT_LEFT]
    call PtInRectSimple
    test eax, eax
    jz .tnext
    test r12d, r12d
    jnz .do_close
    mov r9, [rsp + 32]
    mov ecx, ebx
    mov edx, esi
    lea r8, [r9 + TAB_CLOSE_LEFT]
    call PtInRectSimple
    test eax, eax
    jnz .do_close
    mov rcx, r13
    call Tab_Activate
    jmp .done
.do_close:
    mov rcx, r13
    call Tab_Close
    jmp .done
.tnext:
    inc edi
    jmp .tl

.done:
    add rsp, 48
    pop r13
    pop r12
    pop rdi
    pop rsi
    pop rbx
    ret

UI_OnDoubleClick:
    sub rsp, 40
    cmp edx, TAB_BAR_HEIGHT
    jge .done
    cmp qword [g_hoverTab], -1
    jne .done
    xor ecx, ecx
    mov edx, TRUE
    call Tab_OpenNew
    mov rcx, [g_hwndAddress]
    call SetFocus
.done:
    add rsp, 40
    ret

UI_OnSetCursor:
    sub rsp, 40
    cmp qword [g_hoverTab], -1
    jne .hand
    cmp dword [g_hoverNewTab], 0
    jne .hand
    cmp dword [g_hoverBack], 0
    jne .hand
    cmp dword [g_hoverForward], 0
    jne .hand
    cmp dword [g_hoverRefresh], 0
    jne .hand
    xor eax, eax
    add rsp, 40
    ret
.hand:
    xor ecx, ecx
    mov edx, IDC_HAND
    call LoadCursorW
    mov rcx, rax
    call SetCursor
    mov eax, 1
    add rsp, 40
    ret

; ============================================================================
; UI_EditSubclassProc - preserves lParam (r9 -> r12) cleanly for CallWindowProcW
; ============================================================================
UI_EditSubclassProc:
    push rbx
    push rsi
    push rdi
    push r12
    sub rsp, 56                 ; 32 + 56 = 88 -> rsp%16==0
    mov rbx, rcx                ; hwnd
    mov esi, edx                ; msg
    mov rdi, r8                 ; wParam
    mov r12, r9                 ; lParam

    cmp esi, WM_KEYDOWN
    je .keydown
    cmp esi, WM_CHAR
    je .char
    cmp esi, WM_SETFOCUS
    je .focus_in
    cmp esi, 0x0008             ; WM_KILLFOCUS
    je .focus_out
    jmp .default

.focus_in:
    mov dword [g_addressFocused], 1
    mov rcx, [g_hwnd]
    xor edx, edx
    xor r8d, r8d
    call InvalidateRect
    mov rcx, rbx
    mov edx, EM_SETSEL
    xor r8d, r8d
    mov r9, -1
    call SendMessageW
    jmp .default

.focus_out:
    mov dword [g_addressFocused], 0
    mov rcx, [g_hwnd]
    xor edx, edx
    xor r8d, r8d
    call InvalidateRect
    jmp .default

.char:
    cmp rdi, VK_RETURN
    je .ret_zero
    cmp rdi, VK_ESCAPE
    je .ret_zero
    jmp .default

.keydown:
    cmp rdi, VK_RETURN
    je .enter
    cmp rdi, VK_ESCAPE
    je .escape
    jmp .default

.enter:
    mov rcx, rbx
    lea rdx, [g_inputBuf]
    mov r8d, MAX_URL_CHARS
    call GetWindowTextW
    lea rcx, [g_inputBuf]
    call Tab_NavigateActive
    jmp .ret_zero

.escape:
    mov rax, [g_activeTab]
    test rax, rax
    js .ret_zero
    mov rcx, rax
    call TabPtr
    cmp dword [rax + TAB_IS_START], 1
    je .clr
    lea rcx, [rax + TAB_URL_W]
    call Tab_SetAddressText
    jmp .ret_zero
.clr:
    lea rcx, [g_inputBuf]
    mov word [rcx], 0
    call Tab_SetAddressText
    jmp .ret_zero

.ret_zero:
    xor eax, eax
    add rsp, 56
    pop r12
    pop rdi
    pop rsi
    pop rbx
    ret

.default:
    mov rcx, [g_origEditProc]
    mov rdx, rbx
    mov r8d, esi
    mov r9, rdi
    mov [rsp + 32], r12         ; exact original lParam
    call CallWindowProcW
    add rsp, 56
    pop r12
    pop rdi
    pop rsi
    pop rbx
    ret
