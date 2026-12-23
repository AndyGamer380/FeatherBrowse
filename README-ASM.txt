FeatherBrowse (Pure x86-64 NASM Assembly for Windows 10)
=========================================================
Zero C or C++ code. Built directly with NASM (-f win64) and w64devkit.
Tuned for 2 GB RAM, 130 MB GPU, and Intel Pentium N3700 (1.6 GHz).

FILES INCLUDED
- win64.inc         Win32 constants, tab struct layout, verified WebView2 COM offsets
- main.asm          Entry point, DPI setup, WebView2Loader dynamic boot, WndProc
- ui.asm            Minimal Win32 GDI renderer (tabs, back, forward, refresh, search bar)
- tabs.asm          Tab management, DuckDuckGo Lite search router, 45s tab suspension
- com_objects.asm   Pure assembly COM vtables (EnvironmentOptions + WebView2 handlers)
- resources.rc      Embeds app.ico and Windows 10 DPI manifest (app.manifest)
- build.bat         One-click NASM + w64devkit assemble & link script
- WebView2Loader.dll  Official Microsoft x64 WebView2 loader (keep beside .exe)
- MicrosoftEdgeWebview2Setup.exe  Official installer (only if WebView2 is missing)

STEP 1: INSTALL TOOLS (ONCE)
1. Install NASM for Windows (x64): https://www.nasm.us/
2. Download w64devkit (x64): https://github.com/skeeto/w64devkit/releases
3. Extract w64devkit (e.g., C:\w64devkit) and run w64devkit.exe, OR add both
   C:\Program Files\NASM and C:\w64devkit\bin to your Windows PATH.

STEP 2: ASSEMBLE INTO ONE EXECUTABLE
Open a terminal (cmd or w64devkit shell) inside this extracted folder and run:

  build.bat

Or run these commands manually:

  nasm -f win64 main.asm -o main.obj
  nasm -f win64 ui.asm -o ui.obj
  nasm -f win64 tabs.asm -o tabs.obj
  nasm -f win64 com_objects.asm -o com_objects.obj
  windres resources.rc -O coff -o resources.res
  ld -m i386pep --subsystem windows -e main -s main.obj ui.obj tabs.obj com_objects.obj resources.res -o FeatherBrowseAsm.exe -lkernel32 -luser32 -lgdi32 -lole32 -lshell32

(Alternative linker line if you prefer gcc instead of calling ld directly:)
  gcc -mwindows -nostdlib -s -e main main.obj ui.obj tabs.obj com_objects.obj resources.res -o FeatherBrowseAsm.exe -lkernel32 -luser32 -lgdi32 -lole32 -lshell32

NOTE: Linking with -e main and no C runtime (zero CRT) produces a very small
executable (~15-25 KB). Keep WebView2Loader.dll in the same folder when launching
FeatherBrowseAsm.exe.

KEYBOARD SHORTCUTS
- Alt+Left: Back (previous URL)
- Alt+Right: Forward (next URL)
- Ctrl+T: New tab
- Ctrl+W: Close active tab
- Ctrl+R / F5: Refresh or stop
- Ctrl+L: Focus search bar
- Ctrl+Tab / Ctrl+Shift+Tab: Next / previous tab

LOW-RESOURCE TUNING
- GPU rendering, GPU compositing, WebGL, and 2D canvas acceleration disabled.
- Renderer process limit capped at 3 and V8 JS heap capped at 96 MB.
- Inactive background tabs suspended via ICoreWebView2_3::TrySuspend after 45 seconds.
- Disk cache 20 MB, media cache 10 MB, extensions/sync/sidebar/telemetry disabled.
- Non-URL search queries route to DuckDuckGo Lite for compact HTML results.
