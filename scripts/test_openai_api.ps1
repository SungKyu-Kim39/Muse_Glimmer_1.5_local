<#
.SYNOPSIS
  실행 중인 로컬 llama-server.exe의 OpenAI 호환 API를 오프라인으로 점검합니다.

.DESCRIPTION
  -Target glimmer (포트 8080, alias muse-glimmer-1.5)
  -Target qwen4   (포트 8082, alias qwen4-35b-a3b)
  -Target embed   (포트 8081, alias bge-m3, 차원 1024)

  glimmer / qwen4 테스트 항목 (외부 파일·인터넷 불필요):
    1. GET  /v1/models (modelID 일치 확인)
    2. POST /v1/chat/completions 텍스트 + reasoning_effort("low")
    3. POST /v1/chat/completions 인라인 base64 16x16 빨간 PNG 이미지 인식
    4. POST /v1/chat/completions OpenAI tools 함수 호출(--jinja 파싱)
#>
[CmdletBinding()]
param(
    [ValidateSet("glimmer", "qwen4", "embed")]
    [string]$Target = "glimmer",
    [int]$Port = 0,
    [string]$ApiKey = "local-llama-key"
)

$ErrorActionPreference = "Stop"

switch ($Target) {
    "glimmer" {
        if ($Port -eq 0) { $Port = 8080 }
        $ModelId = "muse-glimmer-1.5"
    }
    "qwen4" {
        if ($Port -eq 0) { $Port = 8082 }
        $ModelId = "qwen4-35b-a3b"
    }
    "embed" {
        if ($Port -eq 0) { $Port = 8081 }
        $ModelId = "bge-m3"
    }
}

$BaseUrl = "http://127.0.0.1:$Port/v1"
$Headers = @{
    "Authorization" = "Bearer $ApiKey"
    "Content-Type"  = "application/json; charset=utf-8"
}

function Send-JsonPost([string]$Url, [object]$Payload) {
    $json = $Payload | ConvertTo-Json -Depth 12 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    return Invoke-RestMethod -Uri $Url -Method Post -Headers $Headers -Body $bytes -TimeoutSec 180
}

Write-Host "=================================================================" -ForegroundColor Green
Write-Host " 로컬 OpenAI 호환 API 자가 점검 ($Target / $BaseUrl / $ModelId)" -ForegroundColor Green
Write-Host "=================================================================" -ForegroundColor Green

# 1. /v1/models
Write-Host "`n[1/4] GET /v1/models 확인..." -ForegroundColor Yellow
$modelsResp = Invoke-RestMethod -Uri "$BaseUrl/models" -Method Get -Headers @{ "Authorization" = "Bearer $ApiKey" } -TimeoutSec 30
$modelIds = @($modelsResp.data | ForEach-Object { $_.id })
Write-Host "  응답 모델 ID: $($modelIds -join ', ')"
if ($modelIds -notcontains $ModelId) {
    Write-Host "  [경고] 기대 모델 ID('$ModelId')가 목록에 없습니다! Ned 설정(modelID)과 --alias를 확인하세요." -ForegroundColor Red
} else {
    Write-Host "  [OK] 모델 ID 일치 ($ModelId)" -ForegroundColor Green
}

if ($Target -eq "embed") {
    Write-Host "`n[임베딩 테스트] POST /v1/embeddings (bge-m3, dim=1024)..." -ForegroundColor Yellow
    $embResp = Send-JsonPost -Url "$BaseUrl/embeddings" -Payload @{
        model = $ModelId
        input = "Ned offline OpenViking embedding test"
    }
    $vec = @($embResp.data[0].embedding)
    Write-Host "  반환 벡터 차원: $($vec.Count)"
    if ($vec.Count -eq 1024) {
        Write-Host "  [OK] OpenViking 설정(dimension: 1024)과 정확히 일치합니다!" -ForegroundColor Green
    } else {
        Write-Host "  [경고] 반환 차원($($vec.Count))이 1024가 아닙니다." -ForegroundColor Red
    }
    exit 0
}

