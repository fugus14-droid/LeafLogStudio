// Keep Material available on the supported older Flutter SDKs.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'journal_client.dart';
import 'journal_editor.dart';
import 'journal_home.dart';
import 'motion.dart';
import 'results.dart';

/// 병해 후보가 나온(또는 보류된) 잎은 이 날수가 지나면 다시 보자고 알린다.
const revisitDays = 3;

enum LeafState { healthy, warning, unknown }

/// 가장 최근 진단이 있는 기록으로 잎 상태를 정한다. [entries]는 최신순이다.
LeafState leafState(List<JsonMap> entries) {
  for (final entry in entries) {
    final guarded = object(object(entry['prediction'])?['guarded']);
    if (guarded == null) continue;
    final label = object(guarded['first'])?['label'] as String?;
    if (guarded['status'] != 'shown' || label == null) return LeafState.unknown;
    return label.toLowerCase().endsWith('healthy')
        ? LeafState.healthy
        : LeafState.warning;
  }
  return LeafState.unknown;
}

int daysSince(String day, DateTime now) {
  final then = DateTime.parse(day);
  return DateTime.utc(now.year, now.month, now.day)
      .difference(DateTime.utc(then.year, then.month, then.day))
      .inDays;
}

bool needsRevisit(LeafState state, String lastDay, DateTime now) =>
    state != LeafState.healthy && daysSince(lastDay, now) >= revisitDays;

String ago(int days) => days <= 0
    ? '오늘'
    : days == 1
        ? '어제'
        : '$days일 전';

class _Crop {
  const _Crop(this.leaf, this.state, this.photoVisit);
  final JsonMap leaf;
  final LeafState state;
  final String? photoVisit;
}

class MyCrops extends StatefulWidget {
  const MyCrops({super.key, required this.api, required this.onCapture});
  final JournalApi api;
  final VoidCallback onCapture;
  @override
  State<MyCrops> createState() => _MyCropsState();
}

class _MyCropsState extends State<MyCrops> {
  bool loading = true, signedIn = false;
  String error = '';
  List<_Crop> crops = [];
  List<JsonMap> leaves = [], places = [], farms = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final account = await widget.api.signedIn();
      var items = <_Crop>[];
      if (account) {
        final lists = await Future.wait([
          widget.api.json('GET', 'leaves'),
          widget.api.json('GET', 'places'),
          widget.api.json('GET', 'farms'),
        ]);
        leaves = objects(lists[0]);
        places = objects(lists[1]);
        farms = objects(lists[2]['farms']);
        items = await Future.wait(leaves.map((leaf) async {
          final detail =
              object(await widget.api.json('GET', 'leaves/${leaf['id']}'));
          final entries = objects(detail?['entries']);
          final withPhoto = entries.where((e) => e['media'] != null);
          return _Crop(leaf, leafState(entries),
              withPhoto.isEmpty ? null : withPhoto.first['id'] as String);
        }));
      }
      if (!mounted) return;
      setState(() {
        signedIn = account;
        crops = items;
        loading = false;
        error = '';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          error = e.toString();
        });
      }
    }
  }

  Future<void> open(Widget page) async {
    await Navigator.push<Object?>(
      context,
      MaterialPageRoute(builder: (_) => page),
    );
    if (mounted) await load();
  }

  /// 지난 진단, 장소, 로그아웃은 기존 일지 화면에서 다룬다.
  Future<void> openAll() => open(Scaffold(
        appBar: AppBar(title: const Text('전체 기록')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [JournalHome(api: widget.api)],
          ),
        ),
      ));

  Future<void> openLogin() => open(LoginPage(api: widget.api));

  Future<void> openLeaf(String id) => open(JournalDetail(
        api: widget.api,
        leafId: id,
        farms: farms,
        places: places,
        leaves: leaves,
      ));

  Future<void> addCrop() => open(VisitEditor(
        api: widget.api,
        farms: farms,
        places: places,
        leaves: leaves,
      ));

  @override
  Widget build(BuildContext context) {
    if (loading) return const LinearProgressIndicator();
    final now = DateTime.now();
    final due = crops
        .where(
            (c) => needsRevisit(c.state, c.leaf['last_day'] as String, now))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeading('내 작물', '잎의 변화를 이어서 살펴보세요.'),
        const SizedBox(height: 16),
        if (error.isNotEmpty) ...[
          Text(error),
          TextButton(onPressed: load, child: const Text('다시 연결')),
        ],
        if (!signedIn) ...[
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.lock_outline_rounded, size: 34, color: accent),
                const SizedBox(height: 10),
                const Text('내 작물은 로그인 후에 쓸 수 있어요',
                    style: sectionHeading, textAlign: TextAlign.center),
                const SizedBox(height: 6),
                const Text('작물별 사진을 모으고, 며칠 뒤 달라진 점을 비교해요.',
                    style: secondaryText, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                PressScale(
                  child: FilledButton(
                    onPressed: openLogin,
                    child: const Text('로그인하고 시작하기'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: widget.onCapture,
            child: const Text('저장 없이 진단만 해보기'),
          ),
        ] else ...[
          if (due.isNotEmpty) ...[
            Material(
              color: const Color(0xfffaece7),
              borderRadius: BorderRadius.circular(16),
              child: ListTile(
                title: Text('오늘 다시 볼 잎 ${due.length}개',
                    style: sectionHeading),
                subtitle: Text(due.first.leaf['name'] as String),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openLeaf(due.first.leaf['id'] as String),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (crops.isEmpty)
            const Panel(child: Text('아직 저장한 작물이 없어요. 첫 잎을 촬영해 보세요.')),
          for (final c in crops) ...[
            _CropCard(
              api: widget.api,
              crop: c,
              days: daysSince(c.leaf['last_day'] as String, now),
              onTap: () => openLeaf(c.leaf['id'] as String),
            ),
            const SizedBox(height: 10),
          ],
          OutlinedButton.icon(
            onPressed: addCrop,
            icon: const Icon(Icons.add),
            label: const Text('작물 추가'),
          ),
          TextButton(
              onPressed: openAll, child: const Text('지난 진단 · 장소 · 로그아웃')),
        ],
      ],
    );
  }
}

class _CropCard extends StatelessWidget {
  const _CropCard({
    required this.api,
    required this.crop,
    required this.days,
    required this.onTap,
  });
  final JournalApi api;
  final _Crop crop;
  final int days;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (crop.state) {
      LeafState.healthy => ('정상', accent),
      LeafState.warning => ('주의', const Color(0xff993c1d)),
      LeafState.unknown => ('확인 필요', muted),
    };
    final visit = crop.photoVisit;
    return PressScale(
        child: Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: edge),
        borderRadius: BorderRadius.circular(16),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        leading: SizedBox(
          width: 56,
          height: 56,
          child: visit == null
              ? const Icon(Icons.eco_outlined, color: muted)
              : PrivatePicture(
                  api: api,
                  id: visit,
                  label: '${crop.leaf['name']} 최근 사진',
                  height: 56,
                ),
        ),
        title: Text(crop.leaf['name'] as String, style: sectionHeading),
        subtitle: Text('$label · ${ago(days)}', style: TextStyle(color: color)),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    ));
  }
}
