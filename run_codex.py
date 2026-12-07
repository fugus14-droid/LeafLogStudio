"""Start the bundled Flutter web app and its existing model."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import os
import socket
import subprocess
import sys
import time
from urllib.error import URLError
from urllib.request import Request, urlopen
from uuid import uuid4
import venv
import webbrowser


ROOT = Path(__file__).resolve().parent
REQUIREMENTS = ROOT / "requirements_server.txt"
DEMO_PHOTOS = {
    "strawberry_healthy.jpg": "Strawberry",
    "strawberry_leaf_scorch.jpg": "Strawberry",
    "citrus_hlb.jpg": "Orange",
    "soybean_healthy.jpg": "Soybean",
}


def get_python(use_current_environment):
    if use_current_environment:
        return Path(sys.executable)
    if sys.version_info[:2] != (3, 12) or sys.maxsize < 2**32:
        raise RuntimeError("64비트 Python 3.12로 실행해 주세요. Windows 명령은 py -3.12 run_codex.py 입니다.")

    environment = ROOT / ".venv_plant312"
    python = environment / ("Scripts/python.exe" if sys.platform == "win32" else "bin/python")
    installed = environment / "requirements.sha256"
    if not python.is_file():
        installed.unlink(missing_ok=True)
        print("앱 전용 Python 환경을 준비합니다.", flush=True)
        venv.EnvironmentBuilder(with_pip=True).create(environment)

    digest = sha256(REQUIREMENTS.read_bytes()).hexdigest()
    if not installed.is_file() or installed.read_text(encoding="ascii") != digest:
        print("처음 실행에 필요한 패키지를 설치합니다.", flush=True)
        subprocess.run([str(python), "-m", "pip", "install", "-r", str(REQUIREMENTS)],
                       cwd=ROOT, check=True)
        installed.write_text(digest, encoding="ascii")
    return python


def available_port():
    for port in range(8765, 8776):
        try:
            with socket.socket() as connection:
                connection.bind(("0.0.0.0", port))
            return port
        except OSError:
            continue
    raise RuntimeError("앱을 열 포트가 비어 있지 않습니다. 실행 중인 앱 창을 닫고 다시 실행해 주세요.")


def lan_address():
    try:
        probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        probe.connect(("192.168.123.106", 80))
        address = probe.getsockname()[0]
        probe.close()
        return address
    except OSError:
        host = socket.gethostname()
        for address in socket.gethostbyname_ex(host)[2]:
            if not address.startswith("127.") and not address.startswith("169.254."):
                return address
    return "127.0.0.1"


def wait_for_app(server, url):
    deadline = time.monotonic() + 60
    while time.monotonic() < deadline and server.poll() is None:
        try:
            with urlopen(url + "/api/status", timeout=2) as response:
                return json.load(response)
        except URLError:
            time.sleep(0.3)
    raise RuntimeError("앱 서버를 시작하지 못했습니다. 터미널의 오류 메시지를 확인해 주세요.")


def smoke_check(url):
    with urlopen(url + "/", timeout=5) as response:
        if b"flutter_bootstrap.js" not in response.read():
            raise RuntimeError("빌드된 Flutter 화면을 열지 못했습니다.")
    for name, crop in DEMO_PHOTOS.items():
        path = ROOT / "demo" / name
        boundary = uuid4().hex
        fields = (
            f'--{boundary}\r\nContent-Disposition: form-data; name="crop"\r\n\r\n{crop}\r\n'
            f'--{boundary}\r\nContent-Disposition: form-data; name="photo"; filename="{name}"\r\n'
            'Content-Type: image/jpeg\r\n\r\n'
        ).encode("ascii")
        data = fields + path.read_bytes() + f"\r\n--{boundary}--\r\n".encode("ascii")
        request = Request(url + "/api/predict", data=data, headers={
            "Content-Type": f"multipart/form-data; boundary={boundary}",
        })
        with urlopen(request, timeout=90) as response:
            model_result = json.load(response)
        if model_result.get("source") != "live_model" or not model_result["original"]["candidates"]:
            raise RuntimeError(f"실제 모델의 사진 분석 결과를 확인하지 못했습니다. {name}")
        original = model_result["original"]["candidates"][0]
        guarded = model_result["guarded"]
        guide = model_result["guide"]
        if guarded["status"] == "shown":
            if not guide or guide["label"] != guarded["first"]["label"]:
                raise RuntimeError(f"첫 후보와 연결된 안내를 확인해 주세요. {name}")
            if guide["kind"] == "disease" and not all(
                guide.get(key) for key in ("symptoms", "causes", "management", "prevention", "sources")
            ):
                raise RuntimeError(f"병해 안내 항목을 확인해 주세요. {name}")
        elif guide is not None:
            raise RuntimeError(f"판정 보류 결과에 첫 후보 안내가 포함돼 있어요. {name}")
        shown = guarded["first"]["name"] if guarded["first"] else "판정 보류"
        print(f"{name}  원본 첫 후보 {original['name']} ({original['score']:.1%})  화면 표시 {shown}",
              flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Check live predictions and their guidance using the included photos.")
    parser.add_argument("--no-browser", action="store_true", help="Print the local address without opening a browser.")
    parser.add_argument("--current-env", action="store_true", help="Use the Python environment already set up.")
    args = parser.parse_args()

    for required in ("pubspec.yaml", "web_preview/index.html", "web_preview/main.dart.js",
                     "plant_upgrade/disease_guides.json", "results/D_class_weight.keras", "results/leaf_detector.pt"):
        if not (ROOT / required).is_file():
            raise RuntimeError(f"필요한 파일이 빠져 있습니다. ZIP을 전부 풀고 다시 실행해 주세요. {required}")

    python = get_python(args.current_env)
    port = available_port()
    lan = lan_address()
    url = f"http://127.0.0.1:{port}"
    server_environment = os.environ.copy()
    server_environment["LEAF_DEV_ALLOW_HTTP"] = "1"
    command = [str(python), "-u", "-m", "uvicorn", "plant_upgrade.api:app",
               "--host", "0.0.0.0", "--port", str(port)]
    with subprocess.Popen(command, cwd=ROOT, env=server_environment) as server:
        try:
            status = wait_for_app(server, url)
            if not status.get("model_ready") or "Strawberry" not in status.get("crops", {}):
                raise RuntimeError("저장된 모델과 딸기 클래스 설정을 확인해 주세요.")
            print(f"PC 앱 주소  {url}", flush=True)
            if lan != "127.0.0.1":
                print(f"휴대폰 앱 주소  http://{lan}:{port}", flush=True)
            if args.check:
                smoke_check(url)
                print("예시 사진 4장 업로드와 모델 결과·안내 연결 확인 완료", flush=True)
                return 0
            if not args.no_browser:
                webbrowser.open(url)
            return server.wait()
        except KeyboardInterrupt:
            return 0
        finally:
            if server.poll() is None:
                server.terminate()
                try:
                    server.wait(timeout=8)
                except subprocess.TimeoutExpired:
                    server.kill()


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, OSError, subprocess.CalledProcessError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
