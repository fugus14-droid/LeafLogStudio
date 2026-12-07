// Keep Material available on the supported older Flutter SDKs.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import 'camera_native.dart' if (dart.library.js_interop) 'camera_web.dart';
import 'journal_client.dart';
import 'results.dart';

InputDecoration formLabel(String text) => InputDecoration(
      labelText: text,
      border: const OutlineInputBorder(),
      filled: true,
      fillColor: Colors.white,
    );

List<JsonMap> farmsForCrop(List<JsonMap> farms, String crop) {
  if (crop.isEmpty) return List.of(farms);
  final matching = <JsonMap>[];
  for (final farm in farms) {
    final units = objects(farm['units']).where((unit) {
      final supported = unit['supported_crops'];
      return supported is List && supported.contains(crop);
    }).toList();
    if (units.isNotEmpty) matching.add({...farm, 'units': units});
  }
  return matching;
}

Future<DateTime?> chooseDay(BuildContext context, DateTime value) =>
    showDatePicker(
      context: context,
      initialDate: value,
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
    );

class PlaceEditor extends StatefulWidget {
  const PlaceEditor({super.key, required this.api, required this.farms});
  final JournalApi api;
  final List<JsonMap> farms;
  @override
  State<PlaceEditor> createState() => _PlaceEditorState();
}

class _PlaceEditorState extends State<PlaceEditor> {
  late String farm =
      widget.farms.isEmpty ? '' : widget.farms.first['id'] as String;
  String unit = '', error = '';
  bool busy = false;
  final alias = TextEditingController();
  @override
  void dispose() {
    alias.dispose();
    super.dispose();
  }

