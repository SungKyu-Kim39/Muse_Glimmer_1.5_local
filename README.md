# Muse Glimmer 1.5 & Qwen4-35B-A3B 폐쇄망 로컬 구동 킷 (Ned 연동)

완전 폐쇄망 **Windows 10 (64-bit) + RTX PRO 2000 Blackwell (16GB) + RAM 64GB + SSD 1.5TB** 환경에서 **`Muse Glimmer 1.5 (30B Dense)`**와 **`Qwen4-35B-A3B (35B MoE)`**를 **필요할 때 하나씩 단독 실행(On-Demand)**하고, OpenCode 기반 코딩 에이전트 하네스인 [**Ned (`AgentHarness`)**](https://github.com/SungKyu-Kim39/AgentHarness)에 OpenAI 호환 API로 연결하기 위한 자동화 스크립트·설정·런처 모음입니다.

---

## 1. 구성 요약 (단독 전환 운용)

두 모델은 **동시에 띄우지 않습니다.** 각 실행 스크립트(`start_glimmer15.bat`, `start_qwen4.bat`)가 먼저 **`stop_llm.bat`**을 자동 호출해 포트 `8080`/`8082`의 기존 `llama-server.exe`를 종료하고 VRAM을 완전히 비운 뒤 새 모델을 올립니다.

| 모델 / 서비스 | 실행 스크립트 | 포트 | `--alias` (= Ned `modelID`) | 배치 방식 | 용도 |
| :--- | :--- | :---: | :--- | :--- | :--- |
| **Muse Glimmer 1.5** (`UD-Q4_K_XL`, 15.69GB) | `launch\start_glimmer15.bat` | `8080` | `muse-glimmer-1.5` | 47레이어 GPU + 5레이어 RAM, `mmproj` CPU(`--no-mmproj-offload`) | 고난도 버그·설계·정확도 최우선 |
| **Qwen4-35B-A3B** (`UD-Q4_K_XL`, ~35.6GB) | `launch\start_qwen4.bat` | `8082` | `qwen4-35b-a3b` | `--moe-cache-fit` + Engram RAM/SSD(`mmap`) + 내장 MTP + GPU `mmproj` | 빠른 일상 코딩·UI 캡처 분석·긴 컨텍스트 |
| *(선택)* **OpenViking 임베딩** (`bge-m3` Q8_0) | `launch\start_embed_cpu.bat` | `8081` | `bge-m3` | **CPU 전용 (`-ngl 0`, VRAM 0MB)** | Ned 지식 검색/스킬 색인 |

> **왜 포트를 `8080` / `8082`로 나눴나요?**  
> Ned 설정에 두 프로바이더를 한 번만 등록해 두면, 서버를 바꿔 띄웠을 때 Ned에서 모델 선택을 깜빡해도 잘못된 모델 ID나 옵션이 섞이지 않고 명확한 연결 오류로 바로 확인할 수 있습니다. `8081` CPU 임베딩 서버는 `stop_llm.bat` 기본 정리 대상에서 제외되어 LLM 전환 중에도 계속 유지됩니다.

---

## 2. 디렉터리 구조

```text
Muse_Glimmer_1.5_local/
├── config/
│   ├── agent-config.ned.json               # Ned 설정 (OpenViking 로컬 CPU 임베딩 8081 포함)
│   └── agent-config.ned.no-openviking.json # Ned 설정 (OpenViking 미사용 최소 구성)
├── launch/
│   ├── stop_llm.bat                        # 포트 8080/8082의 llama-server.exe만 안전 종료
│   ├── start_glimmer15.bat                 # Muse Glimmer 1.5 실행 (자동 기존 LLM 종료)
│   ├── start_qwen4.bat                     # Qwen4-35B-A3B 실행 (자동 기존 LLM 종료)
│   └── start_embed_cpu.bat                 # (선택) bge-m3 CPU 임베딩 서버 (포트 8081)
├── scripts/
│   ├── download_bundle.ps1                 # 온라인 PC용 일괄 다운로드 + 분할 압축 + SHA-256 생성
│   ├── unpack_verify.ps1                   # 폐쇄망 PC용 해시 검증 + 압축 해제 + GPU/ECC 진단
│   └── test_openai_api.ps1                 # 오프라인 API 자가 점검 (모델ID/텍스트/이미지/도구호출)
└── README.md
```

---

## 3. 사전 준비 체크 (온라인 PC → 폐쇄망 PC)

### Step 1. 온라인 PC에서 반입 패키지 다운로드

PowerShell에서 저장소 루트로 이동 후 실행합니다.

```powershell
# 기본: llama.cpp 최신 b* (CUDA 13.5 + cudart 13.5 + Vulkan) + vc_redist
#       + Muse Glimmer 1.5 (UD-Q4_K_XL + mmproj-Q8_0) + Qwen4-35B-A3B (UD-Q4_K_XL + mmproj-BF16)
powershell -ExecutionPolicy Bypass -File .\scripts\download_bundle.ps1 -OutDir .\transfer
```

자주 쓰는 옵션 예시:
```powershell
# OpenViking CPU 임베딩(bge-m3) + Muse Glimmer 1.5 100% GPU 비교용 Q3 함께 받기
powershell -ExecutionPolicy Bypass -File .\scripts\download_bundle.ps1 `
  -OutDir .\transfer -IncludeEmbed -IncludeGlimmerQ3

# Qwen4를 고품질 5-bit(UD-Q5_K_XL, ~43.2GB)로 받기
powershell -ExecutionPolicy Bypass -File .\scripts\download_bundle.ps1 `
  -OutDir .\transfer -Qwen4Quant UD-Q5_K_XL

# 망간자료전송 단일 파일 제한(예: 4GB)이 있는 경우 3,800MB 무압축 분할 압축 (7-Zip 필요)
powershell -ExecutionPolicy Bypass -File .\scripts\download_bundle.ps1 `
  -OutDir .\transfer -IncludeEmbed -SplitSizeMB 3800
```

> **⚠️ CUDA 13.2 환경 핵심 주의**: `download_bundle.ps1`는 `llama-b*-bin-win-cuda-13.5-x64.zip`과 함께 **`cudart-llama-bin-win-cuda-13.5-x64.zip`**을 반드시 같이 받습니다. 두 ZIP을 같은 폴더(`runtime\cuda\`)에 풀어야 CUDA 13.2(드라이버 R595) 환경에서 별도 CUDA Toolkit 설치 없이 바로 동작합니다.

---

### Step 2. 폐쇄망 Windows 10 PC에서 검증·설치·GPU 점검

반입한 이 저장소 폴더와 `transfer\` 폴더를 폐쇄망 PC에 둔 뒤 실행합니다.

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\unpack_verify.ps1 -TransferDir .\transfer
```

수행 내용:
1. `SHA256SUMS.txt` 기준 전체 파일 무결성 검증 (오류 시 즉시 중단)
2. 분할 압축(`split_bundle\local_llm_bundle.7z.001`)이 있으면 자동 해제
3. CUDA 13.5 + cudart 13.5 DLL → `runtime\cuda\`, Vulkan 백업 → `runtime\vulkan\` 해제
4. 모델 파일 → `models\glimmer15\`, `models\qwen4\`, `models\embed\` 배치
5. `nvidia-smi` 진단 (드라이버 ≥ 580 확인, ECC 활성화 여부, 사용 중 VRAM 경고)

**모니터 케이블(iGPU) 팁**:
* `unpack_verify.ps1` 출력에서 `Used VRAM`이 500 MiB 이상이면 **모니터 케이블을 메인보드(내장그래픽)로 옮기세요.** RTX PRO 2000 Blackwell의 VRAM을 약 1~1.5 GB 추가 확보해 Muse Glimmer 1.5의 GPU 레이어 적재 수를 늘릴 수 있습니다.
* 만약 `MSVCP140.dll` 등 실행 오류가 나면 `transfer\runtime\vc_redist.x64.exe`를 설치하세요.

---

## 4. 모델 단독 실행 및 Ned 연동

### Step 3. 필요한 모델 실행 (한 번에 하나만)

```bat
:: [모드 A] Muse Glimmer 1.5 고품질 (포트 8080, 기존 8080/8082 LLM 자동 종료)
launch\start_glimmer15.bat

:: [모드 B] Qwen4-35B-A3B 고속 에이전트 (포트 8082, 기존 8080/8082 LLM 자동 종료)
launch\start_qwen4.bat

:: [선택] OpenViking CPU 전용 임베딩 서버 (포트 8081, VRAM 0MB)
launch\start_embed_cpu.bat

:: LLM 서버만 수동 종료 (8081 임베딩은 유지)
launch\stop_llm.bat
```

자주 쓰는 런처 환경변수 / 인자 오버라이드:
```bat
:: Muse Glimmer 1.5의 GPU 레이어(-ngl) 수 미세 튜닝 (기본 47, OOM 시 44~46, 여유 시 48~49)
set NGL=46 && launch\start_glimmer15.bat

:: Muse Glimmer 1.5 Q3(100% GPU 적재)로 실행
launch\start_glimmer15.bat q3

:: Qwen4를 Q5로 실행하거나 서브에이전트용 슬롯(-np 2) 활성화
set SLOTS=2 && launch\start_qwen4.bat q5

:: CUDA 드라이버 이슈 시 Vulkan 백업 백엔드로 실행
launch\start_glimmer15.bat q4 vulkan
launch\start_qwen4.bat q4 vulkan
```

---

### Step 4. 오프라인 API 자가 점검 (Ned 연결 전 1회 권장)

새 PowerShell 창에서 현재 띄워 둔 서버에 대해 모델 ID·텍스트(`reasoning_effort`)·이미지 인식(인라인 16×16 빨간 PNG)·Tool Calling(`--jinja`)을 자동 점검합니다.

```powershell
# Muse Glimmer 1.5 실행 중일 때
powershell -ExecutionPolicy Bypass -File .\scripts\test_openai_api.ps1 -Target glimmer

# Qwen4-35B-A3B 실행 중일 때
powershell -ExecutionPolicy Bypass -File .\scripts\test_openai_api.ps1 -Target qwen4

# (선택) CPU 임베딩 서버 실행 중일 때
powershell -ExecutionPolicy Bypass -File .\scripts\test_openai_api.ps1 -Target embed
```

---

### Step 5. Ned (`AgentHarness`)에 설정 적용

1. 아래 둘 중 하나를 선택합니다.
   * **OpenViking 로컬 CPU 임베딩 사용**: [`config/agent-config.ned.json`](config/agent-config.ned.json)
   * **OpenViking 미사용 (최소 구성)**: [`config/agent-config.ned.no-openviking.json`](config/agent-config.ned.no-openviking.json)
   * *(사내 임베딩 서버가 이미 있다면 `openViking.embedding`의 `baseUrl`, `apiKey`, `id`, `dimension`만 사내 값으로 바꾸면 됩니다.)*
2. 이미 설치된 Ned라면 트레이 메뉴 **`Ned → 설정 JSON 가져와 적용 (자동 재시작)`**으로 위 JSON을 가져옵니다. (설치 폴더의 JSON만 수정하면 저장된 암호화 설정에 반영되지 않습니다.)
3. 실행 중인 로컬 서버에 맞춰 Ned에서 모델과 추론 강도(`variant`)를 선택해 사용합니다.
   * `로컬 Muse Glimmer 1.5 (고품질)` (`127.0.0.1:8080/v1`) — `low / medium / high / xhigh`
   * `로컬 Qwen4 35B-A3B (고속 MoE)` (`127.0.0.1:8082/v1`) — `off / low / high / xhigh`

#### Ned 연동 시 이미 반영된 핵심 사항
* `modelID` ↔ `llama-server --alias` 정확히 일치 (불일치 시 Ned `model-gateway`가 `403` 반환)
* `capabilities.input: ["text", "image"]` 활성화 (이미지 첨부 코딩 에이전트 지원)
* `limit.output: 16384` (기본 `4096`보다 상향하여 Thinking 토큰 출력 후 도구 호출 잘림 방지)
* `timeout: false`, `headerTimeout: false`, `chunkTimeout: false` (장시간 추론/프리필 끊김 방지)
* `compaction.disableQwenThinking: true` — `qwen4-35b-a3b`만 세션 압축 시 자동으로 Thinking 비활성화(`/qwen/i` 매칭), `muse-glimmer-1.5`는 제외되어 잘못된 `none` 레벨 전달 방지
* `openViking.memory.enabled: false` — 단일 GPU 추론 중 백그라운드 기억 추출 경합 방지 (필요 시 나중에 켜서 테스트 가능)

---

## 5. 트러블슈팅 체크리스트

| 증상 | 원인 및 해결 |
| :--- | :--- |
| **Glimmer 1.5 실행 시 OOM / 느려짐** | `nvidia-smi`로 VRAM 확인 → 모니터를 iGPU로 이동하고, `set NGL=44`부터 1씩 올리며 `Free VRAM`이 300~500 MiB 남는 최대값을 찾으세요. |
| **Ned 첫 대화 `HTTP 403`** | Ned에 선택된 모델(`local-glimmer` / `local-qwen4`)과 현재 띄워진 서버가 다릅니다. 해당 `.bat`이 떠 있는지와 `--alias`를 확인하세요. |
| **Ned 첫 대화 `HTTP 400`** | `%APPDATA%\Ned\model-gateway-status.json`의 `httpError`와 `llama-server` 콘솔 로그를 확인하세요. (`reasoning_effort`와 `chat_template_kwargs` 동시 전송 관련 이슈 확인 포함) |
| **CUDA 런타임/드라이버 오류** | `runtime\cuda\` 폴더에 `cudart-llama-bin-win-cuda-13.5-x64.zip` DLL들이 함께 풀려 있는지 확인하거나, `vulkan` 인자로 백업 런타임을 실행하세요. |
| **이미지 입력이 무시됨/실패** | `scripts\test_openai_api.ps1`로 `--mmproj` 로드 여부를 확인하세요. `llama.cpp`는 반드시 **`b13526` 이상** (PR `#35153` 포함)이어야 합니다. |
| **긴 컨텍스트에서 Qwen4 VRAM 부족** | `set CTX=32768 && launch\start_qwen4.bat`으로 컨텍스트를 낮추거나, `--no-mmproj-offload`를 추가해 비전 인코더를 CPU로 내리세요. |
