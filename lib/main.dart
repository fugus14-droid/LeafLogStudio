import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
// Keep Material available on the supported older Flutter SDKs.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import 'camera_native.dart' if (dart.library.js_interop) 'camera_web.dart';
import 'results.dart';
import 'salpimi.dart';
import 'journal_client.dart';
import 'journal_home.dart';
import 'crop_catalog.dart';

enum Screen { diagnose, journal, catalog, examples, evaluation }

void main() => runApp(const LeafApp());

class LeafApp extends StatelessWidget {
  const LeafApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: '잎살핌',
        locale: const Locale('ko'),
        supportedLocales: const [Locale('ko')],
        // ignore: deprecated_member_use
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          fontFamily: 'LeafSans',
          colorScheme: ColorScheme.fromSeed(seedColor: accent).copyWith(
            primary: accent,
            onPrimary: Colors.white,
            primaryContainer: tint,
            onPrimaryContainer: ink,
            surfaceTint: Colors.transparent,
            surface: Colors.white,
            onSurface: ink,
          ),
          scaffoldBackgroundColor: paper,
          dividerColor: edge,
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 53),
              backgroundColor: tint,
              foregroundColor: ink,
              textStyle: const TextStyle(
                fontFamily: 'LeafSans',
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          navigationBarTheme: const NavigationBarThemeData(
            backgroundColor: Colors.white,
            indicatorColor: Color(0xffe6f1d7),
            surfaceTintColor: Colors.transparent,
            height: 66,
          ),
        ),
        home: const LeafPage(),
      );
}

class LeafPage extends StatefulWidget {
  const LeafPage({super.key});

  @override
  State<LeafPage> createState() => _LeafPageState();
}

class _LeafPageState extends State<LeafPage> {
  Screen screen = Screen.diagnose;
  List<JsonMap> examples = [];
  JsonMap? evaluation;
  Map<String, String> crops = {};
  int? classCount;
  double? threshold;
  JsonMap? live;
  Uint8List? photo;
  String fileName = '';
  String crop = '';
  String? error;
  String? diagnosisNotice;
  String? catalogLabel;
  String? exampleError;
  bool ready = false;
  bool roiReady = false;
  bool checking = true;
  bool busy = false;
  bool picking = false;
  final scroll = ScrollController();
  int exampleIndex = 1;
  late final JournalApi journal = JournalApi(endpoint);

  Uri endpoint(String path) {
    const configured = String.fromEnvironment('PLANT_API');
    final origin = configured.isNotEmpty
        ? configured
        : kIsWeb
            ? Uri.base.origin
            : 'http://10.0.2.2:8765';
    return Uri.parse(origin).resolve(path);
  }

  @override
  void initState() {
    super.initState();
    if (kIsWeb && Uri.base.fragment == 'evaluation') screen = Screen.evaluation;
    unawaited(loadExamples());
    unawaited(loadEvaluation());
    unawaited(refreshServer());
  }

  Future<void> loadExamples() async {
    try {
      final bundle = object(
        jsonDecode(await rootBundle.loadString('assets/replay_results.json')),
      )!;
      final records = objects(bundle['examples']);
      if (!mounted) return;
      setState(() {
        examples = records;
        exampleIndex = records.length > 1 ? 1 : 0;
        if (records.isEmpty) exampleError = '저장된 예시가 없어요.';
      });
    } catch (_) {
      if (mounted) setState(() => exampleError = '저장된 예시를 불러오지 못했어요.');
    }
  }

  Future<void> loadEvaluation() async {
    try {
      final saved = object(
        jsonDecode(await rootBundle.loadString('assets/evaluation.json')),
      );
      if (mounted) setState(() => evaluation = saved);
    } catch (_) {
      if (mounted) setState(() => evaluation = <String, dynamic>{});
    }
    try {
      final response = await http
          .get(endpoint('/api/evaluation'))
          .timeout(const Duration(seconds: 4));
      if (!mounted || response.statusCode != 200) return;
      final measured = object(jsonDecode(utf8.decode(response.bodyBytes)));
      if (measured != null) setState(() => evaluation = measured);
    } catch (_) {
      // The included evaluation remains available when the server is offline.
    }
  }

