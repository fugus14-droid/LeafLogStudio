// Keep Material available on the supported older Flutter SDKs.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'motion.dart';
import 'results.dart';
import 'journal_client.dart';

class CropCatalog extends StatefulWidget {
  const CropCatalog({super.key, required this.api, this.initialLabel});
  final JournalApi api;
  final String? initialLabel;
  @override
  State<CropCatalog> createState() => _CropCatalogState();
}

class _CropCatalogState extends State<CropCatalog> {
  late Future<List<JsonMap>> catalog;
  bool openedInitial = false;
  String? chosenCrop;
  bool? chosenHealthy;

  bool matches(JsonMap e) =>
      (chosenCrop == null || e['crop'] == chosenCrop) &&
      (chosenHealthy == null || isHealthy(e) == chosenHealthy);

  static bool isHealthy(JsonMap e) => object(e['guide'])?['kind'] == 'healthy';

  Future<void> openFilter(List<JsonMap> entries) => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        builder: (_) => StatefulBuilder(
          builder: (sheet, refresh) {
            void pick(VoidCallback change) {
              setState(change);
              refresh(() {});
            }

            final count = entries.where(matches).length;
            return SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _TypeSwitch(
                      value: chosenHealthy,
                      onChanged: (value) => pick(() => chosenHealthy = value),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        const Text('작물', style: sectionHeading),
                        const Spacer(),
                        TextButton(
                          onPressed: chosenCrop == null && chosenHealthy == null
                              ? null
                              : () => pick(() {
                                    chosenCrop = null;
                                    chosenHealthy = null;
                                  }),
                          child: const Text('초기화'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final crop
                            in entries.map((e) => e['crop'] as String).toSet())
                          _CropPill(
                            name: crop,
                            selected: chosenCrop == crop,
                            // 한 번 더 누르면 선택을 풀어 모든 작물을 본다.
                            onTap: () => pick(() =>
                                chosenCrop = chosenCrop == crop ? null : crop),
                          ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    PressScale(
                      child: FilledButton(
                        onPressed: () => Navigator.pop(sheet),
                        child: Text(count == 0 ? '맞는 항목이 없어요' : '$count개 보기'),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );

  @override
  void initState() {
    super.initState();
    catalog = load();
  }

  Future<List<JsonMap>> load() async =>
      objects(await widget.api.json('GET', 'catalog'));

  void openEntry(BuildContext context, JsonMap entry) {
    final photoAsset = entry['photo_asset'] as String? ?? '';
    final sourceUrl = entry['photo_source_url'] as String? ?? '';
    final attribution = entry['photo_attribution'] as String? ?? '';
    final license = entry['photo_license'] as String? ?? '';
    final licenseUrl = entry['photo_license_url'] as String? ?? '';
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(entry['name'] as String)),
          body: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              if (photoAsset.isNotEmpty) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Image.asset(
                    photoAsset,
                    height: 240,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    semanticLabel: '${entry['name']} 대표 사진',
                  ),
                ),
                const SizedBox(height: 12),
              ],
              CarePanel(object(entry['guide'])!),
              if (photoAsset.isNotEmpty)
                ExpansionTile(
                  title: const Text('사진 출처', style: secondaryText),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (attribution.isNotEmpty)
                      Text(attribution, style: secondaryText),
                    Wrap(
                      spacing: 8,
                      children: [
                        if (sourceUrl.isNotEmpty)
                          TextButton(
                            onPressed: () => launchUrl(Uri.parse(sourceUrl)),
                            child: const Text('사진 원본'),
                          ),
                        if (license.isNotEmpty)
                          TextButton(
                            onPressed: licenseUrl.isEmpty
                                ? null
                                : () => launchUrl(Uri.parse(licenseUrl)),
                            child: Text(license),
                          ),
                      ],
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<JsonMap>>(
    future: catalog,
    builder: (_, snap) {
      if (snap.hasError)
        return TextButton(
          onPressed: () => setState(() => catalog = load()),
          child: const Text('도감 다시 불러오기'),
        );
      if (!snap.hasData) return const LinearProgressIndicator();
      final entries = snap.data!;
      final selected = entries.where((e) => e['label'] == widget.initialLabel);
      if (!openedInitial && selected.isNotEmpty) {
        openedInitial = true;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => openEntry(context, selected.first),
        );
      }
      // 병해를 먼저, 정상 잎은 뒤에 보여준다.
      final visible = [
        ...entries.where((e) => matches(e) && !isHealthy(e)),
        ...entries.where((e) => matches(e) && isHealthy(e)),
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageHeading('병해 도감', '사진을 보고 비슷한 증상을 골라 보세요.'),
          const SizedBox(height: 14),
          Row(
            children: [
              PressScale(
                child: OutlinedButton.icon(
                  onPressed: () => openFilter(entries),
                  icon: const Icon(Icons.tune_rounded, size: 19),
                  label: const Text('필터'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Wrap(
                  spacing: 8,
                  children: [
                    if (chosenCrop case final crop?)
                      InputChip(
                        label: Text(crop),
                        onDeleted: () => setState(() => chosenCrop = null),
                      ),
                    if (chosenHealthy case final healthy?)
                      InputChip(
                        label: Text(healthy ? '정상' : '병해'),
                        onDeleted: () => setState(() => chosenHealthy = null),
                      ),
                  ],
                ),
              ),
              Text('${visible.length}개', style: secondaryText),
            ],
          ),
          if (visible.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: Text('조건에 맞는 항목이 없어요.', style: secondaryText),
            ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 520 ? 3 : 2;
              final width =
                  (constraints.maxWidth - 12 * (columns - 1)) / columns;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final e in visible)
                    SizedBox(
                      width: width.floorToDouble(),
                      child: _EntryCard(e, onTap: () => openEntry(context, e)),
                    ),
                ],
              );
            },
          ),
        ],
      );
    },
  );
}

class _EntryCard extends StatelessWidget {
  const _EntryCard(this.entry, {required this.onTap});
  final JsonMap entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final healthy = object(entry['guide'])?['kind'] == 'healthy';
    final photo = entry['photo_asset'] as String? ?? '';
    // 카드에서는 괄호 안 영문명을 빼고 보여준다.
    final name =
        (entry['name'] as String).replaceAll(RegExp(r'\s*\([^)]*\)'), '');
    return PressScale(
        child: Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: edge),
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: photo.isEmpty
                  ? const Icon(Icons.eco_outlined, color: muted)
                  : Image.asset(photo, fit: BoxFit.cover),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    healthy ? '정상' : '병해',
                    style: TextStyle(
                      fontSize: 12,
                      color: healthy ? accent : const Color(0xff993c1d),
                    ),
                  ),
                  SizedBox(
                    height: 40,
                    child: Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: ink,
                        fontSize: 14,
                        height: 1.35,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ));
  }
}

