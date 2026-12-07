# 잎살핌 · LeafLogStudio

전남대 딸기 실습생이 잎의 병해 후보를 확인하고 같은 잎의 날짜별 사진과 메모를 비교하는 Flutter 웹 앱이다. FastAPI가 실제 D 모델을 실행한다.

- `LeafLogStudio.code-workspace`의 상대 폴더 `.`이 프로젝트 루트다. 여기에 `pubspec.yaml`, `lib/main.dart`, `plant_upgrade/api.py`가 있다. 압축 푼 경로나 폴더 이름이 달라져도 이 파일에서 시작한다.
- 기능 구현을 시작할 때 이 Codex 세션의 Figma MCP에서 기존 [최종 구현 지시문](https://www.figma.com/design/PO6rHHDh4HBxuY1q1LEpgG?node-id=2-778)과 해당 화면을 먼저 읽는다. 연결이 끊기면 복구한 후 계속한다. 실제 프레임과 Figma의 최신 정책·검수 기준을 코드와 대조한다.
- 현재 분류는 `results/D_class_weight.keras`와 같은 이름의 JSON, 잎 탐지는 `results/leaf_detector.pt`를 사용한다. 작물 12종의 30개 항목을 취급한다. 예시·기존 평가값은 실제 추론 응답과 분리한다.
- `lib`와 `plant_upgrade`에는 진단·도감·계정·일지 코드가 있다. 계정별 데이터는 SQLite에 보존한다. 새 개발 환경에서 확인할 때는 테스트 계정과 임시 데이터베이스를 사용한다. 기존 계정·잎 ID·관찰 회차를 보존한다.
- 실제 도감용 표본은 `assets/catalog/photos.json`에서 모델 라벨별 이미지 경로와 출처를 확인한다. 원래 발표·현장 비교용 사진은 `demo/photo_originals/`에 있다.
- Flutter와 서버 패키지가 이미 설치된 Python 환경을 사용한다. 해당 환경에서 `python -m unittest discover -s tests -v`, `python run_codex.py --current-env --check`로 점검하고 `python run_codex.py --current-env`로 앱을 연다. 화면을 수정하면 `flutter pub get`, `flutter analyze`, `flutter build web --release`를 실행한다.
- 로컬 서버는 `build/web/`의 새 Flutter 빌드를 우선 제공한다. 동봉된 `web_preview/`는 로그인·일지 업데이트 시점의 실행 화면이다. FR-01~47의 미완성 항목은 Figma를 읽어 구현하고 실제로 검수한 내용만 보고한다. 팀 시험 배포에는 HTTPS와 영속 저장소를 사용한다.
