@echo off
setlocal EnableExtensions

rem Stop only llama-server.exe instances listening on LLM ports (8080, 8082).
rem CPU-only embedding server on port 8081 is intentionally untouched.
rem Pass custom port(s) as arguments to override (e.g. stop_llm.bat 8081).

set "PORTS=%*"
if "%PORTS%"=="" set "PORTS=8080 8082"

powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ports = '%PORTS%'.Split(' ', [System.StringSplitOptions]::RemoveEmptyEntries) | ForEach-Object { [int]$_ };" ^
  "$pids = [System.Collections.Generic.HashSet[int]]::new();" ^
  "try {" ^
  "  foreach ($p in $ports) {" ^
  "    Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue | ForEach-Object { [void]$pids.Add([int]$_.OwningProcess) }" ^
  "  }" ^
  "} catch {" ^
  "  $lines = netstat -ano -p TCP 2>$null;" ^
  "  foreach ($line in $lines) {" ^
  "    if ($line -match 'LISTENING\s+(\d+)\s*$') {" ^
  "      $procId = [int]$Matches[1];" ^
  "      foreach ($p in $ports) {" ^
  "        if ($line -match (':' + $p + '\s+')) { [void]$pids.Add($procId) }" ^
  "      }" ^
  "    }" ^
  "  }" ^
  "}" ^
  "$stopped = 0;" ^
  "foreach ($procId in $pids) {" ^
  "  if ($procId -le 0) { continue }" ^
  "  $proc = Get-CimInstance Win32_Process -Filter ('ProcessId=' + $procId) -ErrorAction SilentlyContinue;" ^
  "  if ($null -ne $proc -and $proc.Name -ieq 'llama-server.exe') {" ^
  "    Write-Host ('[stop_llm] Stopping llama-server.exe (PID ' + $procId + ')...');" ^
  "    Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue;" ^
  "    $stopped++;" ^
  "  } elseif ($null -ne $proc) {" ^
  "    Write-Host ('[stop_llm] Port occupied by non-llama process: ' + $proc.Name + ' (PID ' + $procId + ') - skipped');" ^
  "  }" ^
  "}" ^
  "if ($stopped -gt 0) {" ^
  "  for ($i = 0; $i -lt 20; $i++) {" ^
  "    Start-Sleep -Milliseconds 500;" ^
  "    $still = $false;" ^
  "    foreach ($p in $ports) {" ^
  "      $c = Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue;" ^
  "      if ($c) { $still = $true }" ^
  "    }" ^
  "    if (-not $still) { break }" ^
  "  }" ^
  "  Write-Host ('[stop_llm] Stopped ' + $stopped + ' LLM server(s). VRAM released.');" ^
  "} else {" ^
  "  Write-Host ('[stop_llm] No running llama-server.exe found on port(s): ' + ($ports -join ', '));" ^
  "}"

if errorlevel 1 (
  echo [stop_llm] Warning: PowerShell cleanup exited with error %errorlevel%.
  exit /b %errorlevel%
)
exit /b 0
