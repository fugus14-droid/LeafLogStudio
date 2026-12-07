import 'dart:typed_data';

// Keep Material available on the supported older Flutter SDKs.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'journal_client.dart';
import 'journal_editor.dart';
import 'motion.dart';
import 'salpimi.dart';
import 'results.dart';

const changes = ['좋아짐', '비슷', '번짐'];
final _changeTag = RegExp(r'^\[변화: ([^\]]+)\]\s*');

/// 사용자가 고른 변화는 서버 구조를 바꾸지 않고 메모 앞머리에 남긴다.
String? changeOf(String memo) => _changeTag.firstMatch(memo)?.group(1);

String withChange(String memo, String change) {
  final text = '[변화: $change] ${memo.replaceFirst(_changeTag, '')}'.trim();
  return text.length > 2000 ? text.substring(0, 2000) : text;
}

class JournalHome extends StatefulWidget {
  const JournalHome({super.key, required this.api, this.draft});
  final JournalApi api;
  final JournalPhoto? draft;
  @override
  State<JournalHome> createState() => _JournalHomeState();
}

class _JournalHomeState extends State<JournalHome> {
  String? email;
  String error = '';
  bool loading = true, pending = true;
  List<JsonMap> leaves = [], places = [], farms = [], diagnoses = [];
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = '';
    });
    try {
      final me = await widget.api.json('GET', 'me');
      final account = me['email'] as String?;
      List<JsonMap> l = [], p = [], f = [];
      List<JsonMap> d = [];
      if (account != null) {
        final v = await Future.wait([
          widget.api.json('GET', 'leaves'),
          widget.api.json('GET', 'places'),
          widget.api.json('GET', 'farms'),
          widget.api.json('GET', 'diagnoses'),
        ]);
        l = objects(v[0]);
        p = objects(v[1]);
        f = objects(v[2]['farms']);
        d = objects(v[3]);
      }
      if (!mounted) return;
      setState(() {
        email = account;
        leaves = l;
        places = p;
        farms = f;
        diagnoses = d;
        loading = false;
      });
      if (account != null && pending && widget.draft != null) {
        pending = false;
        await edit(photo: widget.draft);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = e.toString();
        if (e is JournalFailure && e.status == 401) {
          email = null;
          leaves = [];
          places = [];
          diagnoses = [];
        }
      });
    }
  }

  Future<void> edit({String? leafId, JournalPhoto? photo}) async {
    final saved = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => VisitEditor(
          api: widget.api,
          farms: farms,
          places: places,
          leaves: leaves,
          leafId: leafId,
          photo: photo,
        ),
      ),
    );
    if (saved == null || !mounted) return;
    await load();
    if (mounted && email != null) await detail(saved);
  }

  Future<void> detail(String id) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => JournalDetail(
          api: widget.api,
          leafId: id,
          farms: farms,
          places: places,
          leaves: leaves,
        ),
      ),
    );
    if (mounted) await load();
  }

  Future<void> openDiagnosis(JsonMap record) async {
    try {
      final id = record['id'] as String;
      final bytes = await widget.api.diagnosisPhoto(id);
      if (!mounted) return;
      final prediction = object(record['prediction']) ?? <String, dynamic>{};
      final guarded = object(prediction['guarded']) ?? <String, dynamic>{};
      final first = object(guarded['first']);
      final draft = JournalPhoto(
        bytes,
        'diagnosis-$id.jpg',
        crop: first?['crop'] as String? ?? '',
        receipt: record['receipt'] as String? ?? '',
        hasDiagnosis: true,
      );
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => DiagnosisHistoryDetail(
            record: record,
            photo: bytes,
            onAddToDiary: () {
              Navigator.pop(context);
              edit(photo: draft);
            },
          ),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<void> addPlace() async {
    final id = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => PlaceEditor(api: widget.api, farms: farms),
      ),
    );
    if (mounted && id != null) await load();
  }

  Future<void> logout() async {
    try {
      await widget.api.json('POST', 'logout');
      if (!mounted) return;
      imageCache.clear();
      imageCache.clearLiveImages();
      setState(() {
        email = null;
        leaves = [];
        places = [];
        diagnoses = [];
        error = '';
      });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading)
      return const LinearProgressIndicator(semanticsLabel: '관찰 일지 불러오는 중');
    if (email == null)
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error.isNotEmpty) ...[
            Text(error),
            TextButton(onPressed: load, child: const Text('다시 연결')),
          ],
          AccountGate(
            api: widget.api,
            after: load,
            hasDraft: widget.draft != null,
          ),
        ],
      );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeading('내 관찰 일지', '전남대 실습장에서 기록한 잎을 다시 살펴보세요.'),
        Row(
          children: [
            Expanded(child: Text(email!, style: secondaryText)),
            TextButton(onPressed: logout, child: const Text('로그아웃')),
          ],
        ),
        if (error.isNotEmpty) Text(error),
        FilledButton.icon(
          onPressed: () => edit(photo: widget.draft),
          icon: const Icon(Icons.edit_outlined),
          label: Text(widget.draft == null ? '관찰 일지 쓰기' : '이 잎 기록하기'),
        ),
        const SizedBox(height: 18),
        Text('내 진단 기록 ${diagnoses.length}건', style: sectionHeading),
        const SizedBox(height: 8),
        if (diagnoses.isEmpty)
          const Panel(
            child: Text('로그인 중에 완료한 진단은 관찰 일지와 별도로 여기에 남아요.'),
          ),
        for (final d in diagnoses)
          Card(
            child: ListTile(
              title: Text(_diagnosisSummary(d)),
              subtitle: Text(_diagnosisDay(d)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openDiagnosis(d),
            ),
          ),
        const SizedBox(height: 20),
        Text('내 관찰 일지 · 잎 ${leaves.length}개', style: sectionHeading),
        const SizedBox(height: 8),
        if (leaves.isEmpty)
          const Panel(child: Text('오늘 본 잎에 이름을 붙이고 첫 기록을 남겨 보세요.')),
        for (final l in leaves)
          Card(
            child: ListTile(
              title: Text(l['name'] as String),
              subtitle: Text(
                '${l['location']}\n${l['last_day']} · 기록 ${l['visits']}회',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => detail(l['id'] as String),
            ),
          ),
        const SizedBox(height: 20),
        const Text('내 관찰 장소', style: sectionHeading),
        for (final p in places)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.place_outlined),
            title: Text(p['title'] as String),
          ),
        OutlinedButton.icon(
          onPressed: addPlace,
          icon: const Icon(Icons.add_location_alt_outlined),
          label: const Text('전남대 관찰 장소 등록'),
        ),
      ],
    );
  }

  String _diagnosisDay(JsonMap record) {
    final created = record['created'];
    if (created is! int) return '진단 기록';
    final day = DateTime.fromMillisecondsSinceEpoch(created).toLocal();
    return '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')} · 진단 기록';
  }

  String _diagnosisSummary(JsonMap record) {
    final prediction = object(record['prediction']);
    final guarded = object(prediction?['guarded']);
    final first = object(guarded?['first']);
    if (guarded?['status'] == 'held') return '판정 보류 · ${guarded?['message'] ?? '다시 확인해 주세요.'}';
    return first?['name'] as String? ?? '진단 결과 확인';
  }
}

