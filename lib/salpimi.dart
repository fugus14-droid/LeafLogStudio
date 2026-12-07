// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// 잎살핌의 표식. 작은 크기에서도 잎맥과 뾰족한 끝이 보이도록 그린다.
class LeafMark extends StatelessWidget {
  const LeafMark({super.key, this.size = 30});
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: const _LeafMarkPainter());
}

class _LeafMarkPainter extends CustomPainter {
  const _LeafMarkPainter();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 32);
    final leaf = Path()
      ..moveTo(3.3, 23)
      ..cubicTo(1.7, 11, 10.5, 6.3, 27.8, 3.8)
      ..cubicTo(28, 19, 19, 27.8, 7.7, 25.7)
      ..close();
    canvas.drawPath(leaf, Paint()..color = const Color(0xff40583a));
    final vein = Path()
      ..moveTo(4, 28)
      ..quadraticBezierTo(10, 19, 22, 11)
      ..moveTo(12.4, 18.8)
      ..lineTo(12.7, 13.2)
      ..moveTo(16.2, 15.7)
      ..lineTo(21.3, 15.7);
    canvas.drawPath(
      vein,
      Paint()
        ..color = const Color(0xffe6f4c8)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.55,
    );
  }

  @override
  bool shouldRepaint(_LeafMarkPainter oldDelegate) => false;
}

/// 같은 캐릭터를 촬영 안내와 분석 대기 화면에서 함께 사용한다.
class Salpimi extends StatefulWidget {
  const Salpimi({super.key, this.size = 70, this.inspecting = false});
  final double size;
  final bool inspecting;

  @override
  State<Salpimi> createState() => _SalpimiState();
}

class _SalpimiState extends State<Salpimi> with SingleTickerProviderStateMixin {
  late final AnimationController motion = AnimationController(
    vsync: this,
    value: .5,
    duration: const Duration(milliseconds: 1600),
  );

  void syncMotion() {
    final animate = widget.inspecting &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (animate && !motion.isAnimating) {
      motion.repeat(reverse: true);
    } else if (!animate && motion.isAnimating) {
      motion.stop();
      motion.value = .5;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    syncMotion();
  }

  @override
  void didUpdateWidget(Salpimi oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.inspecting != oldWidget.inspecting) syncMotion();
  }

  @override
  void dispose() {
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        image: true,
        label: widget.inspecting ? '돋보기로 잎을 살피는 살핌이' : '돋보기를 든 살핌이',
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size(widget.size, widget.size),
            painter: _SalpimiPainter(motion),
          ),
        ),
      );
}

class _SalpimiPainter extends CustomPainter {
  _SalpimiPainter(this.motion) : super(repaint: motion);
  final Animation<double> motion;
  static const line = Color(0xff33492f);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 136, size.height / 136);
    final phase = 2 * Curves.easeInOutSine.transform(motion.value) - 1;
    final pen = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.75
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    Paint fill(Color c) => Paint()..color = c;
    canvas.drawOval(
      const Rect.fromLTWH(29, 112, 65, 5),
      fill(const Color(0x2250673a)),
    );
    // 발과 자유로운 팔.
    canvas.drawPath(
      Path()
        ..moveTo(47, 96)
        ..lineTo(44, 110)
        ..quadraticBezierTo(40, 112, 36, 111)
        ..moveTo(70, 98)
        ..lineTo(72, 109)
        ..quadraticBezierTo(76, 112, 80, 109),
      pen,
    );
    canvas.drawPath(
      Path()
        ..moveTo(27, 72)
        ..quadraticBezierTo(17, 77, 16, 83)
        ..quadraticBezierTo(14, 90, 19, 87)
        ..lineTo(22, 82),
      pen,
    );
    // 몸과 잎맥은 제자리에 둔다.
    final body = Path()
      ..moveTo(82, 16)
      ..cubicTo(81, 33, 94, 42, 97, 58)
      ..cubicTo(102, 80, 89, 97, 69, 101)
      ..cubicTo(49, 106, 29, 98, 24, 81)
      ..cubicTo(17, 61, 27, 45, 45, 36)
      ..cubicTo(60, 29, 69, 29, 82, 16)
      ..close();
    canvas.drawPath(body, fill(const Color(0xffc9e989)));
    canvas.drawPath(body, pen);
    final vein = Path()
      ..moveTo(43, 56)
      ..quadraticBezierTo(58, 40, 75, 30)
      ..moveTo(55.5, 44.5)
      ..lineTo(55.5, 38.8)
      ..moveTo(62.5, 40.2)
      ..lineTo(70, 39.7);
    canvas.drawPath(
      vein,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = const Color(0xff7e9e55)
        ..strokeWidth = 1.7
        ..strokeCap = StrokeCap.round,
    );
    final gaze = phase * 1.6;
    final eye = fill(line);
    canvas.drawOval(
      Rect.fromCenter(center: Offset(49 + gaze, 66), width: 4.4, height: 6.4),
      eye,
    );
    canvas.drawOval(
      Rect.fromCenter(center: Offset(67 + gaze, 64.5), width: 4.4, height: 6.4),
      eye,
    );
    canvas.drawPath(
      Path()
        ..moveTo(55, 72)
        ..quadraticBezierTo(58.8, 75.6, 62, 71.8),
      pen..strokeWidth = 1.8,
    );
    canvas.drawOval(
      const Rect.fromLTWH(37.5, 71.5, 7.6, 3.5),
      fill(const Color(0xffabc974)),
    );
    // 어깨가 회전축이다. 돋보기, 손, 팔을 같은 좌표계에 그린다.
    canvas.save();
    canvas.translate(83, 80);
    canvas.rotate(phase * .17);
    canvas.drawPath(
      Path()
        ..moveTo(-2, 1)
        ..quadraticBezierTo(5, 7, 12, -1),
      pen..strokeWidth = 2.7,
    );
    canvas.drawLine(
      const Offset(11, 0),
      const Offset(20, -11),
      pen..strokeWidth = 6.4,
    );
    canvas.drawLine(
      const Offset(11, 0),
      const Offset(20, -11),
      Paint()
        ..color = const Color(0xffb88f50)
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(const Offset(25, -23), 14, fill(const Color(0xffe8f4df)));
    canvas.drawCircle(const Offset(25, -23), 14, pen..strokeWidth = 3.3);
    canvas.drawArc(
      const Rect.fromLTWH(16, -32, 18, 18),
      3.55,
      1.55,
      false,
      Paint()
        ..color = Colors.white
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawOval(
      const Rect.fromLTWH(7, -4, 8, 6.5),
      fill(const Color(0xffc9e989)),
    );
    canvas.drawOval(
      const Rect.fromLTWH(7, -4, 8, 6.5),
      pen..strokeWidth = 1.55,
    );
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SalpimiPainter oldDelegate) =>
      oldDelegate.motion != motion;
}