class _CropPill extends StatelessWidget {
  const _CropPill({
    required this.name,
    required this.selected,
    required this.onTap,
  });
  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        child: PressScale(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
              decoration: BoxDecoration(
                color: selected ? accent : Colors.white,
                border: Border.all(color: selected ? accent : edge),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                name,
                style: TextStyle(color: selected ? Colors.white : ink),
              ),
            ),
          ),
        ),
      );
}

/// 선택 표시가 옆으로 미끄러지는 3칸 전환.
class _TypeSwitch extends StatelessWidget {
  const _TypeSwitch({required this.value, required this.onChanged});
  final bool? value;
  final ValueChanged<bool?> onChanged;

  @override
  Widget build(BuildContext context) {
    const options = <(bool?, String)>[(null, '전체'), (false, '병해'), (true, '정상')];
    final index = options.indexWhere((o) => o.$1 == value);
    return Container(
      height: 46,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xffe4ece8),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment(index - 1.0, 0),
            child: FractionallySizedBox(
              widthFactor: 1 / 3,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(11),
                ),
              ),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (option, name) in options)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: value == option,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onChanged(option),
                      child: Center(
                        child: Text(
                          name,
                          style: TextStyle(
                            color: value == option ? ink : muted,
                            fontWeight: value == option
                                ? FontWeight.w700
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
