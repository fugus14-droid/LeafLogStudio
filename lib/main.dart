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
import 'my_crops.dart';
import 'motion.dart';
import 'crop_catalog.dart';

enum Screen { journal, diagnose, catalog, evaluation }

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
              backgroundColor: accent,
              foregroundColor: Colors.white,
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
            indicatorColor: tint,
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
  Screen screen = Screen.journal;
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
  bool ready = false;
  bool roiReady = false;
  bool checking = true;
  bool busy = false;
  bool picking = false;
  final scroll = ScrollController();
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
    unawaited(loadEvaluation());
    unawaited(refreshServer());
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
    var analyze = false;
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
      analyze = true;
    } catch (_) {
      if (mounted)
        setState(
          () => error =
              camera ? '카메라 권한을 확인하거나 저장된 사진을 선택해 주세요.' : '선택한 사진을 열 수 없어요.',
        );
    } finally {
      if (mounted) setState(() => picking = false);
    }
    if (analyze && mounted) await predict();
  }

  /// 촬영 탭은 화면만 연다. 탭 안에서 다시 누르면 이전 사진을 비운다.
  void openCaptureTab() {
    if (screen == Screen.diagnose && !busy) {
      setState(() {
        photo = null;
        live = null;
        error = null;
        diagnosisNotice = null;
      });
    }
    openScreen(Screen.diagnose);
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
          leading: screen == Screen.evaluation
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
          selectedIndex: screen.index < 3 ? screen.index : 1,
          onDestinationSelected: (index) =>
              index == 1
                  ? openCaptureTab()
                  : openScreen(Screen.values[index]),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.yard_outlined),
              label: '내 작물',
            ),
            NavigationDestination(
              icon: CircleAvatar(
                radius: 20,
                backgroundColor: accent,
                child: Icon(Icons.photo_camera_rounded, color: Colors.white),
              ),
              label: '촬영',
            ),
            NavigationDestination(icon: Icon(Icons.eco_outlined), label: '도감'),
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
                      Screen.journal => MyCrops(api: journal, onCapture: openCaptureTab),
                      Screen.catalog => CropCatalog(
                          api: journal,
                          initialLabel: catalogLabel,
                        ),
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
          const Row(
            children: [
              Expanded(child: PageHeading('잎이 아픈가요?', '사진 한 장으로 살펴볼게요.')),
              Salpimi(size: 67),
            ],
          ),
          const SizedBox(height: 14),
          if (crops.isNotEmpty)
            DropdownButtonFormField<String>(
              key: ValueKey(crop),
              initialValue: crop,
              decoration: const InputDecoration(
                labelText: '작물',
                helperText: '작물을 고르면 훨씬 정확해요',
                helperStyle: TextStyle(color: accent, fontSize: 13),
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem(value: '', child: Text('작물 모름')),
                for (final item in crops.entries)
                  DropdownMenuItem(value: item.key, child: Text(item.value)),
              ],
              onChanged: (v) => setState(() => crop = v ?? ''),
            ),
          const SizedBox(height: 12),
          _CaptureCard(
            onTap: picking ? null : () => choosePhoto(camera: true),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: picking ? null : choosePhoto,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 53),
              backgroundColor: Colors.white,
              side: const BorderSide(color: edge),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.add_photo_alternate_outlined, size: 21),
            label: const Text('앨범에서 선택'),
          ),
        ],
        if (!busy && image != null && result != null)
          FilledButton.icon(
            icon: const Icon(Icons.bookmark_add_outlined),
            label: const Text('내 작물에 저장'),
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
        if (!busy && image != null && result != null)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              '저장해 두면 정상이 아닌 잎은 3일 뒤 ‘다시 볼 잎’에 표시돼요.',
              style: caption,
              textAlign: TextAlign.center,
            ),
          ),
        if (!busy && image == null)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: _ShotTips(),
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
            childrenPadding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
            children: [
              _Note(
                icon: Icons.eco_outlined,
                title: ready && crops.isNotEmpty
                    ? '작물 ${crops.length}종을 살펴요'
                    : '모델이 연결되면 지원 작물을 보여드려요',
                body: crops.values.join(' · '),
              ),
              const _Note(
                icon: Icons.wb_sunny_outlined,
                title: '틀릴 수 있는 경우',
                body: '밭에서 찍은 사진이나 목록에 없는 병해는 틀릴 수 있어요.',
              ),
              if (threshold != null)
                _Note(
                  icon: Icons.help_outline_rounded,
                  title: '확실하지 않으면 보류해요',
                  body: '일치도가 ${percent(threshold, 0)}보다 낮으면 병명을 말하지 않아요.',
                ),
              const _Note(
                icon: Icons.lock_outline_rounded,
                title: '사진 보관',
                body: '사진은 내 작물에 저장을 누를 때만 보관해요. 로그인 중에는 진단 결과가 기록에 남아요.',
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _ShotTips extends StatelessWidget {
  const _ShotTips();
  @override
  Widget build(BuildContext context) => const Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('잘 찍는 법', style: sectionHeading),
            SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Tip(Icons.zoom_in_rounded, '잎 한 장을\n화면 가득'),
                _Tip(Icons.wb_sunny_outlined, '밝은 곳에서\n그림자 없이'),
                _Tip(Icons.crop_original_rounded, '뒤 배경은\n단순하게'),
              ],
            ),
          ],
        ),
      );
}

class _Tip extends StatelessWidget {
  const _Tip(this.icon, this.text);
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(
          children: [
            CircleAvatar(
              radius: 22,
              backgroundColor: tint,
              child: Icon(icon, color: accent),
            ),
            const SizedBox(height: 8),
            Text(text, style: caption, textAlign: TextAlign.center),
          ],
        ),
      );
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title, body;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Panel(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: accent, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            color: ink, fontWeight: FontWeight.w700)),
                    if (body.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(body, style: secondaryText),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}

class _CaptureCard extends StatelessWidget {
  const _CaptureCard({required this.onTap});
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => PressScale(
        child: Material(
          color: accent,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 42, horizontal: 16),
              child: Column(
                children: [
                  Icon(Icons.photo_camera_rounded,
                      size: 52, color: Colors.white),
                  SizedBox(height: 12),
                  Text(
                    '잎 촬영하기',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    '잎 한 장이 크게 보이게',
                    style: TextStyle(fontSize: 14, color: tint),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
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
