import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/api.dart';
import '../../core/auth.dart';
import '../../core/image_compress.dart';
import '../../core/theme.dart';

final myDeliveriesProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
      final rows = await sb
          .from('document_deliveries')
          .select(
            'id, purpose, status, created_at, contract_id, contract_documents(id, name, file_path), contracts(id, status)',
          )
          .order('created_at', ascending: false);
      return List<Map<String, dynamic>>.from(rows);
    });

final myUploadsProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((
  ref,
) async {
  final rows = await sb
      .from('signed_uploads')
      .select(
        'id, contract_id, document_id, review_status, reject_reason, page_count, file_paths, created_at',
      )
      .order('created_at', ascending: false);
  return List<Map<String, dynamic>>.from(rows);
});

const _deliveryStatus = {
  'sent': '받음',
  'downloaded': '내려받음',
  'uploaded': '서명본 확인 중',
  'accepted': '확인 완료',
};

/// 문서함 · 서명본 업로드
/// 계약서 PDF 내려받기 → 출력해 자필 서명 → 사진(최대 5장)이나 PDF로 올리기 → 판매자 확인·반려
class CustomerDocsPage extends ConsumerWidget {
  const CustomerDocsPage({super.key});

  Future<void> _download(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> d,
  ) async {
    final doc = d['contract_documents'] as Map<String, dynamic>?;
    final path = doc?['file_path'] as String?;
    if (path == null) return;
    try {
      await Api.openPrivateFile('contract-docs', path);
      await sb.rpc(
        'delivery_mark_downloaded',
        params: {'p_delivery_id': d['id']},
      );
      ref.invalidate(myDeliveriesProvider);
    } catch (e) {
      if (context.mounted) _snack(context, friendlyError(e));
    }
  }

  Future<void> _upload(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> d,
  ) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('카메라로 찍기'),
              onTap: () => Navigator.pop(c, 'camera'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('사진에서 고르기 (최대 5장)'),
              onTap: () => Navigator.pop(c, 'gallery'),
            ),
            ListTile(
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: const Text('스캔한 PDF 고르기'),
              onTap: () => Navigator.pop(c, 'pdf'),
            ),
          ],
        ),
      ),
    );
    if (choice == null) return;
    final files = <({Uint8List bytes, String mime})>[];
    if (choice == 'pdf') {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      if (picked.isEmpty) return;
      final bytes = await picked.first.readAsBytes();
      if (bytes.lengthInBytes > 500 * 1024) {
        if (context.mounted) {
          _snack(context, 'PDF는 500KB 이하만 올릴 수 있습니다. 사진으로 올려 주세요');
        }
        return;
      }
      files.add((bytes: bytes, mime: 'application/pdf'));
    } else {
      final picker = ImagePicker();
      final picked = choice == 'camera'
          ? [?await picker.pickImage(source: ImageSource.camera)]
          : await picker.pickMultiImage(limit: 5);
      for (final x in picked.take(5)) {
        files.add((
          bytes: await ImageCompressor.signedPage(await x.readAsBytes()),
          mime: 'image/jpeg',
        ));
      }
    }
    if (files.isEmpty) return;
    try {
      final doc = d['contract_documents'] as Map<String, dynamic>?;
      await Api.uploadSigned(
        contractId: d['contract_id'] as String,
        documentId: doc?['id'] as String?,
        files: files,
      );
      ref.invalidate(myDeliveriesProvider);
      ref.invalidate(myUploadsProvider);
      if (context.mounted) _snack(context, '서명본을 올렸습니다. 판매자 확인을 기다려 주세요');
    } catch (e) {
      if (context.mounted) _snack(context, friendlyError(e));
    }
  }

  Future<void> _hide(WidgetRef ref, String table, String id) async {
    await sb.rpc('doc_user_hide', params: {'p_table': table, 'p_id': id});
    ref.invalidate(myDeliveriesProvider);
    ref.invalidate(myUploadsProvider);
  }

  static void _snack(BuildContext c, String m) =>
      ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final deliveries = ref.watch(myDeliveriesProvider);
    final uploads = ref.watch(myUploadsProvider).value ?? [];
    return Scaffold(
      appBar: AppBar(title: const Text('문서함')),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(myDeliveriesProvider);
          ref.invalidate(myUploadsProvider);
        },
        child: deliveries.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text(friendlyError(e))),
          data: (rows) => rows.isEmpty
              ? ListView(
                  children: const [
                    SizedBox(height: 160),
                    Center(
                      child: Text(
                        '받은 서류가 없습니다',
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                    ),
                  ],
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    for (final d in rows) ...[
                      _DeliveryCard(
                        d: d,
                        uploads: uploads
                            .where((u) => u['contract_id'] == d['contract_id'])
                            .toList(),
                        onDownload: () => _download(context, ref, d),
                        onUpload: () => _upload(context, ref, d),
                        onHide: () => _hide(
                          ref,
                          'document_deliveries',
                          d['id'] as String,
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        '지운 서류는 내 문서함에서만 사라지고, 분쟁 확인을 위해 서버에는 보관 기간 동안 남습니다.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _DeliveryCard extends StatelessWidget {
  const _DeliveryCard({
    required this.d,
    required this.uploads,
    required this.onDownload,
    required this.onUpload,
    required this.onHide,
  });
  final Map<String, dynamic> d;
  final List<Map<String, dynamic>> uploads;
  final VoidCallback onDownload, onUpload, onHide;

  @override
  Widget build(BuildContext context) {
    final doc = d['contract_documents'] as Map<String, dynamic>?;
    final contract = d['contracts'] as Map<String, dynamic>?;
    final needSign = d['purpose'] == 'sign';
    final canUpload =
        needSign &&
        ['sent', 'signed_uploaded'].contains(contract?['status']) &&
        d['status'] != 'accepted';
    final last = uploads.isEmpty ? null : uploads.first;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.picture_as_pdf_outlined, color: AppColors.red),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  doc?['name'] as String? ?? '서류',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              if (needSign)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.orange.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    '서명 필요',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppColors.orange,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              PopupMenuButton<String>(
                tooltip: '더보기',
                onSelected: (_) => onHide(),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'hide', child: Text('내 문서함에서 지우기')),
                ],
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _deliveryStatus[d['status']] ?? '',
            style: const TextStyle(fontSize: 12, color: AppColors.blue),
          ),
          if (last != null && last['review_status'] == 'rejected')
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '반려됨: ${last['reject_reason'] ?? ''} · 다시 올려 주세요',
                style: const TextStyle(fontSize: 12, color: AppColors.red),
              ),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: onDownload,
                  child: const Text('PDF 내려받기'),
                ),
              ),
              if (canUpload) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    onPressed: onUpload,
                    child: const Text('서명본 올리기'),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
