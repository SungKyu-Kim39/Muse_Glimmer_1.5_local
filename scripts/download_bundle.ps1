<#
.SYNOPSIS
  온라인 Windows PC에서 Muse Glimmer 1.5 + Qwen4-35B-A3B + llama.cpp (CUDA 13.5 / Vulkan) 오프라인 반입 패키지를 다운로드합니다.

.DESCRIPTION
  - ggml-org/llama.cpp 최신 b* 프리릴리즈(CUDA 13.5 바이너리 + cudart 13.5 DLL + Vulkan 백업)
  - vc_redist.x64.exe (Visual C++ 2015-2022 재배포 가능 패키지)
  - unsloth/Muse-Glimmer-1.5-30B-GGUF (UD-Q4_K_XL + mmproj, 선택 시 UD-Q3_K_XL)
  - unsloth/Qwen4-35B-A3B-GGUF (UD-Q4_K_XL 또는 UD-Q5_K_XL 샤드 자동 탐색 + mmproj-BF16.gguf)
  - 선택 시 ggml-org/bge-m3-Q8_0-GGUF (OpenViking CPU 임베딩용)
  - 선택 시 망간자료전송용 무압축 분할 압축(-SplitSizeMB) + SHA256SUMS.txt 생성
#>
[CmdletBinding()]
param(
    [string]$OutDir = ".\transfer",
    [string]$LlamaTag = "latest",
    [ValidateSet("UD-Q4_K_XL", "UD-Q5_K_XL")]
    [string]$Qwen4Quant = "UD-Q4_K_XL",
    [ValidateSet("Q8_0", "BF16")]
    [string]$GlimmerMmproj = "Q8_0",
    [switch]$IncludeGlimmerQ3,
    [switch]$IncludeEmbed,
    [switch]$SkipGlimmer,
    [switch]$SkipQwen4,
    [int]$SplitSizeMB = 0
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Resolve-FullDir([string]$PathValue) {
    if (-not (Test-Path -LiteralPath $PathValue)) {
        New-Item -ItemType Directory -Path $PathValue -Force | Out-Null
    }
    return (Resolve-Path -LiteralPath $PathValue).Path
}

function Invoke-FileDownload([string]$Url, [string]$DestPath) {
    $parent = Split-Path -Parent $DestPath
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    Write-Host "[다운로드] $Url -> $DestPath" -ForegroundColor Cyan

    $curlCmd = Get-Command "curl.exe" -ErrorAction SilentlyContinue
    if ($null -ne $curlCmd) {
        & $curlCmd.Source -fL -C - --retry 5 --retry-delay 3 -o $DestPath $Url
        if ($LASTEXITCODE -ne 0) {
            throw "다운로드 실패 (curl 종료 코드 $LASTEXITCODE): $Url"
        }
        return
    }

    Invoke-WebRequest -Uri $Url -OutFile $DestPath -UseBasicParsing
}

function Invoke-HfDownload([string]$RepoId, [string]$RepoFile, [string]$DestPath) {
    $parent = Split-Path -Parent $DestPath
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }

    if (Test-Path -LiteralPath $DestPath) {
        $existingSize = (Get-Item -LiteralPath $DestPath).Length
        if ($existingSize -gt 0) {
            Write-Host "[건너뜀/이어받기 확인] 이미 존재: $DestPath ($([math]::Round($existingSize / 1MB, 1)) MB)" -ForegroundColor DarkGray
        }
    }

    $hfCmd = Get-Command "hf" -ErrorAction SilentlyContinue
    if ($null -eq $hfCmd) {
        $hfCmd = Get-Command "huggingface-cli" -ErrorAction SilentlyContinue
    }

    $url = "https://huggingface.co/$RepoId/resolve/main/$RepoFile"
    if ($null -ne $hfCmd -and -not (Test-Path -LiteralPath $DestPath)) {
        $leaf = Split-Path -Leaf $RepoFile
        if ($leaf -eq (Split-Path -Leaf $DestPath) -and ($RepoFile -eq $leaf)) {
            Write-Host "[HF CLI] $RepoId / $RepoFile" -ForegroundColor Cyan
            & $hfCmd.Source download $RepoId $RepoFile --local-dir $parent
            if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $DestPath)) {
                return
            }
            Write-Host "[경고] HF CLI 다운로드 실패, curl.exe 이어받기로 전환합니다." -ForegroundColor Yellow
        }
    }

    Invoke-FileDownload -Url $url -DestPath $DestPath
}

