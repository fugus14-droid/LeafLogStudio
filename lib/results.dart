import 'dart:convert';
import 'dart:typed_data';

// Keep Material available on the supported older Flutter SDKs.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

const paper = Color(0xfff6f8f6);
const ink = Color(0xff17241f);
const accent = Color(0xff0f6e56);
const tint = Color(0xffdcf2ea);
const cream = Color(0xfffbf3df);
const muted = Color(0xff56645e);
const edge = Color(0xffe0e7e3);
const secondaryText = TextStyle(color: muted, height: 1.5, fontSize: 14);
const caption = TextStyle(color: muted, height: 1.5, fontSize: 12);
const sectionHeading = TextStyle(
  color: ink,
  fontWeight: FontWeight.w700,
  fontSize: 17,
  letterSpacing: -.45,
);

typedef JsonMap = Map<String, dynamic>;

JsonMap? object(Object? raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : null;
List<JsonMap> objects(Object? raw) => raw is List
    ? raw.whereType<Map>().map(Map<String, dynamic>.from).toList()
    : [];

String percent(Object? fraction, [int digits = 1]) =>
    fraction is num ? '${(fraction * 100).toStringAsFixed(digits)}%' : '–';

class PageHeading extends StatelessWidget {
  const PageHeading(this.title, this.detail, {super.key});

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
              header: true,
              container: true,
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 29,
                  letterSpacing: -1.05,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  color: ink,
                ),
              )),
          if (detail.isNotEmpty) ...[
            const SizedBox(height: 7),
            Text(detail, style: secondaryText),
          ],
        ],
      );
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.color = Colors.white});

  final Widget child;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          border: Border.all(color: edge),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      );
}

class ResponsivePair extends StatelessWidget {
  const ResponsivePair({super.key, required this.left, required this.right});

  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 630) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: left),
                const SizedBox(width: 16),
                Expanded(child: right),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [left, const SizedBox(height: 14), right],
          );
        },
      );
}

class Picture extends StatelessWidget {
  const Picture({
    super.key,
    this.asset,
    this.bytes,
    required this.label,
    this.cover = false,
    this.height = 240,
  }) : assert(asset != null || bytes != null);

  final String? asset;
  final Uint8List? bytes;
  final String label;
  final bool cover;
  final double height;

  @override
  Widget build(BuildContext context) {
    final fit = cover ? BoxFit.cover : BoxFit.contain;
    final file = asset;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: ColoredBox(
        color: const Color(0xfff4f5ef),
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: file == null
              ? Image.memory(
                  bytes!,
                  fit: fit,
                  semanticLabel: label,
                  errorBuilder: (context, error, stack) =>
                      const Center(child: Text('사진 미리보기를 열 수 없어요.')),
                )
              : Image.asset(file, fit: fit, semanticLabel: label),
        ),
      ),
    );
  }
}

class PredictionView extends StatelessWidget {
  const PredictionView({
    super.key,
    required this.result,
    this.archived = false,
    this.photo,
    this.onChoose,
    this.onCamera,
    this.onCatalog,
    this.onRegionChanged,
  });

  final JsonMap result;
  final bool archived;
  final Uint8List? photo;
  final VoidCallback? onChoose;
  final VoidCallback? onCamera;
  final VoidCallback? onCatalog;
  final ValueChanged<Rect>? onRegionChanged;

