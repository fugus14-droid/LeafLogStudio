import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'journal_http_native.dart'
    if (dart.library.js_interop) 'journal_http_web.dart';
import 'results.dart';

class JournalFailure implements Exception {
  const JournalFailure(this.message, [this.status = 0]);
  final String message;
  final int status;
  @override
  String toString() => message;
}

class JournalPhoto {
  const JournalPhoto(
    this.bytes,
    this.filename, {
    this.crop = '',
    this.receipt = '',
    this.hasDiagnosis = false,
  });
  final Uint8List bytes;
  final String filename, crop, receipt;
  final bool hasDiagnosis;
}

String localDay(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
String submissionKey() {
  final rng = Random.secure();
  final bytes = List.generate(16, (_) => rng.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final s = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

class JournalApi {
  JournalApi(this.endpoint);
  final Uri Function(String) endpoint;
  final http.Client _http = journalClient();
  String? _nativeCookie;
  Uri uri(String path) => endpoint('/api/journal/$path');
  void close() => _http.close();
  Future<http.Response> _send(http.BaseRequest r) async {
    if (r.method != 'GET') r.headers['X-Leaf-Journal'] = '1';
    if (!kIsWeb && _nativeCookie != null) r.headers['Cookie'] = _nativeCookie!;
    try {
      final response = await http.Response.fromStream(
        await _http.send(r).timeout(const Duration(seconds: 35)),
      ).timeout(const Duration(seconds: 35));
      if (!kIsWeb && response.headers['set-cookie'] != null)
        _nativeCookie = response.headers['set-cookie']!.split(';').first;
      if (response.statusCode >= 400) {
        String message = '일지 요청을 마치지 못했어요. 잠시 뒤 다시 시도해 주세요.';
        try {
          final body = jsonDecode(utf8.decode(response.bodyBytes));
          if (body is Map && body['detail'] is String)
            message = body['detail'] as String;
        } catch (_) {}
        throw JournalFailure(message, response.statusCode);
      }
      return response;
    } on JournalFailure {
      rethrow;
    } on TimeoutException {
      throw const JournalFailure('응답이 늦어지고 있어요. 입력을 유지한 채 다시 시도해 주세요.');
    } on http.ClientException {
      throw const JournalFailure('관찰 일지 서버에 연결할 수 없어요. 연결을 확인해 주세요.');
    }
  }

  Future<dynamic> json(
    String method,
    String path, [
    Map<String, Object?>? data,
  ]) async {
    final req = http.Request(method, uri(path));
    if (data != null) {
      req.headers['Content-Type'] = 'application/json';
      req.bodyBytes = utf8.encode(jsonEncode(data));
    }
    final response = await _send(req);
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  Future<Uint8List> photo(String id) async =>
      (await _send(http.Request('GET', uri('visits/$id/photo')))).bodyBytes;
  Future<Uint8List> diagnosisPhoto(String id) async =>
      (await _send(http.Request('GET', uri('diagnoses/$id/photo')))).bodyBytes;

  Future<bool> signedIn() async {
    final me = await json('GET', 'me');
    return me is Map && me['email'] is String;
  }

  Future<JsonMap> saveDiagnosis(
    Uint8List bytes,
    String filename,
    String receipt,
  ) async {
    final req = http.MultipartRequest('POST', uri('diagnoses'))
      ..fields['request_key'] = submissionKey()
      ..fields['receipt'] = receipt
      ..files.add(
        http.MultipartFile.fromBytes('photo', bytes, filename: filename),
      );
    final response = await _send(req);
    return object(jsonDecode(utf8.decode(response.bodyBytes)))!;
  }

  Future<JsonMap> save(
    Map<String, String> fields,
    JournalPhoto? picture,
  ) async {
    final req = http.MultipartRequest('POST', uri('visits'))
      ..fields.addAll(fields);
    if (picture != null)
      req.files.add(
        http.MultipartFile.fromBytes(
          'photo',
          picture.bytes,
          filename: picture.filename,
        ),
      );
    final res = await _send(req);
    return object(jsonDecode(utf8.decode(res.bodyBytes)))!;
  }
}
