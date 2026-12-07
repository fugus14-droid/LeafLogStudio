# 잎살핌을 휴대폰에서 같은 링크로 열기

## 지금은 기능 개발부터

기존 프로젝트를 VS Code에서 열어 평소처럼 `Start_App_Windows.cmd`로 실행합니다. 사용자가 설치한 Python 환경과 학습 모델을 그대로 사용합니다. 아래 단계는 외부에 공개할 때 진행합니다.

이전 ZIP을 이미 풀었다면 프로젝트의 설치 목록(requirements_server.txt) 끝에 scipy>=1.13,<2 한 줄을 추가하고 기존 실행 파일을 다시 여세요. 잎 위치를 찾을 때 쓰는 패키지를 설치합니다.

## 공개할 때 한 번

1. 이 추가 파일들을 기존 프로젝트에서 `pubspec.yaml`이 보이는 위치에 풀어 둡니다. `Dockerfile`, `.dockerignore`, `.gcloudignore`가 같은 위치에 있어야 합니다.
2. VS Code 터미널에서 아래 명령으로 **마지막으로 수정한 화면**을 빌드합니다. 생성된 `build/web`을 서버가 가장 먼저 읽습니다.

```powershell
flutter pub get
flutter analyze
flutter build web --release --no-web-resources-cdn
```

3. Google Cloud CLI에서 로그인하고 결제가 연결된 배포 프로젝트를 준비합니다. 아래 PowerShell에서 `YOUR_PROJECT_ID`를 **본인 프로젝트 ID**로 바꿉니다. 배포를 실행하면 공개 서비스와 빌드 이미지가 생성되며 사용량에 따라 요금이 발생할 수 있습니다.

```powershell
gcloud auth login
$projectId = "YOUR_PROJECT_ID"
gcloud run deploy ipsalpim --project $projectId --source . --region asia-northeast3 --ingress all --allow-unauthenticated --cpu 2 --memory 4Gi --concurrency 2 --min 0 --max 2 --timeout 180
```

최초 배포는 Cloud Run·Cloud Build·Artifact Registry API와 소스 배포 권한이 필요합니다. CLI에서 요구하는 API와 저장소 생성을 확인합니다. 학교 계정에서 빌드나 공개 권한 오류가 나오면 해당 프로젝트 관리자에게 오류에 표시된 권한을 요청합니다. 위 자원 설정은 수업 시연용 초기값입니다. 인스턴스가 0개로 줄어든 뒤에는 첫 요청이 평소보다 오래 걸릴 수 있습니다. [Google Cloud 소스 배포](https://cloud.google.com/run/docs/deploying-source-code) · [Cloud Run 요금](https://cloud.google.com/run/pricing)

4. 배포 마지막에 출력된 **Service URL**을 복사합니다. 이후에 다시 찾을 때는 같은 PowerShell에서 실행합니다.

```powershell
gcloud run services describe ipsalpim --project $projectId --region asia-northeast3 --format="value(status.url)"
```

## 농장에서 확인하기

아이폰 Safari 또는 안드로이드 Chrome에서 그 HTTPS 주소를 엽니다. 와이파이와 LTE·5G에서 같은 주소를 사용합니다. 먼저 `demo/soybean_healthy.jpg`로 사진 선택 → 작물 ‘콩’ → 진단하기 → 결과 확인을 진행합니다. 이어서 와이파이를 끄고 같은 주소에서 사진을 한 번 더 올려 봅니다. 사진은 기존 앱에서 지원하는 JPG·PNG·WebP로 고릅니다.

서버는 배포 플랫폼이 전달하는 `PORT`(기본 8080)에서 `0.0.0.0`으로 요청을 받습니다. Flutter 화면과 `/api/predict`가 같은 도메인에서 제공되므로 폰마다 API 주소를 입력할 일이 없습니다. HTTPS 인증서는 Cloud Run에서 관리합니다. [Cloud Run 접속 주소](https://cloud.google.com/run/docs/triggering/https-request) · [컨테이너 실행 조건](https://cloud.google.com/run/docs/container-contract)


## 계정과 관찰 일지를 제공하는 경우

로컬 실습은 서버 사용자 홈의 SQLite 파일로 계정·사진·일지를 보관합니다. 서버 데이터 위치는 `LEAF_JOURNAL_DB`로 지정합니다. 서버를 중지한 상태에서 DB 파일을 백업하고, 복구한 서버에서 로그인과 사진 열기를 확인합니다.

Cloud Run의 기본 파일 시스템은 임시 저장소입니다. 계정 기능을 여러 인스턴스로 공개하기 전에는 관리형 데이터베이스와 비공개 사진 저장소로 옮기고 복구를 확인합니다. 단순히 컨테이너 안의 경로를 환경변수로 지정하면 재배포 때 기록이 사라질 수 있습니다. 이 버전은 Cloud Run에서 저장소 경로를 설정하지 않은 경우 일지 쓰기에 503 응답을 반환합니다. HTTPS 단일 출처에서 Flutter와 API를 같이 제공합니다.
