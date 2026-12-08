---
title: 잎살핌 LeafLogStudio
emoji: 🌿
colorFrom: green
colorTo: yellow
sdk: docker
app_port: 7860
pinned: false
---

# 잎살핌 · LeafLogStudio

잎 사진 한 장으로 병해 후보를 확인하고, 같은 잎을 날짜별로 이어서 살펴보는 Flutter + FastAPI 웹 앱입니다. 확실하지 않으면 병명을 말하지 않습니다.

## 접속 주소

| 어디서 | 주소 |
|---|---|
| 앱을 실행한 PC | http://127.0.0.1:8765 |
| 휴대폰·다른 PC | 아래 "다른 기기에서 열기"로 만드는 임시 HTTPS 주소 |

상시 운영하는 공개 주소는 없습니다. 임시 주소는 켤 때마다 바뀌므로 팀원에게 직접 전달합니다.

## 주요 기능

- **촬영:** 사진을 찍거나 앨범에서 고르면 바로 진단합니다. 작물을 고르면 더 정확합니다.
- **내 작물:** 로그인 후 잎을 저장하고 날짜별 사진을 비교합니다. 정상이 아닌 잎은 3일 뒤 다시 보라고 알려줍니다.
- **도감:** 30개 항목의 증상 사진을 병해·정상과 작물로 골라 봅니다.

지원 작물은 12종입니다: 사과, 블루베리, 체리, 포도, 감귤, 복숭아, 피망, 감자, 라즈베리, 콩, 딸기, 토마토.

## 실행하기

Python 3.12 환경에 서버 패키지가 설치되어 있어야 합니다.

```powershell
python run_codex.py --current-env
```

접속 주소가 터미널에 표시되고 브라우저가 열립니다. 모델과 예시 사진 4장의 연결을 점검하려면 `--check`를 붙입니다.

```powershell
python run_codex.py --current-env --check
```

화면 코드(`lib/`)를 고쳤다면 웹 빌드를 새로 만듭니다. 서버는 `build/web/`이 있으면 이를 우선 제공합니다. **`build/web/`은 저장소에 없으므로, 새 화면을 보려면 받은 뒤 한 번 빌드해야 합니다.**

```powershell
flutter pub get
```

```powershell
flutter build web --release
```

## 다른 기기에서 열기

서버를 켠 상태에서 [cloudflared](https://github.com/cloudflare/cloudflared/releases)로 임시 HTTPS 주소를 만듭니다. 포트는 실행 중인 서버에 맞춥니다.

```powershell
cloudflared tunnel --url http://127.0.0.1:8765
```

- 출력되는 `https://....trycloudflare.com`이 접속 주소입니다.
- PC가 켜져 있고 절전 상태가 아닐 때만 열립니다.
- 주소를 아는 사람은 누구나 접속하고 가입할 수 있습니다. 공개된 곳에 올리지 마세요.
- `429` 오류는 요청 제한입니다. 시간을 두고 다시 시도합니다.

## 모델

- 분류: MobileNetV2 전이학습, 30개 항목 (`results/A_extra_field_data.keras`)
- 학습: PlantVillage 32,897장 + PlantDoc 학습 사진에서 만든 6,846장
- 잎 탐지: YOLO (`results/leaf_detector.pt`). 분류에는 사진 전체를 사용합니다.
- 판정 보류: 첫 후보 점수 80% 미만

| 시험 사진 | 정확도 |
|---|---|
| 단순한 배경 (PlantVillage 4,101장) | 97% |
| 밭 사진 (PlantDoc 182장), 작물 선택 | 75% |
| 밭 사진 (PlantDoc 182장), 작물 모름 | 50% |

## 한계

- 학습 사진 대부분이 단순한 배경입니다. 밭에서 찍은 사진은 틀릴 수 있습니다.
- 목록에 없는 작물이나 병해도 학습한 항목 중 하나로 답할 수 있습니다.
- 실습장 사진으로는 아직 검증하지 않았습니다.
- 비밀번호 찾기 기능이 없고, 계정과 일지는 서버를 실행한 PC에 저장합니다.

## 문서

- [발표 handoff](PRESENTATION_HANDOFF_KO.md): 시연 순서, 사진, 예상 질문
- [이전 안내](README_KO.md): 처음 배포본 기준이라 화면 이름과 모델 설명이 지금과 다릅니다
- [배포 안내](DEPLOY_KO.md)
