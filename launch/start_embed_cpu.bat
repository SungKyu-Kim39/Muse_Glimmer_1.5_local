@echo off
setlocal EnableExtensions

rem Optional CPU-only embedding server for Ned OpenViking (0 MB VRAM usage)
rem Runs on port 8081 independently from LLM ports (8080, 8082).

for %%I in ("%~dp0..") do set "ROOT=%%~fI"
cd /d "%ROOT%"

if "%PORT%"=="" set "PORT=8081"
if "%API_KEY%"=="" set "API_KEY=local-llama-key"

set "SERVER_EXE=%ROOT%\runtime\cuda\llama-server.exe"
if not exist "%SERVER_EXE%" set "SERVER_EXE=%ROOT%\runtime\vulkan\llama-server.exe"
if not exist "%SERVER_EXE%" (
  echo [ERROR] llama-server.exe not found in runtime\cuda\ or runtime\vulkan\.
  pause
  exit /b 1
)

set "MODEL_FILE=%ROOT%\models\embed\bge-m3-Q8_0.gguf"
if not exist "%MODEL_FILE%" (
  echo [ERROR] Embedding model not found: "%MODEL_FILE%"
  echo Run scripts\download_bundle.ps1 -IncludeEmbed on online PC to fetch bge-m3.
  pause
  exit /b 1
)

echo ========================================================================
echo [OpenViking Embed CPU] Model=%MODEL_FILE% Port=%PORT% ^(VRAM=0MB^)
echo [OpenViking Embed CPU] Alias=bge-m3
echo ========================================================================

call "%~dp0stop_llm.bat" %PORT%

"%SERVER_EXE%" ^
  -m "%MODEL_FILE%" ^
  --embedding --pooling cls ^
  --alias bge-m3 ^
  --api-key "%API_KEY%" ^
  -ngl 0 -c 8192 -b 2048 -ub 2048 ^
  --host 127.0.0.1 --port %PORT%

set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
  echo [ERROR] Embedding server exited with code %RC%.
  pause
)
exit /b %RC%
