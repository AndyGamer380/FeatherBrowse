; ============================================================================
; win64.inc - Constants, structures, COM vtable offsets, and ABI helpers
; FeatherBrowse (Pure x86-64 NASM Assembly for Windows 10 + w64devkit)
; ============================================================================

%ifndef WIN64_INC
%define WIN64_INC

; --- General Win32 constants ---
%define NULL                        0
%define TRUE                        1
%define FALSE                       0
%define S_OK                        0
%define E_POINTER                   0x80004003
%define E_NOINTERFACE               0x80004002
%define COINIT_APARTMENTTHREADED    2

; --- Window styles ---
%define WS_OVERLAPPEDWINDOW         0x00CF0000
%define WS_CLIPCHILDREN             0x02000000
%define WS_CHILD                    0x40000000
%define WS_VISIBLE                  0x10000000
%define WS_TABSTOP                  0x00010000
%define ES_AUTOHSCROLL              0x0080
%define ES_LEFT                     0x0000

; --- Class styles ---
%define CS_HREDRAW                  0x0002
%define CS_VREDRAW                  0x0001
%define CS_DBLCLKS                  0x0008

; --- Window messages ---
%define WM_CREATE                   0x0001
%define WM_DESTROY                  0x0002
%define WM_SIZE                     0x0005
%define WM_SETFOCUS                 0x0007
%define WM_PAINT                    0x000F
%define WM_CLOSE                    0x0010
%define WM_ERASEBKGND               0x0014
%define WM_SETCURSOR                0x0020
%define WM_GETMINMAXINFO            0x0024
%define WM_SETFONT                  0x0030
%define WM_KEYDOWN                  0x0100
%define WM_CHAR                     0x0102
%define WM_TIMER                    0x0113
%define WM_CTLCOLOREDIT             0x0133
%define WM_MOUSEMOVE                0x0200
%define WM_LBUTTONDOWN              0x0201
%define WM_LBUTTONDBLCLK            0x0203
%define WM_MBUTTONDOWN              0x0207
%define WM_MOUSELEAVE               0x02A3
%define WM_APP_NAVIGATE             0x8001

; --- Edit control messages ---
%define EM_SETSEL                   0x00B1
%define EM_SETCUEBANNER             0x1501

; --- Window long indices ---
%define GWLP_WNDPROC                -4

; --- Cursors / Icons / ShowWindow / MessageBox ---
%define IDC_ARROW                   32512
%define IDC_HAND                    32649
%define SW_SHOW                     5
%define SW_SHOWNORMAL               1
%define SWP_NOZORDER                0x0004
%define SWP_NOACTIVATE              0x0010
%define CW_USEDEFAULT               0x80000000
%define MB_OK                       0x00000000
%define MB_YESNO                    0x00000004
%define MB_ICONINFORMATION          0x00000040
%define MB_ICONERROR                0x00000010
%define IDYES                       6

; --- Virtual keys ---
%define VK_TAB                      0x09
%define VK_RETURN                   0x0D
%define VK_SHIFT                    0x10
%define VK_CONTROL                  0x11
%define VK_MENU                     0x12
%define VK_ESCAPE                   0x1B
%define VK_LEFT                     0x25
%define VK_RIGHT                    0x27
%define VK_A                        0x41
%define VK_L                        0x4C
%define VK_R                        0x52
%define VK_T                        0x54
%define VK_W                        0x57
%define VK_F5                       0x74

; --- GDI constants ---
%define TRANSPARENT                 1
%define PS_SOLID                    0
%define FW_NORMAL                   400
%define DEFAULT_CHARSET             1
%define CLEARTYPE_QUALITY           5
%define DT_LEFT                     0x00000000
%define DT_VCENTER                  0x00000004
%define DT_SINGLELINE               0x00000020
%define DT_END_ELLIPSIS             0x00008000
%define DT_NOPREFIX                 0x00000800
%define TME_LEAVE                   0x00000002
%define CSIDL_LOCAL_APPDATA         0x001C

; --- Layout metrics (strictly Tab Strip + Refresh + Search Bar) ---
%define TAB_BAR_HEIGHT              36
%define TOOL_BAR_HEIGHT             42
%define HEADER_HEIGHT               (TAB_BAR_HEIGHT + TOOL_BAR_HEIGHT)
%define BACK_BTN_X                  6
%define BACK_BTN_Y                  (TAB_BAR_HEIGHT + 6)
%define BACK_BTN_W                  30
%define BACK_BTN_H                  30
%define FWD_BTN_X                   38
%define FWD_BTN_Y                   (TAB_BAR_HEIGHT + 6)
%define FWD_BTN_W                   30
%define FWD_BTN_H                   30
%define REFRESH_BTN_X               70
%define REFRESH_BTN_Y               (TAB_BAR_HEIGHT + 6)
%define REFRESH_BTN_W               30
%define REFRESH_BTN_H               30
%define ADDR_FRAME_X                106
%define ADDR_FRAME_Y                (TAB_BAR_HEIGHT + 6)
%define ADDR_FRAME_H                30
%define ADDR_RIGHT_PAD              8
%define TAB_LEFT_PAD                6
%define TAB_TOP_PAD                 5
%define TAB_MAX_W                   210
%define TAB_MIN_W                   72
%define NEW_TAB_BTN_W               26

