@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul 2>&1
title llm.asm SM86 prebuild - merge GGUF into bootable ISO

rem ==============================================================
rem  llm.asm SM86 prebuild  --  pure CMD merge (no Python, no PowerShell)
rem
rem  Fixed to Qwen4-35B-A3B-UD-IQ4_XS (the two official shards):
rem    shard 1 = Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf  20516282464 bytes
rem    shard 2 = Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf  11520258240 bytes
rem
rem  Usage:  merge.bat dist\base.iso shard1.gguf shard2.gguf [out.iso]
rem
rem  ISO layout written (identical to upstream qwen35/pack_iso.sh):
rem    [0 .. 104 MiB)        base.iso
rem    [104 MiB .. +4096)    ASMLGGUF superblock  (merge\superblock-iq4xs.bin)
rem    [109056000 ..)        shard 1
rem    [20625342464 ..)      shard 2 (PLE table), 4000-byte zero pad in between
rem    tail                  3904-byte zero pad -> 32145604608 bytes
rem ==============================================================

set "BASE_PAD=3817472"
set "GGUF_SZ=20516282464"
set "PLE_PAD=4000"
set "PLE_SZ=11520258240"
set "TAIL_PAD=3904"
set "FINAL_SZ=32145604608"

set "SB=%~dp0superblock-iq4xs.bin"

if "%~3"=="" goto :usage
set "BASE=%~1"
set "SH1=%~2"
set "SH2=%~3"
if "%~4"=="" (set "OUT=llm-asm-x64-sm86.iso") else (set "OUT=%~4")

echo ============================================================
echo  llm.asm SM86 prebuild - merge
echo ============================================================
if not exist "%SB%" goto :err_sb
for %%F in ("%BASE%") do set "BASE_SZ=%%~zF"
for %%F in ("%SH1%")  do set "SH1_SZ=%%~zF"
for %%F in ("%SH2%")  do set "SH2_SZ=%%~zF"

if not defined BASE_SZ goto :err_base
if not defined SH1_SZ  goto :err_sh1
if not defined SH2_SZ  goto :err_sh2

echo  base.iso : !BASE_SZ! bytes
echo  shard 1  : !SH1_SZ! bytes
echo  shard 2  : !SH2_SZ! bytes
echo  output   : %OUT%

if not "!SH1_SZ!"=="!GGUF_SZ!" goto :err_size1
if not "!SH2_SZ!"=="!PLE_SZ!"  goto :err_size2

rem ---- zero pads (fsutil creates a real zero-filled file, works as normal user)
set "PAD=%TEMP%\llmasm_merge_pads"
if exist "%PAD%" rd /s /q "%PAD%"
mkdir "%PAD%" 2>nul
fsutil file createnew "%PAD%\pad_base.bin" %BASE_PAD% >nul || goto :err_fsutil
fsutil file createnew "%PAD%\pad_ple.bin"  %PLE_PAD%  >nul || goto :err_fsutil
fsutil file createnew "%PAD%\pad_tail.bin" %TAIL_PAD% >nul || goto :err_fsutil

if exist "%OUT%" del /f /q "%OUT%"
echo.
echo  Copying ... (about 30 GiB, this takes a few minutes)
echo.
copy /y /b "%BASE%"+"%PAD%\pad_base.bin"+"%SB%"+"%SH1%"+"%PAD%\pad_ple.bin"+"%SH2%"+"%PAD%\pad_tail.bin" "%OUT%" >nul
if errorlevel 1 goto :err_copy

for %%F in ("%OUT%") do set "OUT_SZ=%%~zF"
echo.
if not "!OUT_SZ!"=="!FINAL_SZ!" goto :err_final
echo  [OK] %OUT%  !OUT_SZ! bytes
echo.
echo  Checksum (optional, ~1 min):
echo      certutil -hashfile "%OUT%" SHA256
echo.
echo  Next: write it to a USB stick / SSD with Rufus (DD mode) or:
echo      dd if="%OUT%" of=\\.\PhysicalDriveN bs=4M status=progress
echo.
rd /s /q "%PAD%" 2>nul
exit /b 0

:usage
echo.
echo  Usage: merge.bat ^<base.iso^> ^<shard1.gguf^> ^<shard2.gguf^> [out.iso]
echo.
echo    base.iso  dist\base.iso from this project (105234432 bytes)
echo    shard1    Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
echo    shard2    Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf
echo    out.iso   target path (default: llm-asm-x64-sm86.iso)
echo.
echo  This .bat only handles UD-IQ4_XS. For any other quant / pair of
echo  shards use merge.ps1 (built into Windows, also needs no Python).
echo.
exit /b 2

:err_sb
echo [FAIL] superblock-iq4xs.bin not found next to merge.bat.
exit /b 3
:err_base
echo [FAIL] base.iso not found: %BASE%
exit /b 3
:err_sh1
echo [FAIL] shard 1 not found: %SH1%
exit /b 3
:err_sh2
echo [FAIL] shard 2 not found: %SH2%
exit /b 3
:err_size1
echo [FAIL] shard 1 size is !SH1_SZ!, expected !GGUF_SZ!
echo        You downloaded a different quant (or a partial file).
echo        Use merge.ps1 for other quantization levels.
exit /b 4
:err_size2
echo [FAIL] shard 2 size is !SH2_SZ!, expected !PLE_SZ!
echo        The PLE shard is shared by every quant in this repo - redownload it.
exit /b 4
:err_fsutil
echo [FAIL] fsutil could not create the zero pads (is %%TEMP%% on a writable NTFS volume?)
exit /b 5
:err_copy
echo [FAIL] copy /b failed. Is the target volume NTFS/exFAT and has ~30 GiB free?
exit /b 6
:err_final
echo [FAIL] output is !OUT_SZ! bytes, expected !FINAL_SZ!
exit /b 7