function Get-HfTreeFiles([string]$RepoId, [string]$SubPath) {
    $apiUrl = if ([string]::IsNullOrWhiteSpace($SubPath)) {
        "https://huggingface.co/api/models/$RepoId/tree/main"
    } else {
        "https://huggingface.co/api/models/$RepoId/tree/main/$SubPath"
    }
    $headers = @{ "User-Agent" = "MuseGlimmerLocalKit/1.0" }
    return Invoke-RestMethod -Uri $apiUrl -Headers $headers -Method Get
}

$OutRoot = Resolve-FullDir $OutDir
$DirRuntime = Resolve-FullDir (Join-Path $OutRoot "runtime")
$DirGlimmer = Resolve-FullDir (Join-Path $OutRoot "models\glimmer15")
$DirQwen4 = Resolve-FullDir (Join-Path $OutRoot "models\qwen4")
$DirEmbed = Resolve-FullDir (Join-Path $OutRoot "models\embed")

Write-Host "=================================================================" -ForegroundColor Green
Write-Host " Muse Glimmer 1.5 + Qwen4-35B-A3B 오프라인 반입 패키지 다운로더" -ForegroundColor Green
Write-Host " 저장 위치: $OutRoot"
Write-Host "=================================================================" -ForegroundColor Green

# 1. llama.cpp Windows x64 최신 b* 릴리즈 확인 및 다운로드
$ghHeaders = @{
    "User-Agent" = "MuseGlimmerLocalKit/1.0"
    "Accept"     = "application/vnd.github+json"
}

if ($LlamaTag -eq "latest") {
    Write-Host "`n[1/5] llama.cpp 최신 프리릴리즈(b*) 조회 중..." -ForegroundColor Yellow
    $releases = Invoke-RestMethod -Uri "https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=15" -Headers $ghHeaders -Method Get
    $selected = $releases | Where-Object { $_.tag_name -match '^b\d+$' } | Select-Object -First 1
    if ($null -eq $selected) {
        throw "ggml-org/llama.cpp에서 b* 릴리즈를 찾지 못했습니다."
    }
    $LlamaTag = $selected.tag_name
    $releaseObj = $selected
} else {
    Write-Host "`n[1/5] llama.cpp 릴리즈($LlamaTag) 조회 중..." -ForegroundColor Yellow
    $releaseObj = Invoke-RestMethod -Uri "https://api.github.com/repos/ggml-org/llama.cpp/releases/tags/$LlamaTag" -Headers $ghHeaders -Method Get
}

Write-Host "  -> 선택된 llama.cpp 태그: $LlamaTag" -ForegroundColor Green

$wantedAssetNames = @(
    "llama-$LlamaTag-bin-win-cuda-13.5-x64.zip",
    "cudart-llama-bin-win-cuda-13.5-x64.zip",
    "llama-$LlamaTag-bin-win-vulkan-x64.zip"
)

foreach ($assetName in $wantedAssetNames) {
    $asset = $releaseObj.assets | Where-Object { $_.name -eq $assetName } | Select-Object -First 1
    if ($null -eq $asset) {
        Write-Host "  [경고] 릴리즈 에셋 누락: $assetName (태그 버전의 CUDA 버전을 확인하세요.)" -ForegroundColor Yellow
        continue
    }
    $dest = Join-Path $DirRuntime $assetName
    Invoke-FileDownload -Url $asset.browser_download_url -DestPath $dest
}

