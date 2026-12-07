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

  Future<void> openFilter(Set<String> crops) => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => StatefulBuilder(
          builder: (sheet, refresh) {
            void pick(VoidCallback change) {
              setState(change);
              refresh(() {});
            }

            return SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('작물', style: sectionHeading),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final crop in <String?>[null, ...crops])
                          ChoiceChip(
                            label: Text(crop ?? '전체'),
                            selected: chosenCrop == crop,
                            onSelected: (_) => pick(() => chosenCrop = crop),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Text('종류', style: sectionHeading),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final (value, name) in const [
                          (null, '전체'),
                          (false, '병해'),
                          (true, '정상'),
                        ])
                          ChoiceChip(
                            label: Text(name),
                            selected: chosenHealthy == value,
                            onSelected: (_) =>
                                pick(() => chosenHealthy = value),
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: () => Navigator.pop(sheet),
                      child: const Text('결과 보기'),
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
      final crops = entries.map((e) => e['crop'] as String).toSet();
      final visible = entries
          .where((e) =>
              (chosenCrop == null || e['crop'] == chosenCrop) &&
              (chosenHealthy == null ||
                  (object(e['guide'])?['kind'] == 'healthy') == chosenHealthy))
          .toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageHeading('병해 도감', '사진을 보고 비슷한 증상을 골라 보세요.'),
          const SizedBox(height: 14),
          Row(
            children: [
              PressScale(
                child: OutlinedButton.icon(
                  onPressed: () => openFilter(crops),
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
