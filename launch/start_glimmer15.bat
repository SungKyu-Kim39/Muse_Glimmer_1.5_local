@echo off
setlocal EnableExtensions

rem Muse Glimmer 1.5 (30B Dense) launcher for Ned (AgentHarness)
rem Mutually exclusive GPU usage: automatically stops any existing LLM on 8080/8082.
rem Optional env overrides:
rem   BACKEND=cuda|vulkan        (default: cuda)
rem   GLIMMER_QUANT=q4|q3        (default: q4 -> UD-Q4_K_XL, q3 -> UD-Q3_K_XL)
rem   NGL=<number>               (default: 47 for q4 hybrid, 99 for q3 full GPU)
rem   CTX=<tokens>               (default: 32768)
rem   PORT=<port>                (default: 8080)
rem   API_KEY=<key>              (default: local-llama-key)
rem   MMPROJ=<path|none>         (default: auto-detect Q8_0 -> BF16 -> F16)

for %%I in ("%~dp0..") do set "ROOT=%%~fI"
cd /d "%ROOT%"

if "%BACKEND%"=="" set "BACKEND=cuda"
if "%GLIMMER_QUANT%"=="" set "GLIMMER_QUANT=q4"
if "%CTX%"=="" set "CTX=32768"
if "%PORT%"=="" set "PORT=8080"
if "%API_KEY%"=="" set "API_KEY=local-llama-key"

if /i "%~1"=="q3" set "GLIMMER_QUANT=q3"
if /i "%~1"=="q4" set "GLIMMER_QUANT=q4"
if /i "%~1"=="vulkan" set "BACKEND=vulkan"
if /i "%~2"=="vulkan" set "BACKEND=vulkan"

set "SERVER_EXE=%ROOT%\runtime\%BACKEND%\llama-server.exe"
if not exist "%SERVER_EXE%" (
  echo [ERROR] llama-server.exe not found: "%SERVER_EXE%"
  echo Run scripts\unpack_verify.ps1 first, or set BACKEND=vulkan if using Vulkan fallback.
  pause
  exit /b 1
)

if /i "%GLIMMER_QUANT%"=="q3" (
  set "MODEL_FILE=%ROOT%\models\glimmer15\Muse-Glimmer-1.5-30B-UD-Q3_K_XL.gguf"
  if "%NGL%"=="" set "NGL=99"
) else (
  set "MODEL_FILE=%ROOT%\models\glimmer15\Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf"
  if "%NGL%"=="" set "NGL=47"
)

if not exist "%MODEL_FILE%" (
  echo [ERROR] Model file not found: "%MODEL_FILE%"
  pause
  exit /b 1
)

set "MMPROJ_ARGS="
if /i "%MMPROJ%"=="none" (
  echo [INFO] Image input disabled ^(MMPROJ=none^).
) else if not "%MMPROJ%"=="" (
  if exist "%MMPROJ%" (
    set "MMPROJ_ARGS=--mmproj "%MMPROJ%" --no-mmproj-offload --image-max-tokens 4096"
  ) else (
    echo [WARN] Specified MMPROJ not found: "%MMPROJ%" - starting text-only.
  )
) else (
  if exist "%ROOT%\models\glimmer15\mmproj-Muse-Glimmer-1.5-30B-Q8_0.gguf" (
    set "MMPROJ_ARGS=--mmproj "%ROOT%\models\glimmer15\mmproj-Muse-Glimmer-1.5-30B-Q8_0.gguf" --no-mmproj-offload --image-max-tokens 4096"
  ) else if exist "%ROOT%\models\glimmer15\mmproj-Muse-Glimmer-1.5-30B-BF16.gguf" (
    set "MMPROJ_ARGS=--mmproj "%ROOT%\models\glimmer15\mmproj-Muse-Glimmer-1.5-30B-BF16.gguf" --no-mmproj-offload --image-max-tokens 4096"
  ) else if exist "%ROOT%\models\glimmer15\mmproj-Muse-Glimmer-1.5-30B-F16.gguf" (
    set "MMPROJ_ARGS=--mmproj "%ROOT%\models\glimmer15\mmproj-Muse-Glimmer-1.5-30B-F16.gguf" --no-mmproj-offload --image-max-tokens 4096"
  ) else (
    echo [WARN] No Muse Glimmer 1.5 mmproj found in models\glimmer15\ - starting text-only.
  )
)

echo ========================================================================
echo [Muse Glimmer 1.5] Backend=%BACKEND% Quant=%GLIMMER_QUANT% NGL=%NGL% CTX=%CTX% Port=%PORT%
echo [Muse Glimmer 1.5] Model=%MODEL_FILE%
echo [Muse Glimmer 1.5] Alias=muse-glimmer-1.5 ^(must match Ned config modelID^)
echo ========================================================================

call "%~dp0stop_llm.bat"

"%SERVER_EXE%" ^
  -m "%MODEL_FILE%" ^
  %MMPROJ_ARGS% ^
  --alias muse-glimmer-1.5 ^
  --api-key "%API_KEY%" ^
  -ngl %NGL% -fa on -np 1 ^
  -c %CTX% -ctk q8_0 -ctv q8_0 ^
  --jinja ^
  --temp 1.0 --top-p 0.95 --top-k 64 ^
  --host 127.0.0.1 --port %PORT%

set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
  echo [ERROR] llama-server exited with code %RC%.
  echo If out of VRAM, lower NGL ^(e.g. set NGL=44^) or move monitor cable to iGPU.
  echo If CUDA driver mismatch, retry with: set BACKEND=vulkan ^&^& "%~nx0"
  pause
)
exit /b %RC%