# 2. Visual C++ 재배포 가능 패키지
Write-Host "`n[2/5] vc_redist.x64.exe 다운로드 중..." -ForegroundColor Yellow
Invoke-FileDownload -Url "https://aka.ms/vs/17/release/vc_redist.x64.exe" -DestPath (Join-Path $DirRuntime "vc_redist.x64.exe")

# 3. Muse Glimmer 1.5 (unsloth/Muse-Glimmer-1.5-30B-GGUF)
if (-not $SkipGlimmer) {
    Write-Host "`n[3/5] Muse Glimmer 1.5 다운로드 중..." -ForegroundColor Yellow
    $glimmerRepo = "unsloth/Muse-Glimmer-1.5-30B-GGUF"
    $glimmerFiles = @(
        "Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf",
        "mmproj-Muse-Glimmer-1.5-30B-$GlimmerMmproj.gguf"
    )
    if ($IncludeGlimmerQ3) {
        $glimmerFiles += "Muse-Glimmer-1.5-30B-UD-Q3_K_XL.gguf"
    }
    foreach ($f in $glimmerFiles) {
        Invoke-HfDownload -RepoId $glimmerRepo -RepoFile $f -DestPath (Join-Path $DirGlimmer $f)
    }
} else {
    Write-Host "`n[3/5] Muse Glimmer 1.5 건너뜀 (-SkipGlimmer)" -ForegroundColor DarkGray
}

# 4. Qwen4-35B-A3B (unsloth/Qwen4-35B-A3B-GGUF)
if (-not $SkipQwen4) {
    Write-Host "`n[4/5] Qwen4-35B-A3B ($Qwen4Quant) 샤드 목록 조회 및 다운로드 중..." -ForegroundColor Yellow
    $qwenRepo = "unsloth/Qwen4-35B-A3B-GGUF"
    $qwenSubDir = Resolve-FullDir (Join-Path $DirQwen4 $Qwen4Quant)

    $tree = Get-HfTreeFiles -RepoId $qwenRepo -SubPath $Qwen4Quant
    $ggufShards = $tree | Where-Object { $_.type -eq "file" -and $_.path -match '\.gguf$' } | Sort-Object path
    if ($null -eq $ggufShards -or $ggufShards.Count -eq 0) {
        throw "Hugging Face에서 $qwenRepo/$Qwen4Quant GGUF 파일을 찾지 못했습니다."
    }

    foreach ($shard in $ggufShards) {
        $leaf = Split-Path -Leaf $shard.path
        Invoke-HfDownload -RepoId $qwenRepo -RepoFile $shard.path -DestPath (Join-Path $qwenSubDir $leaf)
    }

    Invoke-HfDownload -RepoId $qwenRepo -RepoFile "mmproj-BF16.gguf" -DestPath (Join-Path $DirQwen4 "mmproj-BF16.gguf")
} else {
    Write-Host "`n[4/5] Qwen4-35B-A3B 건너뜀 (-SkipQwen4)" -ForegroundColor DarkGray
}

# 5. (선택) OpenViking CPU 임베딩용 bge-m3 Q8_0
if ($IncludeEmbed) {
    Write-Host "`n[5/5] OpenViking용 bge-m3 Q8_0 임베딩 모델 다운로드 중..." -ForegroundColor Yellow
    $embedDownloaded = $false
    try {
        $embedTree = Get-HfTreeFiles -RepoId "ggml-org/bge-m3-Q8_0-GGUF" -SubPath ""
        $embedFile = $embedTree | Where-Object { $_.type -eq "file" -and $_.path -match '\.gguf$' } | Select-Object -First 1
        if ($null -ne $embedFile) {
            Invoke-HfDownload -RepoId "ggml-org/bge-m3-Q8_0-GGUF" -RepoFile $embedFile.path -DestPath (Join-Path $DirEmbed "bge-m3-Q8_0.gguf")
            $embedDownloaded = $true
        }
    } catch {
        Write-Host "  [경고] ggml-org/bge-m3-Q8_0-GGUF 조회 실패: $($_.Exception.Message)" -ForegroundColor Yellow
    }

    if (-not $embedDownloaded) {
        Invoke-HfDownload -RepoId "gpustack/bge-m3-GGUF" -RepoFile "bge-m3-Q8_0.gguf" -DestPath (Join-Path $DirEmbed "bge-m3-Q8_0.gguf")
    }
} else {
    Write-Host "`n[5/5] 임베딩 모델(bge-m3) 건너뜀 (필요 시 -IncludeEmbed 지정)" -ForegroundColor DarkGray
}

