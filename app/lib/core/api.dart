import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'auth.dart';
import 'config.dart';

/// Edge Function 호출과 파일 열기 도우미
class Api {
  static Map<String, String> _headers() => {
    'Authorization': 'Bearer ${sb.auth.currentSession?.accessToken ?? ''}',
    'apikey': AppConfig.supabaseKey,
  };

  static Uri _fn(String name) =>
      Uri.parse('${AppConfig.supabaseUrl}/functions/v1/$name');

  static Future<Map<String, dynamic>> invoke(
    String name,
    Map<String, dynamic> body,
  ) async {
    final res = await http.post(
      _fn(name),
      headers: {..._headers(), 'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    final j = res.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 400) {
      throw Exception(j['error'] ?? 'HTTP ${res.statusCode}');
    }
    return j;
  }

  /// 고객 서명본 업로드 (여러 장 → 서버에서 PDF 하나로)
  static Future<Map<String, dynamic>> uploadSigned({
    required String contractId,
    String? documentId,
    required List<({Uint8List bytes, String mime})> files,
  }) async {
    final req = http.MultipartRequest('POST', _fn('upload-signed'))
      ..headers.addAll(_headers())
      ..fields['contract_id'] = contractId;
    if (documentId != null) req.fields['document_id'] = documentId;
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      req.files.add(
        http.MultipartFile.fromBytes(
          'files',
          f.bytes,
          filename:
              'page${i + 1}.${f.mime == 'application/pdf' ? 'pdf' : 'jpg'}',
          contentType: http.MediaType.parse(f.mime),
        ),
      );
    }
    final res = await http.Response.fromStream(await req.send());
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 400) {
      throw Exception(j['error'] ?? 'HTTP ${res.statusCode}');
    }
    return j;
  }

  /// CSV 응답을 받아 브라우저로 내려받기 (report-export)
  static Future<void> downloadCsv(
    String name,
    Map<String, dynamic> body,
    String filename,
  ) async {
    final res = await http.post(
      _fn(name),
      headers: {..._headers(), 'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    if (res.statusCode >= 400) {
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      throw Exception(
        j['error'] == 'DOWNLOAD_NOT_ALLOWED' ? '다운로드가 허용되지 않았습니다' : j['error'],
      );
    }
    final uri = Uri.dataFromString(
      utf8.decode(res.bodyBytes),
      mimeType: 'text/csv',
      encoding: utf8,
    );
    await launchUrl(uri, webOnlyWindowName: filename);
  }

  /// 비공개 버킷 파일을 10분짜리 서명 URL로 열기 (삭제된 서류는 서버가 URL을 만들지 않음)
  static Future<void> openPrivateFile(String bucket, String path) async {
    final url = await sb.storage.from(bucket).createSignedUrl(path, 600);
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }
}
