import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:web/web.dart' as web;

Future<XFile?> capturePhoto(BuildContext context) => showDialog<XFile>(
      context: context,
      builder: (_) => const _CameraDialog(),
    );

class _CameraDialog extends StatefulWidget {
  const _CameraDialog();
  @override
  State<_CameraDialog> createState() => _CameraDialogState();
}

class _CameraDialogState extends State<_CameraDialog> {
  web.MediaStream? stream;
  web.HTMLVideoElement? video;
  bool ready = false;
  String? error;

  void stopCamera() {
    final active = stream;
    stream = null;
    if (active != null) {
      for (final track in active.getTracks().toDart) {
        track.stop();
      }
    }
    video?.srcObject = null;
  }

  @override
  void dispose() {
    stopCamera();
    super.dispose();
  }

  Future<void> openCamera(Object element) async {
    final player = element as web.HTMLVideoElement;
    video = player;
    player
      ..muted = true
      ..autoplay = true
      ..playsInline = true
      ..setAttribute('aria-label', '카메라 미리보기')
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.objectFit = 'contain'
      ..style.pointerEvents = 'none';
    try {
      if (!web.window.isSecureContext) {
        throw StateError('secure-context');
      }
      final acquired = await web.window.navigator.mediaDevices
          .getUserMedia(
            web.MediaStreamConstraints(
              audio: false.toJS,
              video: web.MediaTrackConstraints(facingMode: 'environment'.toJS),
            ),
          )
          .toDart;
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) {
        for (final track in acquired.getTracks().toDart) {
          track.stop();
        }
        return;
      }
      stream = acquired;
      player.srcObject = acquired;
      await player.play().toDart;
      if (mounted) setState(() => ready = true);
    } catch (_) {
      stopCamera();
      if (mounted) {
        setState(() => error = web.window.isSecureContext
            ? '카메라 연결과 브라우저의 카메라 권한을 확인해 주세요. 저장된 사진도 선택할 수 있어요.'
            : '이 주소에서는 카메라를 열 수 없어요. 저장된 사진을 선택하거나 HTTPS 주소로 접속해 주세요.');
      }
    }
  }

  void shoot() {
    final player = video;
    if (!ready || player == null || player.videoWidth == 0) return;
    try {
      final canvas = web.HTMLCanvasElement()
        ..width = player.videoWidth
        ..height = player.videoHeight;
      final painter = canvas.getContext('2d') as web.CanvasRenderingContext2D;
      painter.drawImage(player, 0, 0);
      final jpeg = canvas.toDataURL('image/jpeg', 0.90.toJS);
      final bytes = base64Decode(jpeg.substring(jpeg.indexOf(',') + 1));
      stopCamera();
      Navigator.of(context).pop(XFile('',
          bytes: bytes,
          length: bytes.length,
          name: 'leaf-photo.jpg',
          mimeType: 'image/jpeg'));
    } catch (_) {
      stopCamera();
      setState(() => error = '사진을 가져오지 못했어요. 카메라를 다시 열어 주세요.');
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('잎 사진 촬영'),
        scrollable: true,
        content: SizedBox(
          width: 408,
          child: error != null
              ? Text(error!)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AspectRatio(
                      aspectRatio: 4 / 3,
                      child: ColoredBox(
                        color: const Color(0xffeff4e7),
                        child: HtmlElementView.fromTagName(
                          tagName: 'video',
                          onElementCreated: (element) =>
                              unawaited(openCamera(element)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(ready
                        ? '잎 한 장이 화면에 크게 보일 때 찍어 주세요.'
                        : '카메라 권한을 허용해 주세요.'),
                  ],
                ),
        ),
        actions: [
          TextButton(
              onPressed: () {
                stopCamera();
                Navigator.pop(context);
              },
              child: const Text('닫기')),
          if (error == null)
            FilledButton(
                onPressed: ready ? shoot : null, child: const Text('촬영')),
        ],
      );
}
