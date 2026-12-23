@echo off
setlocal EnableExtensions

rem Qwen4-35B-A3B (35B MoE, 3B active) launcher for Ned (AgentHarness)
rem Mutually exclusive GPU usage: automatically stops any existing LLM on 8080/8082.
rem Optional env overrides:
rem   BACKEND=cuda|vulkan            (default: cuda)
rem   QWEN4_QUANT=UD-Q4_K_XL|UD-Q5_K_XL (default: UD-Q4_K_XL, auto-falls back if only one exists)
rem   CTX=<tokens>                   (default: 65536)
rem   SLOTS=<number>                 (default: 1, can test 2 for Ned subagents)
rem   PORT=<port>                    (default: 8082)
rem   API_KEY=<key>                  (default: local-llama-key)
rem   MMPROJ=<path|none>             (default: auto-detect mmproj-BF16.gguf -> mmproj-F16.gguf)

for %%I in ("%~dp0..") do set "ROOT=%%~fI"
cd /d "%ROOT%"

if "%BACKEND%"=="" set "BACKEND=cuda"
if "%QWEN4_QUANT%"=="" set "QWEN4_QUANT=UD-Q4_K_XL"
if "%CTX%"=="" set "CTX=65536"
if "%SLOTS%"=="" set "SLOTS=1"
if "%PORT%"=="" set "PORT=8082"
if "%API_KEY%"=="" set "API_KEY=local-llama-key"

if /i "%~1"=="q4" set "QWEN4_QUANT=UD-Q4_K_XL"
if /i "%~1"=="q5" set "QWEN4_QUANT=UD-Q5_K_XL"
if /i "%~1"=="vulkan" set "BACKEND=vulkan"
if /i "%~2"=="vulkan" set "BACKEND=vulkan"

set "SERVER_EXE=%ROOT%\runtime\%BACKEND%\llama-server.exe"
if not exist "%SERVER_EXE%" (
  echo [ERROR] llama-server.exe not found: "%SERVER_EXE%"
  echo Run scripts\unpack_verify.ps1 first, or set BACKEND=vulkan if using Vulkan fallback.
  pause
  exit /b 1
)

set "MODEL_FILE="
if exist "%ROOT%\models\qwen4\%QWEN4_QUANT%\" (
  for /f "delims=" %%F in ('dir /b /on "%ROOT%\models\qwen4\%QWEN4_QUANT%\*-00001-of-*.gguf" 2^>nul') do (
    if not defined MODEL_FILE set "MODEL_FILE=%ROOT%\models\qwen4\%QWEN4_QUANT%\%%F"
  )
)
if not defined MODEL_FILE (
  for /f "delims=" %%F in ('dir /b /s /on "%ROOT%\models\qwen4\*-00001-of-*.gguf" 2^>nul') do (
    if not defined MODEL_FILE set "MODEL_FILE=%%F"
  )
)
if not defined MODEL_FILE (
  echo [ERROR] No Qwen4-35B-A3B shard 00001 GGUF found under "%ROOT%\models\qwen4\"
  pause
  exit /b 1
)

set "MMPROJ_ARGS="
if /i "%MMPROJ%"=="none" (
  echo [INFO] Image input disabled ^(MMPROJ=none^).
) else if not "%MMPROJ%"=="" (
  if exist "%MMPROJ%" (
    set "MMPROJ_ARGS=--mmproj "%MMPROJ%""
  ) else (
    echo [WARN] Specified MMPROJ not found: "%MMPROJ%" - starting text-only.
  )
) else (
  if exist "%ROOT%\models\qwen4\mmproj-BF16.gguf" (
    set "MMPROJ_ARGS=--mmproj "%ROOT%\models\qwen4\mmproj-BF16.gguf""
  ) else if exist "%ROOT%\models\qwen4\mmproj-F16.gguf" (
    set "MMPROJ_ARGS=--mmproj "%ROOT%\models\qwen4\mmproj-F16.gguf""
  ) else (
    echo [WARN] No Qwen4 mmproj found in models\qwen4\ - starting text-only.
  )
)

echo ========================================================================
echo [Qwen4-35B-A3B] Backend=%BACKEND% Quant=%QWEN4_QUANT% CTX=%CTX% Slots=%SLOTS% Port=%PORT%
echo [Qwen4-35B-A3B] Model=%MODEL_FILE%
echo [Qwen4-35B-A3B] Alias=qwen4-35b-a3b ^(must match Ned config modelID^)
echo ========================================================================

call "%~dp0stop_llm.bat"

"%SERVER_EXE%" ^
  -m "%MODEL_FILE%" ^
  %MMPROJ_ARGS% ^
  --alias qwen4-35b-a3b ^
  --api-key "%API_KEY%" ^
  --moe-cache-fit ^
  --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU ^
  --spec-type draft-mtp --spec-draft-n-max 2 ^
  -fa on -np %SLOTS% -c %CTX% -ctk q8_0 -ctv q8_0 ^
  --jinja ^
  --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0 ^
  --host 127.0.0.1 --port %PORT%

set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
  echo [ERROR] llama-server exited with code %RC%.
  echo If VRAM is tight with GPU mmproj, try adding --no-mmproj-offload or lowering CTX.
  echo If CUDA driver mismatch, retry with: set BACKEND=vulkan ^&^& "%~nx0"
  pause
)
exit /b %RC%
