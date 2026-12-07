# 잎살핌 디자인 인계

## 먼저 열 화면

[기종별 화면과 화살표](https://www.figma.com/design/PO6rHHDh4HBxuY1q1LEpgG?node-id=24-2281) · [iPhone 13 mini 촬영 안내](https://www.figma.com/design/PO6rHHDh4HBxuY1q1LEpgG?node-id=19-64) · [분석에 사용한 잎과 결과](https://www.figma.com/design/PO6rHHDh4HBxuY1q1LEpgG?node-id=63-1934) · [토마토·딸기 사진 원본 9장](https://www.figma.com/design/PO6rHHDh4HBxuY1q1LEpgG?node-id=28-2281)

대표 검수 화면은 iPhone 13 mini·iPhone 15·Galaxy S25 Ultra의 세로 화면과 iPad 10세대의 가로 화면(1180 × 820)이다. 실제 앱은 사용 가능한 너비를 보고 좁은 화면에서 한 열, 넓은 화면에서 비교 사진을 두 열로 배치한다. 화면 회전·글자 확대·긴 병명에서도 사진과 날짜를 함께 확인한다. [기종별 화면 및 프로토타입](https://www.figma.com/design/PO6rHHDh4HBxuY1q1LEpgG?node-id=24-2281)

## VS Code에서 프로젝트 열기

`LeafLogStudio.zip`을 모두 풀고 `LeafLogStudio.code-workspace`를 연다. 같은 폴더에 `pubspec.yaml`, `lib`, `plant_upgrade`, `results`가 있다. 새 Codex 채팅에는 [시작 지시문](START_CODEX.md)을 붙여 넣는다.

## Windows 실행 환경

기존 Flutter SDK와 서버 패키지가 설치된 64비트 Python 3.12 환경을 사용한다. 앱 실행은 `python run_codex.py --current-env`, 네 장의 사진 점검은 `python run_codex.py --current-env --check`다. 소스를 바꾼 뒤 `flutter pub get`, `flutter analyze`, `flutter build web --release`를 실행하면 서버가 `build/web`를 우선 사용한다. 휴대폰의 Wi-Fi·모바일 데이터 시연은 외부에서 접속 가능한 HTTPS 주소에서 확인한다.

## Figma 연결

VS Code 내장 MCP 클라이언트를 쓸 경우 Windows에서 `Ctrl+Shift+P`를 눌러 `MCP: Open Workspace Folder Configuration`을 연다. 프로젝트에 포함한 `.vscode/mcp.json`에서 `figma` 위의 `Start`를 누른다. 브라우저에 계정 승인이 표시되면 이 Figma 파일을 편집하는 계정으로 승인한다. [VS Code 공식 연결 순서](https://developers.figma.com/docs/figma-mcp-server/remote-server-installation/#vs-code)

VS Code의 Codex 확장을 쓸 경우 신뢰한 프로젝트에서 Codex가 `.codex/config.toml`을 읽는다. 인증이 필요하면 Codex의 MCP 설정에서 Figma 로그인을 연다. Codex CLI를 사용하는 경우 터미널의 `codex mcp login figma`로도 승인할 수 있다. 계정 인증 정보는 이 압축 파일에 포함되지 않는다. [Codex MCP 설정](https://developers.openai.com/codex/mcp/)

연결 확인용으로 Codex에 다음 한 문장을 붙여 넣는다.

> https://www.figma.com/design/PO6rHHDh4HBxuY1q1LEpgG?node-id=19-64 를 열어 프레임 이름과 셔터 바로 위 두 문구를 읽어줘.

## 첫 구현 범위

[기능 아키텍처](https://www.figma.com/design/PO6rHHDh4HBxuY1q1LEpgG?node-id=38-2) · [화면 흐름도](https://www.figma.com/design/PO6rHHDh4HBxuY1q1LEpgG?node-id=38-79)

[기능·촬영·분류 정책](https://www.figma.com/design/PO6rHHDh4HBxuY1q1LEpgG?node-id=2-4) · [개발 순서와 검수표](https://www.figma.com/design/PO6rHHDh4HBxuY1q1LEpgG?node-id=62-1960) · [Codex 인계 지시문](https://www.figma.com/design/PO6rHHDh4HBxuY1q1LEpgG?node-id=2-778)

`AGENTS.md`, `Ipsalpim_Functional_Spec.md`, `Ipsalpim_Product_Handoff.md`부터 읽는다. 웹 카메라에서는 셔터 위에 “확인할 잎 한 장을 화면 가운데에 크게 담아 주세요.”와 “잎맥이 보이도록 초점을 맞춰 주세요.”를 둔다. 기본 카메라는 열기 직전에 같은 문구를 제공한다. 선명한 잎에 반점만 옅으면 그대로 진단하거나 한 장 더 찍을 수 있다. 촬영 도움은 사용자 선택이며 자동 선명도 측정은 아직 검증 전이다.

작물 모름은 작물 일치 검사만 건너뛴다. 서버 응답을 받는 동안 살핌이가 움직이고, 앱은 서버가 준 첫 후보·점수·추가 후보와 보류 사유를 표시한다. 서버 미응답은 사진과 작물을 보존해 재시도한다. 유효한 새 사진이 들어오면 기존 결과를 초기화한다. 모델 입력 규격과 휴대폰 화면 규격은 별도로 관리한다.

기존 시연 토마토 사진 2장과 딸기 사진 7장은 `demo/photo_originals/`에 함께 있다. 01·02는 토마토, 03~07은 딸기 정상·잎마름병, 08·09는 병해 정답이 미확인인 야외 딸기 사진이다. 앱에서 ‘사진 선택’을 누르고 원하는 원본을 업로드한다. 라벨과 출처는 같은 폴더의 `photo_sources.csv`에 있다. 이전 Gradio 시연에서 02번 토마토 사진을 딸기 잎마름병 81%로 분류했던 기록은 현재 앱의 새 추론값과 구분한다.