class AccountGate extends StatefulWidget {
  const AccountGate({
    super.key,
    required this.api,
    required this.after,
    required this.hasDraft,
  });
  final JournalApi api;
  final Future<void> Function() after;
  final bool hasDraft;
  @override
  State<AccountGate> createState() => _AccountGateState();
}

class _AccountGateState extends State<AccountGate> {
  final email = TextEditingController(), password = TextEditingController();
  bool registering = false, visible = false;
  ActionState state = ActionState.idle;
  bool get busy => state != ActionState.idle;
  String error = '';
  int failures = 0;
  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    if (email.text.trim().isEmpty || password.text.isEmpty) {
      setState(() {
        error = '이메일과 비밀번호를 입력해 주세요.';
        failures++;
      });
      return;
    }
    setState(() {
      state = ActionState.busy;
      error = '';
    });
    try {
      await widget.api.json('POST', registering ? 'register' : 'login', {
        'email': email.text.trim(),
        'password': password.text,
      });
      password.clear();
      if (!mounted) return;
      setState(() => state = ActionState.done);
      // 완료 표시를 잠깐 보여준 뒤 넘어간다.
      await Future<void>.delayed(const Duration(milliseconds: 650));
      if (mounted) await widget.after();
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e.toString();
          failures++;
        });
      }
    } finally {
      if (mounted) setState(() => state = ActionState.idle);
    }
  }

  InputDecoration field(String label, IconData icon) => InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, size: 21),
        filled: true,
        fillColor: Colors.white,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: edge),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: edge),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: accent, width: 2),
        ),
      );

  @override
  Widget build(BuildContext context) => AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Center(child: Salpimi(size: 92)),
            const SizedBox(height: 10),
            Text(
              registering ? '처음 오셨네요' : '다시 만나 반가워요',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 24, fontWeight: FontWeight.w700, color: ink),
            ),
            const SizedBox(height: 6),
            Text(
              widget.hasDraft
                  ? '로그인하면 방금 찍은 잎을 이어서 저장해요.'
                  : '내 작물의 사진과 변화를 모아 둘게요.',
              textAlign: TextAlign.center,
              style: secondaryText,
            ),
            const SizedBox(height: 20),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('로그인')),
                ButtonSegment(value: true, label: Text('회원가입')),
              ],
              selected: {registering},
              onSelectionChanged: busy
                  ? null
                  : (value) => setState(() {
                        registering = value.first;
                        error = '';
                        password.clear();
                      }),
            ),
            const SizedBox(height: 16),
            Shake(
              count: failures,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: email,
                    enabled: !busy,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    decoration: field('이메일', Icons.mail_outline_rounded),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: password,
                    enabled: !busy,
                    obscureText: !visible,
                    autofillHints: [
                      registering
                          ? AutofillHints.newPassword
                          : AutofillHints.password,
                    ],
                    onSubmitted: (_) => submit(),
                    decoration:
                        field('비밀번호', Icons.lock_outline_rounded).copyWith(
                      helperText: registering ? '8자 이상 · 공백 사용 가능' : null,
                      suffixIcon: IconButton(
                        tooltip: visible ? '비밀번호 가리기' : '비밀번호 보기',
                        onPressed: () => setState(() => visible = !visible),
                        icon: Icon(
                          visible
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              child: error.isEmpty
                  ? const SizedBox(width: double.infinity)
                  : Semantics(
                      liveRegion: true,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(error,
                            style: const TextStyle(color: Color(0xff993c1d))),
                      ),
                    ),
            ),
            const SizedBox(height: 18),
            ActionButton(
              state: state,
              label: registering ? '계정 만들기' : '로그인',
              busyLabel: '확인 중',
              doneLabel: registering ? '가입했어요' : '로그인됐어요',
              onPressed: submit,
            ),
          ],
        ),
      );
}