  @override
  Widget build(BuildContext context) {
    final diagnosis = object(result['guarded']);
    final guide = object(result['guide']);
    final original = object(result['original']);
    final location = object(result['localization']);
    final preview = location?['preview_jpeg'];
    final route = location?['route'];
    if (!archived) {
      return _LiveResult(
        diagnosis: diagnosis,
        guide: guide,
        original: original,
        location: location,
        photo: photo,
        onChoose: onChoose,
        onCamera: onCamera,
        onCatalog: onCatalog,
        onRegionChanged: onRegionChanged,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (diagnosis != null)
          DiagnosisCard(
            title: '작물을 선택했을 때',
            diagnosis: diagnosis,
          ),
        if (diagnosis?['status'] == 'shown' && guide != null) ...[
          const SizedBox(height: 12),
          CarePanel(guide),
        ],
        if (location != null) ...[
          if (diagnosis != null) const SizedBox(height: 12),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                    switch (route) {
                      'leaf_crop' => '찾은 잎 영역',
                      'whole_closeup' => '잎 전체를 분석해요',
                      _ => '잎이 선명한 사진을 골라 주세요',
                    },
                    style: sectionHeading),
                if (preview is String) ...[
                  const SizedBox(height: 9),
                  Picture(
                    bytes: base64Decode(preview),
                    label: '잘라낸 잎 영역',
                    height: 180,
                  ),
                ],
                if (route == 'leaf_crop') ...[
                  const SizedBox(height: 8),
                  const Text(
                    '저장된 잎 위치 시연이에요. 확대본의 병해 점수는 평가 결과에서 확인해요.',
                    style: secondaryText,
                  ),
                ],
              ],
            ),
          ),
        ],
        if (original != null) ...[
          const SizedBox(height: 10),
          ExpansionTile(
            initiallyExpanded: true,
            shape: const Border(),
            collapsedShape: const Border(),
            tilePadding: const EdgeInsets.symmetric(horizontal: 10),
            title: const Text('기존 예측 기록'),
            children: [
              DiagnosisCard(
                title: '중간발표 화면의 기록',
                diagnosis: original,
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// 서버가 반환한 원본 좌표를 실제 사진이 차지하는 직사각형에 맞춘다.
class _CropOutline extends CustomPainter {
  const _CropOutline(this.source, this.box);
  final Size source;
  final Rect box;

  static _CropOutline? fromLocation(JsonMap? location) {
    if ((location?['source_size'], location?['box'])
        case (
          [num width, num height],
          [num left, num top, num right, num bottom]
        )) {
      if (width > 0 && height > 0 && right > left && bottom > top) {
        return _CropOutline(
            Size(width.toDouble(), height.toDouble()),
            Rect.fromLTRB(left.toDouble(), top.toDouble(), right.toDouble(),
                bottom.toDouble()));
      }
    }
    return null;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final fitted = applyBoxFit(BoxFit.contain, source, size).destination;
    final target = Alignment.center.inscribe(fitted, Offset.zero & size);
    final scale = fitted.width / source.width;
    final bounds = Rect.fromLTRB(
            target.left + box.left * scale,
            target.top + box.top * scale,
            target.left + box.right * scale,
            target.top + box.bottom * scale)
        .intersect(target);
    if (bounds.isEmpty) return;
    final outer = Paint()
      ..style = PaintingStyle.stroke
      ..color = Colors.white
      ..strokeWidth = 4;
    final inner = Paint()
      ..style = PaintingStyle.stroke
      ..color = accent
      ..strokeWidth = 1.7;
    canvas.drawRect(bounds, outer);
    canvas.drawRect(bounds, inner);
  }

  @override
  bool shouldRepaint(_CropOutline old) =>
      old.source != source || old.box != box;
}

class _EditableRegion extends StatefulWidget {
  const _EditableRegion({
    required this.sourceSize,
    required this.initialBox,
    required this.photo,
    required this.onReanalyze,
  });
  final Size sourceSize;
  final Rect initialBox;
  final Uint8List photo;
  final ValueChanged<Rect> onReanalyze;
  @override
  State<_EditableRegion> createState() => _EditableRegionState();
}

class _EditableRegionState extends State<_EditableRegion> {
  late Rect box = widget.initialBox;
  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('확대 범위를 드래그해 보세요.', style: caption),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final fitted =
                  applyBoxFit(BoxFit.contain, widget.sourceSize, Size(constraints.maxWidth, 184))
                      .destination;
              final scale = fitted.width / widget.sourceSize.width;
              return GestureDetector(
                onPanUpdate: (details) {
                  if (scale <= 0) return;
                  final dx = details.delta.dx / scale;
                  final dy = details.delta.dy / scale;
                  setState(() {
                    var moved = box.shift(Offset(dx, dy));
                    moved = Rect.fromLTRB(
                      moved.left.clamp(0, widget.sourceSize.width - moved.width).toDouble(),
                      moved.top.clamp(0, widget.sourceSize.height - moved.height).toDouble(),
                      0,
                      0,
                    );
                    box = Rect.fromLTWH(
                      moved.left,
                      moved.top,
                      widget.initialBox.width,
                      widget.initialBox.height,
                    );
                  });
                },
                child: CustomPaint(
                  foregroundPainter: _CropOutline(widget.sourceSize, box),
                  child: Picture(
                    bytes: widget.photo,
                    label: '움직일 수 있는 확대 범위',
                    height: 184,
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: () => widget.onReanalyze(box),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('확대 범위로 다시 분석'),
          ),
        ],
      );
}

class _LiveResult extends StatelessWidget {
  const _LiveResult({
    required this.diagnosis,
    required this.guide,
    required this.original,
    required this.location,
    required this.photo,
    required this.onChoose,
    required this.onCamera,
    required this.onCatalog,
    required this.onRegionChanged,
  });
  final JsonMap? diagnosis;
  final JsonMap? guide;
  final JsonMap? original;
  final JsonMap? location;
  final Uint8List? photo;
  final VoidCallback? onChoose;
  final VoidCallback? onCamera;
  final VoidCallback? onCatalog;
  final ValueChanged<Rect>? onRegionChanged;

  @override
  Widget build(BuildContext context) {
    final held = diagnosis?['status'] == 'held';
    final first = object(diagnosis?['first']);
    final guesses = objects(diagnosis?['candidates']);
    final route = location?['route'];
    final thumbnail = location?['preview_jpeg'];
    final cropped = route == 'leaf_crop' && thumbnail is String;
    final previewOnly =
        (route == 'leaf_crop' && location?['method'] != 'trained_yolo') ||
            diagnosis == null;
    final outline =
        cropped && !previewOnly ? _CropOutline.fromLocation(location) : null;
    final editableRegion =
        held && route == 'leaf_crop' && photo != null && onRegionChanged != null
            ? _CropOutline.fromLocation(location)
            : null;
    final useOriginal = route == 'whole_closeup';
    final picture =
        cropped ? base64Decode(thumbnail) : (useOriginal ? photo : null);
    final regionTitle = switch (route) {
      'leaf_crop' => previewOnly ? '찾은 잎 영역' : '분석한 잎 영역',
      'whole_closeup' =>
        diagnosis == null ? '찾은 잎 영역 · 사진 전체' : '분석한 영역 · 사진 전체',
      _ => '잎 영역을 찾지 못했어요',
    };
    final retake = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          onPressed: onCamera,
          icon: const Icon(Icons.photo_camera_outlined, size: 20),
          label: const Text('다시 촬영'),
        ),
        TextButton.icon(
          onPressed: onChoose,
          icon: const Icon(Icons.add_photo_alternate_outlined, size: 19),
          label: const Text('다른 사진 선택'),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (held) ...[
          Panel(
            color: cream,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const PageHeading('한 번 더 찍어 주세요', '확실하지 않아 병명을 말하지 않았어요.'),
                const SizedBox(height: 10),
                Text(
                  diagnosis?['message']?.toString() ??
                      '잎이 잘 보이는 사진으로 다시 시도해 주세요.',
                  style: const TextStyle(
                    color: ink,
                    fontSize: 15,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 14),
                retake,
              ],
            ),
          ),
          const SizedBox(height: 12),
        ] else if (first != null) ...[
          _Verdict(first: first, healthy: guide?['kind'] == 'healthy'),
          const SizedBox(height: 12),
          if (guide != null && guide!['label'] == first['label']) ...[
            CarePanel(guide!, compact: true),
            const SizedBox(height: 12),
          ],
        ] else ...[
          const PageHeading('잎 영역 확인', ''),
          const SizedBox(height: 16),
        ],
        if (location != null)
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (location != null) ...[
                  Text(regionTitle, style: sectionHeading),
                  if (picture != null) ...[
                    const SizedBox(height: 10),
                    if (editableRegion != null)
                      _EditableRegion(
                        sourceSize: editableRegion.source,
                        initialBox: editableRegion.box,
                        photo: photo!,
                        onReanalyze: onRegionChanged!,
                      )
                    else
                      Picture(bytes: picture, label: regionTitle, height: 184),
                  ] else if (route == 'no_leaf' && !held) ...[
                    const SizedBox(height: 5),
                    const Text('잎 한 장이 보이도록 가까이 찍어 주세요.', style: secondaryText),
                  ],
                ],
              ],
            ),
          ),
        if ((first != null || held) && onCatalog != null) ...[
          const SizedBox(height: 10),
          OutlinedButton(
            onPressed: onCatalog,
            child: const Text('병해 도감에서 보기'),
          ),
        ],
        if (guesses.isNotEmpty && held)
          ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            tilePadding: const EdgeInsets.symmetric(horizontal: 5),
            title: const Text('보류된 후보와 점수'),
            children: [
              _ScoreList(items: guesses),
            ],
          ),
        if (!held && first != null)
          ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            tilePadding: const EdgeInsets.symmetric(horizontal: 5),
            title: const Text('모델 점수와 다른 후보'),
            children: [_ScoreList(items: guesses.isEmpty ? [first] : guesses)],
          ),
        if (original case final raw?)
          ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            tilePadding: const EdgeInsets.symmetric(horizontal: 5),
            title: const Text('원본 사진으로 분석한 결과'),
            children: [
              Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (photo case final source?) ...[
                      CustomPaint(
                          foregroundPainter: outline,
                          child: Picture(
                              bytes: source, label: '비교할 원본 사진', height: 154)),
                      if (outline != null)
                        const Padding(
                            padding: EdgeInsets.only(top: 5),
                            child: Text('테두리는 확대에 쓴 위치예요.', style: caption)),
                      const SizedBox(height: 10),
                    ],
                    const Text('원본의 모델 점수', style: sectionHeading),
                    if (raw['status'] == 'held' && raw['message'] != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Text(
                          raw['message'].toString(),
                          style: secondaryText,
                        ),
                      ),
                    _ScoreList(items: objects(raw['candidates'])),
                  ],
                ),
              ),
            ],
          ),
        if (!held) ...[const SizedBox(height: 13), retake],
      ],
    );
  }
}

