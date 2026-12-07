# 잎살핌을 VS Code에서 검수하는 프롬프트

ZIP을 풀고 `pubspec.yaml`이 보이는 폴더를 연 다음 아래 문장을 Codex에 붙여 넣는다.

```text
인공지능개론 3조의 잎살핌 Flutter 웹 앱을 개발 전에 검수해줘.
AGENTS.md, README_KO.md, Ipsalpim_Product_Handoff.md, Ipsalpim_Functional_Spec.md를 읽고, Ipsalpim_Design_Prototype.html의 화면 흐름과 실제 Flutter 코드가 어디까지 연결됐는지 확인해줘.

1. 자료와 모델 확인. 기준은 Gradio 코랩 1UaCHmXNih7TPv2HPJVTldmSXxPjB7nEw, 개선 비교는 코랩 1UDrtanK4RICsUvuB93u0ak3mw-g_UrMg야. 같은 분할의 단축 비교 69.11%→71.76%와 원래 38클래스 실험 95.75%의 평가 조건을 확인해줘. 실제 앱이 어떤 .keras와 클래스 정보 파일을 고르는지 보고해줘.
2. 루트와 실행 상태. pubspec.yaml, lib, plant_upgrade, results, web_preview, run_codex.py를 확인해줘. Windows에서 py -3.12 run_codex.py --check를 실행하고 딸기 예제 두 장에 실제 응답이 오는지 봐줘. 작물 선택에는 현재 모델의 12종이 표시되는지 /api/status와 Flutter 코드를 확인해줘.
3. 계약 확인. Flutter가 보내는 multipart 사진·작물과 서버가 반환하는 original, guarded, localization의 키와 타입이 맞는지 봐줘. 정상 응답, 60% 미만, 작물 불일치, 탐지 실패, 잘못된 파일에서 화면이 어떻게 이어지는지 확인해줘. 업로드 오류나 다른 사진으로 바꿀 때도 다시 진단할 수 있어야 해.
4. 화면 검수. 첫 화면의 촬영 안내, 분석 영역과 원본 결과, 판정 보류 사유, 보류 뒤 사진을 고르는 버튼을 실제 화면과 프로토타입에서 각각 확인해줘. iPhone 카메라 직접 촬영은 실제 기기에서 확인할 항목으로 기록해줘. 포도·복숭아 등 다른 작물 사진을 확보한 경우 첫 후보와 보류 여부를 기록하고, 정답이 알려진 경우 맞힌 장수도 적어줘.
5. 재현 확인. Flutter SDK가 연결됐다면 flutter pub get, flutter analyze, flutter build web --release를 실행해줘. 새 build/web을 서버에서 띄우고 브라우저로 다시 확인해줘. SDK, Python, 모델 경로 또는 접속 주소 때문에 못 돌린 항목은 확인한 오류와 필요한 조건을 적어줘.

검수 결과는 항목별로 통과, 수정 필요, 환경 확인 대기로 작성해줘. 실제 명령과 출력 또는 화면에서 본 것을 근거로 써줘. 발견한 실행 문제는 우선순위를 정리해줘. 실제 화면을 수정할 때는 이 프로젝트에서 이어서 작업해줘.
```
