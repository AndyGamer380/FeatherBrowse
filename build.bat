@echo off
setlocal
cd /d "%~dp0"

echo [1/3] Assembling x86-64 modules with NASM...
nasm -f win64 main.asm -o main.obj || goto :err
nasm -f win64 ui.asm -o ui.obj || goto :err
nasm -f win64 tabs.asm -o tabs.obj || goto :err
nasm -f win64 com_objects.asm -o com_objects.obj || goto :err

echo [2/3] Compiling icon and DPI manifest with w64devkit windres...
windres resources.rc -O coff -o resources.res || goto :err

echo [3/3] Linking zero-CRT executable with w64devkit ld...
ld -m i386pep --subsystem windows -e main -s ^
  main.obj ui.obj tabs.obj com_objects.obj resources.res ^
  -o FeatherBrowseAsm.exe ^
  -lkernel32 -luser32 -lgdi32 -lole32 -lshell32 || goto :err

echo.
echo Built FeatherBrowseAsm.exe successfully!
echo Keep WebView2Loader.dll in the same folder when running it.
pause
exit /b 0

:err
echo.
echo Build failed. Make sure both nasm and w64devkit\bin are in your PATH.
pause
exit /b 1
