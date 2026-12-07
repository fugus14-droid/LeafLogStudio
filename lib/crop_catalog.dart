// Keep Material available on the supported older Flutter SDKs.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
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
              if (photoAsset.isNotEmpty)
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('대표 사진', style: sectionHeading),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.asset(
                          photoAsset,
                          height: 280,
                          fit: BoxFit.contain,
                          semanticLabel: '${entry['name']} 대표 사진',
                        ),
                      ),
                      const SizedBox(height: 8),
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
                ),
              const SizedBox(height: 12),
              CarePanel(object(entry['guide'])!),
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
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageHeading('병해 도감', '작물을 골라 대표 증상과 관리 방법을 확인하세요.'),
          for (final crop in entries.map((e) => e['crop']).toSet())
            ExpansionTile(
              title: Text(crop as String),
              children: [
                for (final e in entries.where((v) => v['crop'] == crop))
                  ListTile(
                    title: Text(e['name'] as String),
                    onTap: () => openEntry(context, e),
                  ),
              ],
            ),
        ],
      );
    },
  );
}