; --- Tab limits & memory tuning ---
%define MAX_TABS                    16
%define MAX_URL_CHARS               1024
%define MAX_TITLE_CHARS             128
%define MEMORY_TIMER_ID             1
%define MEMORY_TIMER_MS             15000
%define SUSPEND_AFTER_MS            45000

; --- Tab struct layout (fixed static array, zero heap fragmentation) ---
; Offsets inside each TAB entry (size = 2368 bytes, 8-byte aligned)
%define TAB_ACTIVE_FLAG             0       ; dd (0 = unused slot, 1 = open tab)
%define TAB_IS_START                4       ; dd (1 = showing local start page)
%define TAB_IS_LOADING              8       ; dd (1 = navigating)
%define TAB_IS_SUSPENDED            12      ; dd (1 = TrySuspend succeeded)
%define TAB_IS_CREATING             16      ; dd (1 = awaiting controller callback)
%define TAB_PAD0                    20      ; dd
%define TAB_CONTROLLER              24      ; dq ICoreWebView2Controller*
%define TAB_CORE                    32      ; dq ICoreWebView2*
%define TAB_LAST_ACTIVE_MS          40      ; dq GetTickCount64()
%define TAB_RECT_LEFT               48      ; dd
%define TAB_RECT_TOP                52      ; dd
%define TAB_RECT_RIGHT              56      ; dd
%define TAB_RECT_BOTTOM             60      ; dd
%define TAB_CLOSE_LEFT              64      ; dd
%define TAB_CLOSE_TOP               68      ; dd
%define TAB_CLOSE_RIGHT             72      ; dd
%define TAB_CLOSE_BOTTOM            76      ; dd
%define TAB_TITLE_W                 80      ; dw[128] = 256 bytes
%define TAB_URL_W                   336     ; dw[1024] = 2048 bytes
%define TAB_CAN_GO_BACK             2384    ; dd (0 or 1)
%define TAB_CAN_GO_FORWARD          2388    ; dd (0 or 1)
%define TAB_STRUCT_SIZE             2400    ; multiple of 16

; --- Colors (Win32 COLORREF = 0x00BBGGRR) ---
%define CLR_TAB_STRIP               0x00F0ECE8  ; #E8ECF0
%define CLR_TAB_HOVER               0x00E9E3DE  ; #DEE3E9
%define CLR_TOOLBAR                 0x00FFFFFF  ; #FFFFFF
%define CLR_ADDR_BG                 0x00FCFAF8  ; #F8FAFC
%define CLR_REFRESH_HOVER           0x00F9F5F1  ; #F1F5F9
%define CLR_CLOSE_HOVER             0x00F0E8E2  ; #E2E8F0
%define CLR_BORDER                  0x00E1D5CB  ; #CBD5E1
%define CLR_TEXT_PRIMARY            0x002A170F  ; #0F172A
%define CLR_TEXT_MUTED              0x00695547  ; #475569
%define CLR_ACCENT_BLUE             0x00D84E1D  ; #1D4ED8

; ============================================================================
; Verified WebView2 COM vtable byte offsets (from WebView2.h 1.0.4402.50)
; ============================================================================
; IUnknown
%define VT_QueryInterface                   0x00
%define VT_AddRef                           0x08
%define VT_Release                          0x10

; ICoreWebView2Environment
%define VT_Env_CreateController             0x18

; ICoreWebView2Controller
%define VT_Ctrl_put_IsVisible               0x20
%define VT_Ctrl_put_Bounds                  0x30
%define VT_Ctrl_NotifyParentPosChanged      0xB8
%define VT_Ctrl_Close                       0xC0
%define VT_Ctrl_get_CoreWebView2            0xC8

; ICoreWebView2
%define VT_WV_get_Settings                  0x18
%define VT_WV_get_Source                    0x20
%define VT_WV_Navigate                      0x28
%define VT_WV_NavigateToString              0x30
%define VT_WV_add_NavigationStarting        0x38
%define VT_WV_add_SourceChanged             0x58
%define VT_WV_add_NavigationCompleted       0x78
%define VT_WV_Reload                        0xF8
%define VT_WV_get_CanGoBack                 0x130
%define VT_WV_get_CanGoForward              0x138
%define VT_WV_GoBack                        0x140
%define VT_WV_GoForward                     0x148
%define VT_WV_Stop                          0x158
%define VT_WV_add_NewWindowRequested        0x160
%define VT_WV_add_DocumentTitleChanged      0x170
%define VT_WV_get_DocumentTitle             0x180

; ICoreWebView2_3 (extends ICoreWebView2)
%define VT_WV3_TrySuspend                   0x220
%define VT_WV3_Resume                       0x228

; ICoreWebView2Settings
%define VT_Set_put_IsStatusBarEnabled       0x50
%define VT_Set_put_AreDevToolsEnabled       0x60
%define VT_Set_put_AreDefaultContextMenus   0x70

; ICoreWebView2NewWindowRequestedEventArgs
%define VT_NW_get_Uri                       0x18
%define VT_NW_put_Handled                   0x30

; Helper macro: call a COM method on object pointer in register %1
; Caller must already have 32-byte shadow space and RSP 16-byte aligned.
%macro COM_CALL 2
    mov rax, [%1]
    call qword [rax + %2]
%endmacro

%endif ; WIN64_INC