/// 로그인에 성공하면 이전 화면으로 돌아간다.
class LoginPage extends StatelessWidget {
  const LoginPage({super.key, required this.api});
  final JournalApi api;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(backgroundColor: paper),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  AccountGate(
                    api: api,
                    hasDraft: false,
                    after: () async => Navigator.pop(context),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

class PrivatePicture extends StatefulWidget {
  const PrivatePicture({
    super.key,
    required this.api,
    required this.id,
    required this.label,
    this.height = 160,
  });
  final JournalApi api;
  final String id, label;
  final double height;
  @override
  State<PrivatePicture> createState() => _PrivatePictureState();
}

class _PrivatePictureState extends State<PrivatePicture> {
  late Future<Uint8List> image;
  @override
  void initState() {
    super.initState();
    image = widget.api.photo(widget.id);
  }

  @override
  void didUpdateWidget(PrivatePicture old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) image = widget.api.photo(widget.id);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
        future: image,
        builder: (_, s) => s.hasData
            ? Picture(
                bytes: s.data!, label: widget.label, height: widget.height)
            : SizedBox(
                height: widget.height,
                child: Center(
                  child: s.hasError
                      ? TextButton(
                          onPressed: () => setState(
                              () => image = widget.api.photo(widget.id)),
                          child: const Text('사진 다시 열기'),
                        )
                      : const CircularProgressIndicator(),
                ),
              ),
      );
}

class JournalDetail extends StatefulWidget {
  const JournalDetail({
    super.key,
    required this.api,
    required this.leafId,
    required this.farms,
    required this.places,
    required this.leaves,
  });
  final JournalApi api;
  final String leafId;
  final List<JsonMap> farms, places, leaves;
  @override
  State<JournalDetail> createState() => _JournalDetailState();
}

class _JournalDetailState extends State<JournalDetail> {
  JsonMap? leaf;
  String error = '';
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final data = object(
        await widget.api.json('GET', 'leaves/${widget.leafId}'),
      );
      if (mounted)
        setState(() {
          leaf = data;
          error = '';
        });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<void> add() async {
    final id = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => VisitEditor(
          api: widget.api,
          farms: widget.farms,
          places: widget.places,
          leaves: widget.leaves,
          leafId: widget.leafId,
        ),
      ),
    );
    if (id != null && mounted) await load();
  }

  Future<void> markChange(JsonMap v, String change) async {
    try {
      await widget.api.json('PATCH', 'visits/${v['id']}', {
        'day': v['day'] as String,
        'memo': withChange(v['memo'] as String, change),
      });
      await load();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Widget changeCard(List<JsonMap> photos) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  for (final v in [photos[1], photos[0]])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: Column(
                          children: [
                            PrivatePicture(
                              key: ValueKey(v['id']),
                              api: widget.api,
                              id: v['id'] as String,
                              label: '${v['day']} 비교 사진',
                              height: 140,
                            ),
                            Text(v['day'] as String, style: caption),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              const Text('어떻게 달라졌나요?', style: sectionHeading),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final change in changes)
                    ChoiceChip(
                      label: Text(change),
                      selected: changeOf(photos[0]['memo'] as String) == change,
                      onSelected: (_) => markChange(photos[0], change),
                    ),
                ],
              ),
            ],
          ),
        ),
      );

  Future<void> edit(JsonMap v) async {
    String memo = v['memo'] as String;
    DateTime date = DateTime.parse(v['day'] as String);
    final answer = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (cx, update) => AlertDialog(
          title: const Text('관찰 기록 수정'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton(
                  onPressed: () async {
                    final d = await chooseDay(cx, date);
                    if (d != null && cx.mounted) update(() => date = d);
                  },
                  child: Text(localDay(date)),
                ),
                TextFormField(
                  initialValue: memo,
                  onChanged: (value) => memo = value,
                  maxLines: 3,
                  maxLength: 2000,
                  decoration: formLabel('관찰 메모'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('저장'),
            ),
          ],
        ),
      ),
    );
    if (answer != true || !mounted) return;
    try {
      await widget.api.json('PATCH', 'visits/${v['id']}', {
        'day': localDay(date),
        'memo': memo,
      });
      await load();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<void> remove(JsonMap v) async {
    final last = objects(leaf?['entries']).length == 1;
    final yes = await showDialog<bool>(
      context: context,
      builder: (cx) => AlertDialog(
        title: const Text('이 날짜의 기록을 삭제할까요?'),
        content: Text(
          last
              ? '마지막 기록이에요. 이 잎과 사진·메모를 삭제하고 등록한 장소는 보관해요.'
              : '선택한 날짜의 사진과 메모를 함께 삭제해요.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(cx),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(cx, true),
            child: const Text('기록 삭제'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await widget.api.json('DELETE', 'visits/${v['id']}');
      if (!mounted) return;
      if (last) {
        Navigator.pop(context);
      } else {
        await load();
      }
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = leaf;
    final entries = objects(l?['entries']);
    final photos = entries.where((v) => v['media'] != null).toList();
    return Scaffold(
      appBar: AppBar(title: Text(l?['name'] as String? ?? '잎 관찰 기록')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 710),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (error.isNotEmpty) ...[
                  Text(error),
                  TextButton(onPressed: load, child: const Text('다시 불러오기')),
                ],
                if (l == null && error.isEmpty) const LinearProgressIndicator(),
                if (l != null) ...[
                  PageHeading(
                    l['name'] as String,
                    [
                      l['location'],
                      l['crop'],
                    ].where((v) => v is String && v.isNotEmpty).join(' · '),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: add,
                    icon: const Icon(Icons.add_a_photo_outlined),
                    label: const Text('같은 잎 다시 찍기'),
                  ),
                  const SizedBox(height: 12),
                  if (photos.length > 1) changeCard(photos),
                  if (photos.length > 1)
                    OutlinedButton(
                      onPressed: () => Navigator.push<void>(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              CompareVisits(api: widget.api, entries: photos),
                        ),
                      ),
                      child: const Text('다른 날짜끼리 비교'),
                    )
                  else
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Text(
                        '사진을 두 번 기록하면 두 날짜를 비교할 수 있어요.',
                        style: caption,
                      ),
                    ),
                  for (final v in entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Panel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(v['day'] as String, style: sectionHeading),
                            if (v['media'] != null)
                              PrivatePicture(
                                api: widget.api,
                                id: v['id'] as String,
                                label: '${v['day']} 관찰 사진',
                              ),
                            if (v['prediction'] != null)
                              Text(_verdict(v), style: secondaryText),
                            if ((v['memo'] as String).isNotEmpty)
                              Text(v['memo'] as String),
                            Wrap(
                              children: [
                                TextButton(
                                  onPressed: () => edit(v),
                                  child: const Text('메모·날짜 수정'),
                                ),
                                TextButton(
                                  onPressed: () => remove(v),
                                  child: const Text('삭제'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _verdict(JsonMap v) {
    final p = object(v['prediction'])!,
        g = object(p['guarded'])!,
        first = object(g['first']);
    return g['status'] == 'shown' && first != null
        ? '${first['name']} · 모델 점수 ${percent(first['score'])}'
        : '판정 보류 · ${g['message'] ?? ''}';
  }
}

class DiagnosisHistoryDetail extends StatelessWidget {
  const DiagnosisHistoryDetail({
    super.key,
    required this.record,
    required this.photo,
    required this.onAddToDiary,
  });
  final JsonMap record;
  final Uint8List photo;
  final VoidCallback onAddToDiary;

  @override
  Widget build(BuildContext context) {
    final prediction = object(record['prediction']) ?? <String, dynamic>{};
    final guarded = object(prediction['guarded']) ?? <String, dynamic>{};
    return Scaffold(
      appBar: AppBar(title: const Text('내 진단 기록')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(_day(record), style: sectionHeading),
                const SizedBox(height: 12),
                Picture(bytes: photo, label: '진단 당시 사진', height: 260),
                const SizedBox(height: 12),
                DiagnosisCard(title: '당시 서버 판정', diagnosis: guarded),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: onAddToDiary,
                  child: const Text('관찰 일지에 추가'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _day(JsonMap value) {
    final created = value['created'];
    if (created is! int) return '진단 기록';
    final day = DateTime.fromMillisecondsSinceEpoch(created).toLocal();
    return '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
  }
}

class CompareVisits extends StatefulWidget {
  const CompareVisits({super.key, required this.api, required this.entries});
  final JournalApi api;
  final List<JsonMap> entries;
  @override
  State<CompareVisits> createState() => _CompareVisitsState();
}

class _CompareVisitsState extends State<CompareVisits> {
  late String earlierId, laterId;
  @override
  void initState() {
    super.initState();
    earlierId = widget.entries.last['id'] as String;
    laterId = widget.entries.first['id'] as String;
  }

  String label(JsonMap visit) {
    final sameDay = widget.entries.reversed
        .where((entry) => entry['day'] == visit['day'])
        .toList();
    if (sameDay.length == 1) return visit['day'] as String;
    final number =
        sameDay.indexWhere((entry) => entry['id'] == visit['id']) + 1;
    return "${visit['day']} · ${number}회";
  }

  void selectPair(String value, String other) {
    final matching = widget.entries
        .where((entry) => entry['id'] == value || entry['id'] == other);
    // The API orders visits from newest to oldest, including visits on the same day.
    setState(() {
      earlierId = matching.last['id'] as String;
      laterId = matching.first['id'] as String;
    });
  }

  Widget pick(bool left) {
    final id = left ? earlierId : laterId, other = left ? laterId : earlierId;
    final v = widget.entries.firstWhere((x) => x['id'] == id);
    final photoHeight = MediaQuery.sizeOf(context).width >= 800 ? 360.0 : 190.0;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(left ? '이전 기록' : '최근 기록', style: sectionHeading),
          DropdownButton<String>(
            value: id,
            isExpanded: true,
            items: [
              for (final e in widget.entries.where((q) => q['id'] != other))
                DropdownMenuItem(
                  value: e['id'] as String,
                  child: Text(label(e), style: const TextStyle(fontSize: 12)),
                ),
            ],
            onChanged: (value) {
              if (value != null) selectPair(value, other);
            },
          ),
          Text(label(v), style: sectionHeading),
          const SizedBox(height: 6),
          PrivatePicture(
            api: widget.api,
            id: id,
            label: '${label(v)} 관찰 사진',
            height: photoHeight,
          ),
          Text(v['memo'] as String, style: secondaryText),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('두 날짜 사진 비교')),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [pick(true), const SizedBox(width: 12), pick(false)],
            ),
          ),
        ),
      );
}