  Future<void> refreshServer() async {
    if (mounted) setState(() => checking = true);
    try {
      final response = await http
          .get(endpoint('/api/status'))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) throw const FormatException();
      final payload = object(jsonDecode(utf8.decode(response.bodyBytes)))!;
      final options = Map<String, String>.from(payload['crops'] as Map);
      if (!mounted) return;
      setState(() {
        ready = payload['model_ready'] == true;
        roiReady = payload['roi_ready'] == true;
        crops = options;
        classCount = payload['class_count'] as int?;
        threshold = (payload['threshold'] as num?)?.toDouble();
        if (!options.containsKey(crop)) crop = '';
      });
    } catch (_) {
      if (mounted)
        setState(() {
          ready = false;
          roiReady = false;
          crops = {};
          crop = '';
          classCount = null;
          threshold = null;
        });
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  Future<void> choosePhoto({bool camera = false}) async {
    if (picking || busy) return;
    setState(() {
      picking = true;
      error = null;
    });
    try {
      final file = camera
          ? await capturePhoto(context)
          : await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null || !mounted) return;
      if (await file.length() > 10 * 1024 * 1024) {
        if (mounted) setState(() => error = '10MB 이하의 사진을 골라 주세요.');
        return;
      }
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() {
        photo = bytes;
        fileName = file.name;
        live = null;
        error = null;
        diagnosisNotice = null;
      });
      backToTop();
    } catch (_) {
      if (mounted)
        setState(
          () => error =
              camera ? '카메라 권한을 확인하거나 저장된 사진을 선택해 주세요.' : '선택한 사진을 열 수 없어요.',
        );
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Future<void> reanalyzeRegion(Rect box) async {
    final bytes = photo;
    if (bytes == null || busy) return;
    setState(() {
      busy = true;
      live = null;
      error = null;
    });
    try {
      final request = http.MultipartRequest(
        'POST',
        endpoint('/api/predict-region'),
      )
        ..fields['crop'] = crop
        ..fields['left'] = box.left.round().toString()
        ..fields['top'] = box.top.round().toString()
        ..fields['right'] = box.right.round().toString()
        ..fields['bottom'] = box.bottom.round().toString()
        ..files.add(
          http.MultipartFile.fromBytes('photo', bytes, filename: fileName),
        );
      final stream = await request.send().timeout(const Duration(minutes: 2));
      final response =
          await http.Response.fromStream(stream).timeout(const Duration(seconds: 15));
      final payload = object(jsonDecode(utf8.decode(response.bodyBytes)))!;
      if (!mounted) return;
      setState(() {
        if (response.statusCode == 200) {
          live = payload;
        } else {
          error = payload['detail'] is String
              ? payload['detail'] as String
              : '선택한 확대 범위를 다시 확인해 주세요.';
        }
      });
    } catch (_) {
      if (mounted)
        setState(() => error = '확대 범위를 다시 분석하지 못했어요. 사진을 확인해 주세요.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> predict() async {
    final bytes = photo;
    if (bytes == null || busy || picking || !roiReady) return;
    final classify = ready;
    backToTop();
    setState(() {
      busy = true;
      live = null;
      error = null;
    });
    try {
      final request = http.MultipartRequest(
        'POST',
        endpoint(classify ? '/api/predict' : '/api/locate'),
      )..files.add(
          http.MultipartFile.fromBytes('photo', bytes, filename: fileName),
        );
      if (classify) request.fields['crop'] = crop;
      final stream = await request.send().timeout(const Duration(minutes: 2));
      final response = await http.Response.fromStream(stream)
          .timeout(const Duration(seconds: 15));
      final payload = object(jsonDecode(utf8.decode(response.bodyBytes)))!;
      if (!mounted) return;
      setState(() {
        if (response.statusCode == 200) {
          live = classify ? payload : {'localization': payload};
        } else {
          error = payload['detail'] is String
              ? payload['detail'] as String
              : '사진을 다시 확인해 주세요.';
        }
      });
      if (response.statusCode == 200 &&
          classify &&
          payload['journal_receipt'] is String &&
          (payload['journal_receipt'] as String).isNotEmpty) {
        try {
          if (await journal.signedIn()) {
            await journal.saveDiagnosis(
              bytes,
              fileName,
              payload['journal_receipt'] as String,
            );
          }
        } catch (e) {
          if (mounted) {
            setState(() {
              diagnosisNotice = '진단은 완료했지만 내 진단 기록에 저장하지 못했어요. $e';
            });
          }
        }
      }
    } catch (_) {
      if (mounted) setState(() => error = '모델 연결을 확인하고 다시 시도해 주세요.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void backToTop() {
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  @override
  void dispose() {
    journal.close();
    scroll.dispose();
    super.dispose();
  }

  void openScreen(Screen page) {
    backToTop();
    setState(() {
      screen = page;
      catalogLabel = null;
    });
    if (page == Screen.diagnose && !roiReady && !checking)
      unawaited(refreshServer());
    if (page == Screen.evaluation) unawaited(loadEvaluation());
  }

  void openCatalogDetail(String? label) {
    backToTop();
    setState(() {
      screen = Screen.catalog;
      catalogLabel = label;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: screen == Screen.examples || screen == Screen.evaluation
              ? BackButton(onPressed: () => openScreen(Screen.diagnose))
              : null,
          elevation: 0,
          scrolledUnderElevation: 0,
          backgroundColor: paper,
          titleSpacing: 22,
          title: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 644),
              child: const Row(
                children: [
                  LeafMark(size: 27),
                  SizedBox(width: 6),
                  Text(
                    '잎살핌',
                    style: TextStyle(
                      fontFamily: 'LeafSans',
                      fontWeight: FontWeight.w700,
                      fontSize: 22,
                      letterSpacing: -1.3,
                      color: ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
          bottom: const PreferredSize(
            preferredSize: Size.fromHeight(1),
            child: Divider(height: 1, thickness: 1, color: edge),
          ),
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: screen.index < 3 ? screen.index : 0,
          onDestinationSelected: (index) => openScreen(Screen.values[index]),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.photo_camera_outlined),
              label: '진단',
            ),
            NavigationDestination(
              icon: Icon(Icons.menu_book_outlined),
              label: '관찰 기록',
            ),
            NavigationDestination(
                icon: Icon(Icons.eco_outlined), label: '병해 도감'),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 688),
              child: ListView(
                key: ValueKey(screen),
                controller: scroll,
                primary: false,
                padding: const EdgeInsets.fromLTRB(22, 22, 22, 28),
                children: [
                  Semantics(
                    container: true,
                    explicitChildNodes: true,
                    child: switch (screen) {
                      Screen.diagnose => buildDiagnosis(),
                      Screen.journal => JournalHome(api: journal),
                      Screen.catalog => CropCatalog(
                          api: journal,
                          initialLabel: catalogLabel,
                        ),
                      Screen.examples => buildExamples(),
                      Screen.evaluation => EvaluationView(report: evaluation),
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  Widget buildDiagnosis() {
    final image = photo;
    final result = live;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (diagnosisNotice case final message?) ...[
          Panel(color: cream, child: Text(message)),
          const SizedBox(height: 12),
        ],
        if (error case final message?) ...[
          Semantics(
            liveRegion: true,
            child: Panel(color: cream, child: Text(message)),
          ),
          const SizedBox(height: 12),
        ],
        if (busy)
          const _AnalysisWait()
        else if (image != null && result != null)
          PredictionView(
            result: result,
            photo: image,
            onChoose: picking ? null : choosePhoto,
            onCamera: picking ? null : () => choosePhoto(camera: true),
            onRegionChanged: (box) => unawaited(reanalyzeRegion(box)),
            onCatalog: () {
              final guarded = object(result['guarded']);
              final candidates = objects(guarded?['candidates']);
              final first = object(guarded?['first']) ??
                  (candidates.isEmpty ? null : candidates.first);
              openCatalogDetail(first?['label'] as String?);
            },
          )
        else if (image != null) ...[
          const PageHeading('선택한 잎 사진', ''),
          const SizedBox(height: 16),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Picture(bytes: image, label: '선택한 원본 사진', height: 248),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton.icon(
                      onPressed:
                          picking ? null : () => choosePhoto(camera: true),
                      icon: const Icon(Icons.photo_camera_outlined, size: 19),
                      label: const Text('다시 촬영'),
                    ),
                    TextButton(
                      onPressed: picking ? null : choosePhoto,
                      child: const Text('사진 변경'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          const Text('어떤 작물인가요?', style: sectionHeading),
          const SizedBox(height: 8),
          DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: edge),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15),
              child: Semantics(
                container: true,
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: crop,
                    icon: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: muted,
                    ),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('작물 모름')),
                      for (final item in crops.entries)
                        DropdownMenuItem(
                          value: item.key,
                          child: Text(item.value),
                        ),
                    ],
                    selectedItemBuilder: (context) => [
                      for (final name in ['작물 모름', ...crops.values])
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(name, style: const TextStyle(color: ink)),
                        ),
                    ],
                    onChanged: !ready || picking
                        ? null
                        : (v) => setState(() => crop = v ?? ''),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: roiReady && !picking ? predict : null,
            icon: const Icon(Icons.search_rounded, size: 21),
            label: Text(!ready && roiReady ? '잎 영역 확인' : '진단하기'),
          ),
        ] else ...[
          const PageHeading('어떤 잎을 살펴볼까요?', ''),
          const SizedBox(height: 16),
          const _ShootingExample(),
          const SizedBox(height: 15),
          const Row(
            children: [
              Salpimi(size: 67),
              SizedBox(width: 11),
              Expanded(
                child: Text(
                  '잎 한 장이 크게 보이게 찍어 주세요.',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 16.5,
                    color: ink,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: picking ? null : choosePhoto,
            icon: const Icon(Icons.add_photo_alternate_outlined, size: 21),
            label: const Text('사진 선택'),
          ),
          TextButton.icon(
            onPressed: picking ? null : () => choosePhoto(camera: true),
            icon: const Icon(Icons.photo_camera_outlined, size: 20),
            label: const Text('카메라로 찍기'),
          ),
          const Text(
            'JPG · PNG · WebP  /  최대 10MB',
            textAlign: TextAlign.center,
            style: caption,
          ),
          const SizedBox(height: 12),
          const Text(
            '로그인 중에는 완료된 진단이 내 진단 기록에 저장돼요. ‘이 잎 기록하기’는 별도의 관찰 일지를 만들어요.',
            style: caption,
            textAlign: TextAlign.center,
          ),
        ],
        if (!busy && image != null && result != null)
          FilledButton.icon(
            icon: const Icon(Icons.bookmark_add_outlined),
            label: const Text('이 잎 기록하기'),
            onPressed: () {
              final draft = JournalPhoto(
                image,
                fileName,
                crop: crops[crop] ?? '',
                receipt: result['journal_receipt'] as String? ?? '',
                hasDiagnosis: result['guarded'] != null,
              );
              Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('이 잎 기록하기')),
                    body: SafeArea(
                      child: ListView(
                        padding: const EdgeInsets.all(20),
                        children: [JournalHome(api: journal, draft: draft)],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        if (!busy && image == null)
          TextButton.icon(
            onPressed: () => openScreen(Screen.examples),
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('토마토 촬영 예시 보기'),
          ),
        if (!busy && !checking && !ready) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  roiReady ? '지금은 잎 영역만 확인할 수 있어요.' : '사진을 분석하려면 예측 서버를 켜 주세요.',
                  style: secondaryText,
                ),
              ),
              TextButton(onPressed: refreshServer, child: const Text('연결 확인')),
            ],
          ),
        ],
        if (!busy) ...[
          const SizedBox(height: 12),
          ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 4),
            shape: const Border(),
            collapsedShape: const Border(),
            title: const Text('지원 작물 · 진단 한계', style: secondaryText),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            childrenPadding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
            children: [
              if (ready && crops.isNotEmpty) ...[
                Text(
                  '지원 작물 ${crops.length}종${classCount == null ? '' : ' · 정상·병해 ${classCount}개 항목'}',
                  style: sectionHeading,
                ),
                Text(crops.values.join(', '), style: secondaryText),
                const SizedBox(height: 8),
              ] else
                const Text('모델이 연결되면 지원 작물을 확인할 수 있어요.', style: secondaryText),
              if (threshold != null)
                Text(
                  '첫 후보 점수가 ${percent(threshold, 0)} 미만이면 판정을 보류해요.',
                  style: secondaryText,
                ),
              const Text(
                '단순한 배경의 PlantVillage 잎 사진으로 학습했어요. 밭에서 찍은 사진은 결과가 달라질 수 있어요. 목록에 없는 작물이나 병해도 학습한 후보로 표시될 수 있어요.',
                style: secondaryText,
              ),
              const SizedBox(height: 6),
              const Text(
                '진단만 한 사진은 보관하지 않아요. 로그인 후 내 일지에 저장을 누른 사진은 계정에 보관해요.',
                style: secondaryText,
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget buildExamples() {
    if (exampleError case final message?) return Text(message);
    if (examples.isEmpty) return const LinearProgressIndicator();
    final item = examples[exampleIndex];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeading('예시 사진', '같은 토마토 병해가 잎 사진과 현장 사진에서 어떻게 보이는지 확인해요.'),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          children: [
            for (var i = 0; i < examples.length; i++)
              ChoiceChip(
                label: Text(
                  examples[i]['dataset'] == 'PlantDoc' ? '줄기·배경 포함' : '잎 한 장',
                ),
                selected: exampleIndex == i,
                onSelected: (_) => setState(() => exampleIndex = i),
              ),
          ],
        ),
        const SizedBox(height: 12),
        ResponsivePair(
          left: Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Picture(
                  asset: 'assets/${item['photo']}',
                  label: item['title'] as String,
                ),
                const SizedBox(height: 12),
                Text(item['title'] as String, style: sectionHeading),
                const SizedBox(height: 4),
                const Text('정답 라벨 · 토마토 황화잎말림바이러스병', style: secondaryText),
              ],
            ),
          ),
          right: PredictionView(result: item, archived: true),
        ),
      ],
    );
  }
}

class _ShootingExample extends StatelessWidget {
  const _ShootingExample();
  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: edge),
          borderRadius: BorderRadius.circular(19),
        ),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final height = (constraints.maxWidth * .96)
                        .clamp(175.0, 318.0)
                        .toDouble();
                    return SizedBox(
                      height: height,
                      width: double.infinity,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(
                            color: const Color(0xffefeee8),
                            child: Image.asset(
                              'demo/strawberry_healthy.jpg',
                              fit: constraints.maxWidth > 410
                                  ? BoxFit.contain
                                  : BoxFit.cover,
                              alignment: const Alignment(0, -.2),
                              semanticLabel: '촬영 예시, 잎맥과 잎 가장자리가 선명한 딸기 잎',
                            ),
                          ),
                          Center(
                            child: SizedBox(
                              width: height * .87,
                              height: height * .87,
                              child: CustomPaint(painter: const _Viewfinder()),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(7, 9, 7, 6),
                child: Row(
                  children: [
                    Icon(
                      Icons.center_focus_strong_outlined,
                      color: accent,
                      size: 17,
                    ),
                    SizedBox(width: 6),
                    Text(
                      '촬영 예시',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: ink,
                      ),
                    ),
                    Spacer(),
                    Text('딸기 잎', style: caption),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}

class _Viewfinder extends CustomPainter {
  const _Viewfinder();
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    const arm = 13.0;
    final outline = Path()
      ..moveTo(0, arm)
      ..lineTo(0, 0)
      ..lineTo(arm, 0)
      ..moveTo(w - arm, 0)
      ..lineTo(w, 0)
      ..lineTo(w, arm)
      ..moveTo(w, h - arm)
      ..lineTo(w, h)
      ..lineTo(w - arm, h)
      ..moveTo(arm, h)
      ..lineTo(0, h)
      ..lineTo(0, h - arm);
    canvas.drawPath(
      outline,
      Paint()
        ..color = const Color(0xddffffff)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_Viewfinder oldDelegate) => false;
}

class _AnalysisWait extends StatelessWidget {
  const _AnalysisWait();
  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        container: true,
        excludeSemantics: true,
        label: '잎 사진을 살피는 중이에요',
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 48),
          child: Column(
            children: [
              Container(
                width: 196,
                height: 196,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: Color(0xffeaf4db),
                  shape: BoxShape.circle,
                ),
                child: const Salpimi(size: 166, inspecting: true),
              ),
              const SizedBox(height: 25),
              const Text(
                '잎 사진을 살피는 중이에요',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 23,
                  height: 1.4,
                  color: ink,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.9,
                ),
              ),
            ],
          ),
        ),
      );
}