# 선택적 분할 압축 (망간자료전송 시스템 용량 제한 대응)
if ($SplitSizeMB -gt 0) {
    Write-Host "`n[분할 압축] ${SplitSizeMB}MB 단위 무압축(-mx=0) 분할 아카이브 생성 중..." -ForegroundColor Yellow
    $sevenZip = Get-Command "7z.exe" -ErrorAction SilentlyContinue
    if ($null -eq $sevenZip -and (Test-Path "C:\Program Files\7-Zip\7z.exe")) {
        $sevenZip = Get-Item "C:\Program Files\7-Zip\7z.exe"
    }
    if ($null -eq $sevenZip) {
        throw "7z.exe를 찾을 수 없습니다. 7-Zip을 설치한 뒤 다시 실행하세요."
    }

    $splitDir = Resolve-FullDir (Join-Path $OutRoot "split_bundle")
    $archiveBase = Join-Path $splitDir "local_llm_bundle.7z"
    Get-ChildItem -LiteralPath $splitDir -Filter "local_llm_bundle.7z*" -ErrorAction SilentlyContinue | Remove-Item -Force

    $sevenZipExe = if ($sevenZip.PSObject.Properties.Name -contains "Source") { $sevenZip.Source } else { $sevenZip.FullName }
    Push-Location $OutRoot
    try {
        & $sevenZipExe a -t7z -mx=0 "-v${SplitSizeMB}m" $archiveBase "runtime" "models"
        if ($LASTEXITCODE -ne 0) {
            throw "7z 분할 압축 실패 (종료 코드 $LASTEXITCODE)"
        }
    } finally {
        Pop-Location
    }
}

# SHA256SUMS.txt 생성
Write-Host "`n[체크섬] SHA256SUMS.txt 생성 중..." -ForegroundColor Yellow
$hashTargets = Get-ChildItem -LiteralPath $OutRoot -File -Recurse |
    Where-Object { $_.Name -ne "SHA256SUMS.txt" } |
    Sort-Object FullName

$hashLines = New-Object System.Collections.Generic.List[string]
foreach ($item in $hashTargets) {
    Write-Host "  해시 계산: $($item.Name)" -ForegroundColor DarkGray
    $h = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    $rel = $item.FullName.Substring($OutRoot.Length).TrimStart('\', '/').Replace('\', '/')
    $hashLines.Add("$h  $rel")
}

$hashFile = Join-Path $OutRoot "SHA256SUMS.txt"
[System.IO.File]::WriteAllLines($hashFile, $hashLines, (New-Object System.Text.UTF8Encoding($false)))

$totalBytes = ($hashTargets | Measure-Object -Property Length -Sum).Sum
$totalGB = [math]::Round($totalBytes / 1GB, 2)

Write-Host "`n=================================================================" -ForegroundColor Green
Write-Host " 다운로드 및 해시 생성 완료!" -ForegroundColor Green
Write-Host " 총 파일 수: $($hashTargets.Count)개 / 총 용량: $totalGB GB"
Write-Host " 체크섬 파일: $hashFile"
Write-Host " 이 폴더 내용과 저장소 스크립트(config/, launch/, scripts/, README.md)를"
Write-Host " 폐쇄망 PC로 반입한 뒤 scripts\unpack_verify.ps1을 실행하세요."
Write-Host "=================================================================" -ForegroundColor Green