# 2. 텍스트 + reasoning_effort
Write-Host "`n[2/4] 텍스트 추론 + reasoning_effort='low' 테스트..." -ForegroundColor Yellow
$textPayload = @{
    model            = $ModelId
    messages         = @(
        @{ role = "user"; content = "Reply with exact word: PONG" }
    )
    max_tokens       = 512
    temperature      = 1.0
    top_p            = 0.95
    reasoning_effort = "low"
    chat_template_kwargs = @{ reasoning_effort = "low" }
}
$textResp = Send-JsonPost -Url "$BaseUrl/chat/completions" -Payload $textPayload
$msg = $textResp.choices[0].message
$contentText = [string]$msg.content
Write-Host "  응답 내용: $($contentText.Trim())"
if ($null -ne $textResp.usage) {
    Write-Host "  토큰 사용: prompt=$($textResp.usage.prompt_tokens), completion=$($textResp.usage.completion_tokens)"
}
Write-Host "  [OK] 텍스트 API 정상 응답" -ForegroundColor Green

# 3. 멀티모달 이미지 (인라인 16x16 빨간 PNG, 외부 파일 불필요)
Write-Host "`n[3/4] 이미지 입력(16x16 빨간 PNG data URI) 테스트..." -ForegroundColor Yellow
$redPngBase64 = "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAFklEQVR42mP4z8BAEmIY1TCqYfhqAACQ+f8B8u7oVwAAAABJRU5ErkJggg=="
$imgPayload = @{
    model            = $ModelId
    messages         = @(
        @{
            role    = "user"
            content = @(
                @{ type = "text"; text = "What dominant solid color is this image? Answer in one word." },
                @{ type = "image_url"; image_url = @{ url = "data:image/png;base64,$redPngBase64" } }
            )
        }
    )
    max_tokens       = 512
    temperature      = 1.0
    top_p            = 0.95
    reasoning_effort = "low"
    chat_template_kwargs = @{ reasoning_effort = "low" }
}
try {
    $imgResp = Send-JsonPost -Url "$BaseUrl/chat/completions" -Payload $imgPayload
    $imgText = ([string]$imgResp.choices[0].message.content).Trim()
    Write-Host "  이미지 응답: $imgText"
    if ($imgText -match '(?i)red|빨강|빨간|적색') {
        Write-Host "  [OK] 이미지 멀티모달 인식 성공!" -ForegroundColor Green
    } else {
        Write-Host "  [확인 필요] 응답을 받았으나 'red' 키워드가 보이지 않습니다. mmproj 로드를 확인하세요." -ForegroundColor Yellow
    }
} catch {
    Write-Host "  [실패] 이미지 요청 오류: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "  서버 콘솔에서 --mmproj 로드 여부와 llama.cpp b13526+ 버전을 확인하세요." -ForegroundColor Yellow
}

# 4. OpenAI Tool Calling 테스트
Write-Host "`n[4/4] OpenAI Tool Calling(--jinja) 테스트..." -ForegroundColor Yellow
$toolPayload = @{
    model       = $ModelId
    messages    = @(
        @{ role = "user"; content = "Use the get_status tool for target 'ned'." }
    )
    tools       = @(
        @{
            type     = "function"
            function = @{
                name        = "get_status"
                description = "Return status for a local target."
                parameters  = @{
                    type       = "object"
                    properties = @{
                        target = @{ type = "string" }
                    }
                    required   = @("target")
                }
            }
        }
    )
    tool_choice = "auto"
    max_tokens  = 512
    temperature = 1.0
    top_p       = 0.95
    reasoning_effort = "low"
    chat_template_kwargs = @{ reasoning_effort = "low" }
}
try {
    $toolResp = Send-JsonPost -Url "$BaseUrl/chat/completions" -Payload $toolPayload
    $toolCalls = @($toolResp.choices[0].message.tool_calls)
    if ($toolCalls.Count -gt 0 -and $null -ne $toolCalls[0].function.name) {
        Write-Host "  호출된 도구: $($toolCalls[0].function.name) args=$($toolCalls[0].function.arguments)"
        Write-Host "  [OK] Tool Calling 파싱 성공!" -ForegroundColor Green
    } else {
        Write-Host "  [확인 필요] tool_calls가 비어 있습니다. --jinja 옵션 및 서버 로그를 확인하세요." -ForegroundColor Yellow
        Write-Host "  본문: $([string]$toolResp.choices[0].message.content)"
    }
} catch {
    Write-Host "  [실패] Tool Calling 오류: $($_.Exception.Message)" -ForegroundColor Red
}

Write-Host "`n점검 종료." -ForegroundColor Green
