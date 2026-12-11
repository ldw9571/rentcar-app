import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/api.dart';
import '../../core/auth.dart';
import '../../core/theme.dart';

final vaultProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((
  ref,
) async {
  final rows = await sb
      .from('seller_document_storage')
      .select()
      .order('folder')
      .order('created_at', ascending: false);
  return List<Map<String, dynamic>>.from(rows);
});

final vaultDocTypesProvider = FutureProvider<List<Map<String, dynamic>>>((
  ref,
) async {
  final rows = await sb
      .from('doc_types')
      .select('id,name,is_default')
      .contains('applies_to', ['seller_vault'])
      .eq('is_active', true)
      .order('sort_order');
  return List<Map<String, dynamic>>.from(rows);
});

/// 서류 보관함: 개인 폴더, 구분값 골라 PDF 업로드 (파일당 5MB, 판매자당 10MB)
class VaultPage extends ConsumerWidget {
  const VaultPage({super.key});

  static const maxFileBytes = 5 * 1024 * 1024;
  static const maxTotalBytes = 10 * 1024 * 1024;

  Future<void> _upload(BuildContext context, WidgetRef ref) async {
    final types = await ref.read(vaultDocTypesProvider.future);
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (picked.isEmpty || !context.mounted) return;
    final file = picked.first;
    final bytes = await file.readAsBytes();
    final used = (ref.read(vaultProvider).value ?? []).fold<int>(
      0,
      (s, r) => s + ((r['size_bytes'] as num?)?.toInt() ?? 0),
    );
    if (bytes.lengthInBytes > maxFileBytes) {
      if (context.mounted) _snack(context, '파일당 5MB까지 올릴 수 있습니다');
      return;
    }
    if (used + bytes.lengthInBytes > maxTotalBytes) {
      if (context.mounted) {
        _snack(context, '보관함 용량(10MB)을 넘습니다. 안 쓰는 서류를 지워 주세요');
      }
      return;
    }
    if (!context.mounted) return;
    final meta = await showDialog<({String folder, String? typeId})>(
      context: context,
      builder: (c) => _UploadDialog(types: types, fileName: file.name),
    );
    if (meta == null) return;
    try {
      final uid = sb.auth.currentUser!.id;
      final path = '$uid/${DateTime.now().microsecondsSinceEpoch}.pdf';
      await sb.storage
          .from('seller-vault')
          .uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(contentType: 'application/pdf'),
          );
      await sb.from('seller_document_storage').insert({
        'folder': meta.folder,
        'doc_type_id': meta.typeId,
        'name': file.name.replaceAll(RegExp(r'\.pdf$'), ''),
        'file_path': path,
        'mime': 'application/pdf',
        'size_bytes': bytes.lengthInBytes,
      });
      ref.invalidate(vaultProvider);
    } catch (e) {
      if (context.mounted) _snack(context, friendlyError(e));
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> d,
  ) async {
    try {
      await sb.rpc(
        'doc_soft_delete',
        params: {
          'p_table': 'seller_document_storage',
          'p_id': d['id'],
          'p_reason': '판매자 삭제',
        },
      );
      ref.invalidate(vaultProvider);
    } catch (e) {
      if (context.mounted) _snack(context, friendlyError(e));
    }
  }

  static void _snack(BuildContext c, String m) =>
      ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final docs = ref.watch(vaultProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('서류 보관함')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _upload(context, ref),
        backgroundColor: AppColors.red,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.upload_file),
        label: const Text('PDF 올리기'),
      ),
      body: docs.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(friendlyError(e))),
        data: (rows) {
          final used = rows.fold<int>(
            0,
            (s, r) => s + ((r['size_bytes'] as num?)?.toInt() ?? 0),
          );
          final folders = <String, List<Map<String, dynamic>>>{};
          for (final r in rows) {
            folders.putIfAbsent(r['folder'] as String, () => []).add(r);
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            children: [
              Text(
                '사용 ${(used / 1024 / 1024).toStringAsFixed(1)}MB / 10MB',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: used / maxTotalBytes,
                color: AppColors.red,
                backgroundColor: AppColors.chip,
              ),
              if (rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 120),
                  child: Center(
                    child: Text(
                      '보관한 서류가 없습니다',
                      style: TextStyle(color: AppColors.textMuted),
                    ),
                  ),
                ),
              for (final f in folders.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 18, bottom: 6),
                  child: Text(
                    f.key,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                for (final d in f.value)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.picture_as_pdf_outlined,
                      color: AppColors.red,
                    ),
                    title: Text(d['name'] as String),
                    subtitle: Text(
                      '${((d['size_bytes'] as num) / 1024).round()}KB',
                    ),
                    onTap: () => Api.openPrivateFile(
                      'seller-vault',
                      d['file_path'] as String,
                    ),
                    trailing: IconButton(
                      tooltip: '삭제',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _delete(context, ref, d),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _UploadDialog extends StatefulWidget {
  const _UploadDialog({required this.types, required this.fileName});
  final List<Map<String, dynamic>> types;
  final String fileName;
  @override
  State<_UploadDialog> createState() => _UploadDialogState();
}

class _UploadDialogState extends State<_UploadDialog> {
  final _folder = TextEditingController(text: '기본');
  late String? _type =
      (widget.types.firstWhere(
            (t) => t['is_default'] == true,
            orElse: () => widget.types.isEmpty ? {} : widget.types.first,
          ))['id']
          as String?;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _folder,
          decoration: const InputDecoration(labelText: '폴더'),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          initialValue: _type,
          decoration: const InputDecoration(labelText: '구분'),
          items: [
            for (final t in widget.types)
              DropdownMenuItem(
                value: t['id'] as String,
                child: Text(t['name'] as String),
              ),
          ],
          onChanged: (v) => setState(() => _type = v),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('취소'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, (
          folder: _folder.text.trim().isEmpty ? '기본' : _folder.text.trim(),
          typeId: _type,
        )),
        child: const Text('올리기'),
      ),
    ],
  );
}