class _Verdict extends StatelessWidget {
  const _Verdict({required this.first, required this.healthy});
  final JsonMap first;
  final bool healthy;

  @override
  Widget build(BuildContext context) {
    final color = healthy ? const Color(0xff085041) : const Color(0xff712b13);
    final score = first['score'];
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: healthy ? tint : const Color(0xfffaece7),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(healthy ? '정상으로 보여요' : '병해 의심',
              style: TextStyle(color: color, fontSize: 14)),
          const SizedBox(height: 4),
          Text(
            first['name'].toString(),
            style: TextStyle(
              color: color,
              fontSize: 25,
              height: 1.3,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(score is num && score >= .9 ? '일치도 높음' : '일치도 보통',
              style: TextStyle(color: color, fontSize: 14)),
        ],
      ),
    );
  }
}

class CarePanel extends StatelessWidget {
  const CarePanel(this.guide, {super.key, this.compact = false});
  final JsonMap guide;

  /// 진단 결과에서는 관리 방법만 펼치고 나머지는 접어 둔다.
  final bool compact;

  Future<void> openSource(BuildContext context, Uri link) async {
    try {
      if (await launchUrl(link,
          mode: LaunchMode.externalApplication,
          webOnlyWindowName: '_blank')) return;
    } catch (_) {
      // Keep the diagnosis visible even if the browser blocks a new window.
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('출처 페이지를 열 수 없어요. 브라우저 설정을 확인해 주세요.')),
      );
    }
  }

  List<Widget> _section(String key, String title) => [
        const SizedBox(height: 13),
        Text(title,
            style: const TextStyle(fontWeight: FontWeight.w700, color: ink)),
        for (final line in (guide[key] as List).whereType<String>())
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(line, style: secondaryText),
          ),
      ];

  @override
  Widget build(BuildContext context) {
    final disease = guide['kind'] == 'disease';
    final sources = [
      for (final raw
          in (guide['sources'] as List? ?? const []).whereType<String>())
        if (Uri.tryParse(raw) case final uri?
            when uri.scheme == 'https' && uri.host.isNotEmpty)
          uri,
    ];
    const sections = {
      'symptoms': '주요 증상',
      'causes': '원인',
      'management': '관리 방법',
      'prevention': '예방'
    };
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
            header: true,
            child: Text(
                guide['kind'] == 'healthy'
                    ? '정상 잎 안내'
                    : compact
                        ? '지금 할 일'
                        : '첫 후보 살펴보기',
                style: sectionHeading)),
        const SizedBox(height: 6),
        if (!disease)
          Text(guide['message'] as String, style: secondaryText)
        else ...[
          if (!compact) ...[
            Text(guide['name_ko'] as String, style: secondaryText),
            for (final section in sections.entries)
              ..._section(section.key, section.value),
          ] else ...[
            ..._section('management', '관리 방법'),
            ExpansionTile(
              title: const Text('증상 · 원인 · 예방 보기', style: secondaryText),
              tilePadding: EdgeInsets.zero,
              shape: const Border(),
              collapsedShape: const Border(),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final section in sections.entries)
                  if (section.key != 'management')
                    ..._section(section.key, section.value),
              ],
            ),
          ],
          const SizedBox(height: 13),
          const Divider(height: 1, color: edge),
          if (sources.isNotEmpty)
            ExpansionTile(
              title: Text('출처 ${sources.length}개', style: secondaryText),
              tilePadding: EdgeInsets.zero,
              shape: const Border(),
              collapsedShape: const Border(),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < sources.length; i++)
                  TextButton.icon(
                    onPressed: () => openSource(context, sources[i]),
                    style:
                        TextButton.styleFrom(alignment: Alignment.centerLeft),
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: Text('${i + 1}. ${sources[i].host}'),
                  ),
              ],
            ),
          const Text(
              '병해 후보에 대한 참고 자료예요. 약제를 쓸 때는 등록 제품의 라벨과 지역 농업기술센터 안내를 확인하세요.',
              style: caption),
        ],
      ]),
    );
  }
}