  Future<void> chooseUnit(JsonMap f) async {
    final answer = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _UnitPicker(farm: f),
    );
    if (mounted && answer != null) setState(() => unit = answer);
  }

  Future<void> save() async {
    if (busy || unit.isEmpty) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final res = await widget.api.json('POST', 'places', {
        'farm': farm,
        'unit': unit,
        'alias': alias.text.trim(),
      });
      if (mounted) Navigator.pop(context, res['id'] as String);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.farms.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('내 관찰 장소 등록')),
        body: const SafeArea(
          child: Padding(
            padding: EdgeInsets.all(20),
            child: Text('현재 지원 작물의 재배를 확인한 전남대 실습시설이 없어요.'),
          ),
        ),
      );
    }
    final f = widget.farms.firstWhere((x) => x['id'] == farm);
    final units = objects(f['units']);
    final selected = units.where((x) => x['id'] == unit).firstOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('내 관찰 장소 등록')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const Text('전남대 농업실습교육원', style: sectionHeading),
                const SizedBox(height: 4),
                const Text('학교 시설표에 앱 지원 작물이 적힌 곳에서 골라 주세요.',
                    style: secondaryText),
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  initialValue: farm,
                  decoration: formLabel('실습장'),
                  items: [
                    for (final item in widget.farms)
                      DropdownMenuItem(
                        value: item['id'] as String,
                        child: Text(item['name'] as String),
                      ),
                  ],
                  onChanged: busy
                      ? null
                      : (v) => setState(() {
                            farm = v!;
                            unit = '';
                          }),
                ),
                const SizedBox(height: 8),
                Text(f['address'] as String, style: secondaryText),
                TextButton(
                  onPressed: () =>
                      launchUrl(Uri.parse(f['directions'] as String)),
                  child: const Text('실습장 찾아오는 길'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: busy ? null : () => chooseUnit(f),
                  icon: const Icon(Icons.search),
                  label: Text(
                    selected == null ? '시설·포장 선택' : selected['name'] as String,
                  ),
                ),
                if (selected != null)
                  Text(
                    [
                      selected['code'],
                      '앱 지원 작물 ${(selected['supported_crops'] as List).join(', ')}',
                    ].where((v) => v is String && v.isNotEmpty).join(' · '),
                    style: secondaryText,
                  ),
                const SizedBox(height: 16),
                TextField(
                  controller: alias,
                  enabled: !busy,
                  maxLength: 80,
                  decoration: formLabel('세부 위치 (선택)')
                      .copyWith(hintText: '예: 입구 왼쪽 두 번째 이랑'),
                ),
                TextButton(
                  onPressed: () => launchUrl(Uri.parse(f['source'] as String)),
                  child: const Text('학교 공식 시설 목록 보기'),
                ),
                if (error.isNotEmpty) Text(error),
                FilledButton(
                  onPressed: busy || selected == null ? null : save,
                  child: Text(busy ? '저장 중…' : '내 장소로 등록'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UnitPicker extends StatefulWidget {
  const _UnitPicker({required this.farm});
  final JsonMap farm;
  @override
  State<_UnitPicker> createState() => _UnitPickerState();
}

class _UnitPickerState extends State<_UnitPicker> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final list = objects(widget.farm['units'])
        .where(
          (e) => [
            e['name'],
            e['code'],
            e['group'],
            e['note'],
          ].join(' ').toLowerCase().contains(query.trim().toLowerCase()),
        )
        .toList();
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .64,
        child: Column(
          children: [
            TextField(
              decoration: formLabel('시설명·작물·관리번호 검색'),
              onChanged: (v) => setState(() => query = v),
            ),
            Expanded(
              child: ListView(
                children: [
                  if (list.isEmpty)
                    const ListTile(title: Text('일치하는 시설이 없어요.')),
                  for (final u in list)
                    ListTile(
                      title: Text(u['name'] as String),
                      subtitle: Text(
                        [
                          u['group'],
                          u['code'],
                          '학교 표기 ${u['note']}',
                        ].where((e) => e is String && e.isNotEmpty).join(' · '),
                      ),
                      onTap: () => Navigator.pop(context, u['id'] as String),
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

class VisitEditor extends StatefulWidget {
  const VisitEditor({
    super.key,
    required this.api,
    required this.farms,
    required this.places,
    required this.leaves,
    this.leafId,
    this.photo,
  });
  final JournalApi api;
  final List<JsonMap> farms, places, leaves;
  final String? leafId;
  final JournalPhoto? photo;
  @override
  State<VisitEditor> createState() => _VisitEditorState();
}

class _VisitEditorState extends State<VisitEditor> {
  final name = TextEditingController(),
      crop = TextEditingController(),
      memo = TextEditingController(),
      placeAlias = TextEditingController();
  late List<JsonMap> places;
  late String selectedLeaf, place;
  late JournalPhoto? picture;
  DateTime day = DateTime.now();
  String error = '';
  bool busy = false;
  final keyForSave = submissionKey();
  @override
  void initState() {
    super.initState();
    places = List.of(widget.places);
    selectedLeaf = widget.leafId ?? '';
    place = places.isEmpty ? '' : places.first['id'] as String;
    picture = widget.photo;
    crop.text = picture?.crop ?? '';
  }

  @override
  void dispose() {
    name.dispose();
    crop.dispose();
    memo.dispose();
    placeAlias.dispose();
    super.dispose();
  }

  Future<void> addPlace() async {
    final availableFarms = farmsForCrop(widget.farms, crop.text.trim());
    final id = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => PlaceEditor(api: widget.api, farms: availableFarms),
      ),
    );
    if (id == null || !mounted) return;
    try {
      final updated = objects(await widget.api.json('GET', 'places'));
      if (mounted)
        setState(() {
          places = updated;
          place = id;
          error = '';
        });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<void> pick(bool camera) async {
    try {
      final file = camera
          ? await capturePhoto(context)
          : await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null) return;
      if (await file.length() > 10 * 1024 * 1024)
        throw const JournalFailure('10 MiB 이하의 사진을 선택해 주세요.');
      final bytes = await file.readAsBytes();
      if (mounted)
        setState(() {
          picture = JournalPhoto(bytes, file.name);
          error = '';
        });
    } catch (e) {
      if (mounted)
        setState(
          () => error =
              e is JournalFailure ? e.message : '사진을 열 수 없어요. 앨범에서 다시 선택해 주세요.',
        );
    }
  }

  Future<void> save() async {
    if (busy) return;
    if (selectedLeaf.isEmpty && name.text.trim().isEmpty) {
      setState(() => error = '잎 이름을 입력해 주세요.');
      return;
    }
    if (picture == null && memo.text.trim().isEmpty) {
      setState(() => error = '사진이나 오늘의 관찰 메모를 추가해 주세요.');
      return;
    }
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final r = await widget.api.save({
        'request_key': keyForSave,
        'day': localDay(day),
        'memo': memo.text.trim(),
        'leaf_id': selectedLeaf,
        'place_id': place,
        'place_alias': placeAlias.text.trim(),
        'name': name.text.trim(),
        'crop': crop.text.trim(),
        'receipt': picture?.receipt ?? '',
      }, picture);
      if (mounted) Navigator.pop(context, r['leaf_id'] as String);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pic = picture;
    return Scaffold(
      appBar: AppBar(title: const Text('관찰 일지 쓰기')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                DropdownButtonFormField<String>(
                  initialValue: selectedLeaf,
                  isExpanded: true,
                  decoration: formLabel('관찰할 잎'),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('새 잎으로 기록')),
                    for (final l in widget.leaves)
                      DropdownMenuItem(
                        value: l['id'] as String,
                        child: Text(
                          '${l['name']} · ${l['location']}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged:
                      busy ? null : (v) => setState(() => selectedLeaf = v!),
                ),
                const SizedBox(height: 12),
                if (selectedLeaf.isEmpty) ...[
                  DropdownButtonFormField<String>(
                    key: ValueKey(place),
                    initialValue: place,
                    isExpanded: true,
                    decoration: formLabel('장소 (선택)'),
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('장소 미지정'),
                      ),
                      for (final p in places)
                        DropdownMenuItem(
                          value: p['id'] as String,
                          child: Text(
                            p['title'] as String,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged:
                        busy ? null : (v) => setState(() => place = v ?? ''),
                  ),
                  TextButton.icon(
                    onPressed: busy ? null : addPlace,
                    icon: const Icon(Icons.add_location_alt_outlined),
                    label: const Text('전남대 관찰 장소 등록'),
                  ),
                  if (place.isEmpty)
                    TextField(
                      controller: placeAlias,
                      maxLength: 80,
                      enabled: !busy,
                      decoration: formLabel('내 장소 별명 (선택)')
                          .copyWith(hintText: '예: 입구 왼쪽 딸기밭'),
                    ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => setState(() {
                              place = '';
                              placeAlias.clear();
                            }),
                    child: const Text('지금은 건너뛰기'),
                  ),
                  TextField(
                    controller: name,
                    maxLength: 80,
                    enabled: !busy,
                    decoration:
                        formLabel('잎 이름').copyWith(hintText: '예: 입구 쪽 딸기 3번 잎'),
                  ),
                  TextField(
                    controller: crop,
                    maxLength: 48,
                    enabled: !busy,
                    decoration: formLabel('작물 이름 (선택)'),
                  ),
                ],
                OutlinedButton.icon(
                  onPressed: busy
                      ? null
                      : () async {
                          final d = await chooseDay(context, day);
                          if (d != null && mounted) setState(() => day = d);
                        },
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text('관찰일  ${localDay(day)}'),
                ),
                const SizedBox(height: 14),
                if (pic != null) ...[
                  Picture(bytes: pic.bytes, label: '이번 관찰 사진', height: 170),
                  if (pic.receipt.isNotEmpty)
                    const Text('방금 받은 모델 판정도 함께 기록해요.', style: caption),
                  if (pic.hasDiagnosis && pic.receipt.isEmpty)
                    const Text('진단 결과를 확인할 수 없어 사진과 메모만 저장해요.', style: caption),
                ],
                Wrap(
                  spacing: 10,
                  children: [
                    TextButton.icon(
                      onPressed: busy ? null : () => pick(true),
                      icon: const Icon(Icons.camera_alt_outlined),
                      label: const Text('촬영'),
                    ),
                    TextButton.icon(
                      onPressed: busy ? null : () => pick(false),
                      icon: const Icon(Icons.photo_outlined),
                      label: Text(pic == null ? '사진 선택' : '사진 변경'),
                    ),
                  ],
                ),
                TextField(
                  controller: memo,
                  maxLength: 2000,
                  maxLines: 3,
                  enabled: !busy,
                  decoration: formLabel('오늘의 관찰 메모')
                      .copyWith(hintText: '예: 잎 가장자리의 반점이 어제와 비슷해요.'),
                ),
                const Text('저장하면 이 계정의 개인 일지에서 다시 볼 수 있어요.', style: caption),
                if (error.isNotEmpty)
                  Text(error, style: const TextStyle(color: Colors.brown)),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: busy ? null : save,
                  child: Text(busy ? '저장 중…' : '내 일지에 저장'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
