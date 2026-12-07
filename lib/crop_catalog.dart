// Keep Material available on the supported older Flutter SDKs.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:url_launcher/url_launcher.dart';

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
          .where((e) => chosenCrop == null || e['crop'] == chosenCrop)
          .toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageHeading('병해 도감', '사진을 보고 비슷한 증상을 골라 보세요.'),
          const SizedBox(height: 14),
          // 한 줄로 두고 옆으로 민다. PC 시연에서도 마우스로 끌 수 있게 한다.
          ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final crop in <String?>[null, ...crops])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(crop ?? '전체'),
                        selected: chosenCrop == crop,
                        onSelected: (_) => setState(() => chosenCrop = crop),
                      ),
                    ),
                ],
              ),
            ),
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
    return Material(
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
    );
  }
}