class _ScoreList extends StatelessWidget {
  const _ScoreList({required this.items});
  final List<JsonMap> items;
  @override
  Widget build(BuildContext context) => Column(
        children: [
          for (final item in items.take(3))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      item['name'].toString(),
                      style: const TextStyle(color: ink),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Text(
                    percent(item['score']),
                    style: const TextStyle(
                        color: ink, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
        ],
      );
}

class DiagnosisCard extends StatelessWidget {
  const DiagnosisCard({
    super.key,
    required this.title,
    required this.diagnosis,
  });

  final String title;
  final JsonMap diagnosis;

  @override
  Widget build(BuildContext context) {
    final held = diagnosis['status'] == 'held';
    final first = object(diagnosis['first']);
    final candidates = objects(diagnosis['candidates']);
    return Panel(
      color: held ? cream : Colors.white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: secondaryText),
          const SizedBox(height: 5),
          Text(
            held ? '판정 보류' : first?['name']?.toString() ?? '후보 확인',
            style: const TextStyle(
              fontSize: 20,
              color: ink,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            held
                ? diagnosis['message']?.toString() ?? '다른 각도로 잎을 다시 찍어 주세요.'
                : '잎의 실제 증상과 첫 후보를 함께 확인해 주세요.',
            style: secondaryText,
          ),
          if (candidates.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final guess in candidates.take(3))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Expanded(child: Text(guess['name'].toString())),
                    const SizedBox(width: 10),
                    Text(
                      percent(guess['score'], 0),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class EvaluationView extends StatelessWidget {
  const EvaluationView({super.key, required this.report});

  final JsonMap? report;

  @override
  Widget build(BuildContext context) {
    final data = report;
    if (data == null) return const LinearProgressIndicator();
    final split = object(data['split']);
    final test = objects(data['test']);
    final field = objects(data['field']);
    final detector = object(data['detector']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeading('평가 결과', '같은 테스트 사진에서 기준 모델과 개선 조건을 비교해요.'),
        const SizedBox(height: 18),
        if (split != null)
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('겹친 잎 번호', style: secondaryText),
                Text(
                  '${split['shared_leaf_ids']}건',
                  style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${split['classes']}개 클래스 · 학습 ${split['train']}장 · 검증 ${split['validation']}장 · 테스트 ${split['test']}장',
                  style: secondaryText,
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('PlantVillage 평가', style: sectionHeading),
              if (data['schedule'] case final schedule?) ...[
                const SizedBox(height: 5),
                Text(schedule.toString(), style: secondaryText),
              ],
              const SizedBox(height: 7),
              if (test.isEmpty)
                const Text('분류 모델의 테스트 결과가 나오면 여기에 표시돼요.', style: secondaryText)
              else
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columns: const [
                      DataColumn(label: Text('조건')),
                      DataColumn(label: Text('첫 후보 오답률'), numeric: true),
                      DataColumn(label: Text('Macro F1'), numeric: true),
                      DataColumn(
                        label: Text('Early blight 재현율'),
                        numeric: true,
                      ),
                    ],
                    rows: [
                      for (final row in test)
                        DataRow(
                          cells: [
                            DataCell(Text(row['name'].toString())),
                            DataCell(Text(percent(row['error'], 2))),
                            DataCell(
                              Text((row['macro_f1'] as num).toStringAsFixed(3)),
                            ),
                            DataCell(Text(percent(row['early_recall']))),
                          ],
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('PlantDoc 현장 사진', style: sectionHeading),
              const SizedBox(height: 7),
              if (detector != null)
                Text(
                  "${detector['method']} · 잎 위치 일치 ${detector['matched']}/${detector['count']}장 (IoU 0.50 이상)",
                  style: secondaryText,
                ),
              if (field.isEmpty)
                const Text(
                  '원본과 자동으로 확대한 잎의 병해 분류 결과가 나오면 표시돼요.',
                  style: secondaryText,
                ),
              for (final row in field)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '${row['name']} · ${row['count']}장 · 첫 후보 정답률 ${percent(row['whole_accuracy'])} → ${percent(row['leaf_accuracy'])}',
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
