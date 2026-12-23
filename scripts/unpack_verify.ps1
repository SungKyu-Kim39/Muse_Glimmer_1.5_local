<#
.SYNOPSIS
  폐쇄망 Windows 10 PC에서 반입 패키지 무결성 검증, 압축 해제, 배치 및 GPU 진단을 수행합니다.

.DESCRIPTION
  1. split_bundle\local_llm_bundle.7z.001 분할 압축이 있는 경우 7-Zip으로 병합/해제
  2. SHA256SUMS.txt 기준 전체 파일 SHA-256 검증 (불일치 시 즉시 중단)
  3. llama-*-bin-win-cuda-13.5-x64.zip + cudart-llama-bin-win-cuda-13.5-x64.zip -> runtime\cuda\
  4. llama-*-bin-win-vulkan-x64.zip -> runtime\vulkan\
  5. 모델 파일 -> models\glimmer15\, models\qwen4\, models\embed\
  6. nvidia-smi 진단 (드라이버 >= 580, ECC 여부, 총/사용중/여유 VRAM, iGPU 분리 안내)
#>
[CmdletBinding()]
param(
    [string]$TransferDir = ".\transfer",
    [switch]$SkipHashCheck
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..")).Path
if (-not (Test-Path -LiteralPath $TransferDir)) {
    throw "반입 폴더를 찾을 수 없습니다: $TransferDir"
}
$TransferRoot = (Resolve-Path -LiteralPath $TransferDir).Path

Write-Host "=================================================================" -ForegroundColor Green
Write-Host " 폐쇄망 반입 패키지 검증 및 설치" -ForegroundColor Green
Write-Host " 저장소 루트: $RepoRoot"
Write-Host " 반입 폴더  : $TransferRoot"
Write-Host "=================================================================" -ForegroundColor Green

# 1. SHA-256 무결성 검증
$hashFile = Join-Path $TransferRoot "SHA256SUMS.txt"
if (-not $SkipHashCheck -and (Test-Path -LiteralPath $hashFile)) {
    Write-Host "`n[1/4] SHA-256 무결성 검증 중..." -ForegroundColor Yellow
    $lines = Get-Content -LiteralPath $hashFile -Encoding UTF8 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    $verified = 0
    $failed = 0
    foreach ($line in $lines) {
        if ($line -notmatch '^([0-9a-fA-F]{64})\s+\*?(.+)$') {
            continue
        }
        $expected = $Matches[1].ToLowerInvariant()
        $relPath = $Matches[2].Replace('/', '\')
        $fullPath = Join-Path $TransferRoot $relPath
        if (-not (Test-Path -LiteralPath $fullPath)) {
            Write-Host "  [누락] $relPath" -ForegroundColor Red
            $failed++
            continue
        }
        $actual = (Get-FileHash -LiteralPath $fullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne $expected) {
            Write-Host "  [불일치] $relPath" -ForegroundColor Red
            Write-Host "    기대값: $expected" -ForegroundColor DarkRed
            Write-Host "    실제값: $actual" -ForegroundColor DarkRed
            $failed++
        } else {
            Write-Host "  [OK] $relPath" -ForegroundColor DarkGray
            $verified++
        }
    }
    if ($failed -gt 0) {
        throw "무결성 검증 실패: ${failed}개 파일 오류 (정상: ${verified}개). 반입 파일을 다시 확인하세요."
    }
    Write-Host "  -> 전체 ${verified}개 파일 SHA-256 일치!" -ForegroundColor Green
} elseif ($SkipHashCheck) {
    Write-Host "`n[1/4] SHA-256 검증 건너뜀 (-SkipHashCheck)" -ForegroundColor Yellow
} else {
    Write-Host "`n[1/4] SHA256SUMS.txt 없음 - 검증을 건너뜁니다." -ForegroundColor Yellow
}

# 2. 분할 압축 파일이 있으면 해제
$splitFirst = Join-Path $TransferRoot "split_bundle\local_llm_bundle.7z.001"
if (Test-Path -LiteralPath $splitFirst) {
    Write-Host "`n[2/4] 분할 압축(.7z.001) 해제 중..." -ForegroundColor Yellow
    $sevenZip = Get-Command "7z.exe" -ErrorAction SilentlyContinue
    if ($null -eq $sevenZip -and (Test-Path "C:\Program Files\7-Zip\7z.exe")) {
        $sevenZip = Get-Item "C:\Program Files\7-Zip\7z.exe"
    }
    if ($null -eq $sevenZip) {
        throw "7z.exe를 찾을 수 없습니다. 7-Zip을 먼저 설치하세요."
    }
    $sevenZipExe = if ($sevenZip.PSObject.Properties.Name -contains "Source") { $sevenZip.Source } else { $sevenZip.FullName }
    & $sevenZipExe x -y "-o$TransferRoot" $splitFirst
    if ($LASTEXITCODE -ne 0) {
        throw "분할 압축 해제 실패 (종료 코드 $LASTEXITCODE)"
    }
} else {
    Write-Host "`n[2/4] 분할 압축 파일 없음 (직접 폴더 구조 사용)" -ForegroundColor DarkGray
}

# 3. 런타임 압축 해제 및 모델 배치
Write-Host "`n[3/4] llama.cpp 런타임 및 모델 배치 중..." -ForegroundColor Yellow
$rtSrc = Join-Path $TransferRoot "runtime"
$cudaDst = Join-Path $RepoRoot "runtime\cuda"
$vulkanDst = Join-Path $RepoRoot "runtime\vulkan"

New-Item -ItemType Directory -Path $cudaDst -Force | Out-Null
New-Item -ItemType Directory -Path $vulkanDst -Force | Out-Null

if (Test-Path -LiteralPath $rtSrc) {
    $cudaBinZip = Get-ChildItem -LiteralPath $rtSrc -Filter "llama-*-win-cuda-13.*-x64.zip" | Select-Object -First 1
    $cudartZip  = Get-ChildItem -LiteralPath $rtSrc -Filter "cudart-llama-bin-win-cuda-13.*-x64.zip" | Select-Object -First 1
    $vulkanZip  = Get-ChildItem -LiteralPath $rtSrc -Filter "llama-*-win-vulkan-x64.zip" | Select-Object -First 1

    if ($null -ne $cudaBinZip) {
        Write-Host "  -> CUDA 바이너리 해제: $($cudaBinZip.Name) -> $cudaDst"
        Expand-Archive -LiteralPath $cudaBinZip.FullName -DestinationPath $cudaDst -Force
    }
    if ($null -ne $cudartZip) {
        Write-Host "  -> CUDA 런타임 DLL 해제: $($cudartZip.Name) -> $cudaDst"
        Expand-Archive -LiteralPath $cudartZip.FullName -DestinationPath $cudaDst -Force
    } else {
        Write-Host "  [경고] cudart-llama-bin-win-cuda-13.*-x64.zip 누락! CUDA 13.2 환경에서는 이 DLL이 필수입니다." -ForegroundColor Red
    }
    if ($null -ne $vulkanZip) {
        Write-Host "  -> Vulkan 백업 바이너리 해제: $($vulkanZip.Name) -> $vulkanDst"
        Expand-Archive -LiteralPath $vulkanZip.FullName -DestinationPath $vulkanDst -Force
    }

    $vcRedist = Join-Path $rtSrc "vc_redist.x64.exe"
    if (Test-Path -LiteralPath $vcRedist) {
        Write-Host "  -> 참고: Visual C++ 런타임 오류 시 '$vcRedist'를 수동 실행해 설치하세요." -ForegroundColor DarkGray
    }
} else {
    Write-Host "  [경고] runtime 폴더를 찾지 못했습니다: $rtSrc" -ForegroundColor Yellow
}

# 모델 복사 (이미 대상 경로가 동일하지 않을 때만)
$modelsSrc = Join-Path $TransferRoot "models"
$modelsDst = Join-Path $RepoRoot "models"
if (Test-Path -LiteralPath $modelsSrc) {
    $srcResolved = (Resolve-Path -LiteralPath $modelsSrc).Path.TrimEnd('\')
    if (-not (Test-Path -LiteralPath $modelsDst)) {
        New-Item -ItemType Directory -Path $modelsDst -Force | Out-Null
    }
    $dstResolved = (Resolve-Path -LiteralPath $modelsDst).Path.TrimEnd('\')
    if ($srcResolved -ine $dstResolved) {
        $files = Get-ChildItem -LiteralPath $modelsSrc -File -Recurse
        foreach ($f in $files) {
            $rel = $f.FullName.Substring($srcResolved.Length).TrimStart('\')
            $target = Join-Path $dstResolved $rel
            $targetDir = Split-Path -Parent $target
            if (-not (Test-Path -LiteralPath $targetDir)) {
                New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
            }
            if ((Test-Path -LiteralPath $target) -and ((Get-Item -LiteralPath $target).Length -eq $f.Length)) {
                Write-Host "  -> 이미 배치됨 (크기 동일): models\$rel" -ForegroundColor DarkGray
            } else {
                Write-Host "  -> 모델 복사: models\$rel ($([math]::Round($f.Length / 1GB, 2)) GB)"
                Copy-Item -LiteralPath $f.FullName -Destination $target -Force
            }
        }
    } else {
        Write-Host "  -> models 폴더가 이미 저장소 내부 경로입니다." -ForegroundColor DarkGray
    }
}

# 4. GPU / 드라이버 / ECC 진단
Write-Host "`n[4/4] NVIDIA GPU / 드라이버 / ECC 진단..." -ForegroundColor Yellow
$nvidiaSmi = Get-Command "nvidia-smi.exe" -ErrorAction SilentlyContinue
if ($null -ne $nvidiaSmi) {
    $query = & $nvidiaSmi.Source --query-gpu=name,driver_version,memory.total,memory.used,memory.free,ecc.mode.current --format=csv,noheader,nounits
    foreach ($row in $query) {
        $parts = $row.Split(',') | ForEach-Object { $_.Trim() }
        if ($parts.Count -lt 6) {
            Write-Host "  $row"
            continue
        }
        $gpuName   = $parts[0]
        $drvVer    = $parts[1]
        $memTotal  = [int]$parts[2]
        $memUsed   = [int]$parts[3]
        $memFree   = [int]$parts[4]
        $eccMode   = $parts[5]

        Write-Host "  GPU      : $gpuName"
        Write-Host "  Driver   : $drvVer"
        Write-Host "  VRAM     : Total ${memTotal} MiB / Used ${memUsed} MiB / Free ${memFree} MiB"
        Write-Host "  ECC Mode : $eccMode"

        $drvMajor = 0
        if ($drvVer -match '^(\d+)') { $drvMajor = [int]$Matches[1] }
        if ($drvMajor -lt 580) {
            Write-Host "  [경고] CUDA 13.x 실행에는 드라이버 R580 이상(CUDA 13.2는 R595)이 필요합니다. Vulkan 백업을 사용하거나 드라이버를 업데이트하세요." -ForegroundColor Red
        } else {
            Write-Host "  [OK] CUDA 13.5 DLL 호환 드라이버 확인 (>= 580)." -ForegroundColor Green
        }

        if ($memUsed -gt 500) {
            Write-Host "  [팁] 현재 GPU VRAM이 ${memUsed} MiB 사용 중입니다. 모니터 케이블을 메인보드(iGPU)로 옮기면 약 1~1.5 GB를 추가 확보할 수 있습니다." -ForegroundColor Yellow
        }
        if ($eccMode -eq "Enabled" -and $memTotal -lt 15800) {
            Write-Host "  [팁] ECC가 활성화되어 사용 가능 VRAM이 ${memTotal} MiB입니다. Muse Glimmer 1.5 Q4 실행 시 NGL을 44~46부터 조정해 보세요." -ForegroundColor Yellow
        }
    }
} else {
    Write-Host "  [경고] nvidia-smi.exe를 찾을 수 없습니다." -ForegroundColor Yellow
}

Write-Host "`n=================================================================" -ForegroundColor Green
Write-Host " 검증 및 배치 완료!" -ForegroundColor Green
Write-Host " 다음 단계:"
Write-Host "   1) Muse Glimmer 1.5 실행: launch\start_glimmer15.bat"
Write-Host "   2) Qwen4-35B-A3B 실행   : launch\start_qwen4.bat"
Write-Host "   3) (선택) 임베딩 서버   : launch\start_embed_cpu.bat"
Write-Host "   4) 로컬 API 자가 점검   : scripts\test_openai_api.ps1 -Target glimmer"
Write-Host "=================================================================" -ForegroundColor Green
