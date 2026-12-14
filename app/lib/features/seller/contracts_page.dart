import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/auth.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import 'vault_page.dart';

final sellerContractsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
      final rows = await sb
          .from('contracts')
          .select('*, vehicles(title)')
          .eq('seller_id', sb.auth.currentUser!.id)
          .order('created_at', ascending: false);
      return List<Map<String, dynamic>>.from(rows);
    });

const contractStatusLabel = {
  'draft': '초안',
  'sent': '서명 대기',
  'signed_uploaded': '서명본 도착',
  'verified': '확정',
  'ended': '종료',
  'cancelled': '취소',
};

class ContractsPage extends ConsumerWidget {
  const ContractsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(sellerContractsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('계약')),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(sellerContractsProvider),
        child: list.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text(friendlyError(e))),
          data: (rows) => rows.isEmpty
              ? ListView(
                  children: const [
                    SizedBox(height: 160),
                    Center(
                      child: Text(
                        '계약이 없습니다. 대기 고객 화면에서 계약을 만드세요',
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                    ),
                  ],
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, i) {
                    final c = rows[i];
                    return ListTile(
                      tileColor: AppColors.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.card),
                        side: const BorderSide(color: AppColors.border),
                      ),
                      title: Text(
                        (c['vehicles'] as Map?)?['title'] as String? ?? '계약',
                      ),
                      subtitle: Text(
                        '${won(c['monthly_price'] as num)} × ${c['term_months']}개월',
                      ),
                      trailing: Text(
                        contractStatusLabel[c['status']] ?? '',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                          color: c['status'] == 'signed_uploaded'
                              ? AppColors.red
                              : AppColors.blue,
                        ),
                      ),
                      onTap: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ContractDetailPage(
                              contractId: c['id'] as String,
                            ),
                          ),
                        );
                        ref.invalidate(sellerContractsProvider);
                      },
                    );
                  },
                ),
        ),
      ),
    );
  }
}

/// 계약별 서류함: 원본·서명본·전달 서류를 한 곳에서. 서명본 승인/반려, 인도 확인, 끝난 계약 서류 삭제
class ContractDetailPage extends StatefulWidget {
  const ContractDetailPage({super.key, required this.contractId});
  final String contractId;
  @override
  State<ContractDetailPage> createState() => _ContractDetailPageState();
}

class _ContractDetailPageState extends State<ContractDetailPage> {
  Map<String, dynamic>? _c;
  List<Map<String, dynamic>> _docs = [];
  List<Map<String, dynamic>> _uploads = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = await sb
        .from('contracts')
        .select('*, vehicles(title)')
        .eq('id', widget.contractId)
        .single();
    final docs = await sb
        .from('contract_documents')
        .select()
        .eq('contract_id', widget.contractId)
        .order('created_at');
    final ups = await sb
        .from('signed_uploads')
        .select()
        .eq('contract_id', widget.contractId)
        .order('created_at', ascending: false);
    setState(() {
      _c = c;
      _docs = List<Map<String, dynamic>>.from(docs);
      _uploads = List<Map<String, dynamic>>.from(ups);
    });
  }

  Future<void> _run(Future<void> Function() f, [String? done]) async {
    setState(() => _busy = true);
    try {
      await f();
      await _load();
      if (done != null && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(done)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final vault = await sb
        .from('seller_document_storage')
        .select('id,name,folder')
        .order('created_at', ascending: false);
    if (!mounted) return;
    final picked = await showModalBottomSheet<({String id, String purpose})>(
      context: context,
      builder: (c) => _SendSheet(docs: List<Map<String, dynamic>>.from(vault)),
    );
    if (picked == null) return;
    await _run(
      () => Api.invoke('send-documents', {
        'contract_id': widget.contractId,
        'seller_doc_id': picked.id,
        'purpose': picked.purpose,
      }),
      '고객에게 서류를 보냈습니다',
    );
  }

  Future<void> _review(Map<String, dynamic> u, bool accept) async {
    String? reason;
    if (!accept) {
      final ctl = TextEditingController();
      reason = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('반려 사유'),
          content: TextField(
            controller: ctl,
            decoration: const InputDecoration(hintText: '예: 서명란 누락'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('취소'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, ctl.text),
              child: const Text('반려'),
            ),
          ],
        ),
      );
      if (reason == null || reason.trim().isEmpty) return;
    }
    await _run(
      () => sb.rpc(
        'signed_upload_review',
        params: {
          'p_upload_id': u['id'],
          'p_accept': accept,
          'p_reason': reason,
        },
      ),
    );
  }

  Future<void> _deleteDoc(String table, String id) => _run(
    () => sb.rpc(
      'doc_soft_delete',
      params: {'p_table': table, 'p_id': id, 'p_reason': '계약 종료 후 정리'},
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final status = c['status'] as String;
    final closed = ['ended', 'cancelled'].contains(status);
    final hasAccepted = _uploads.any((u) => u['review_status'] == 'accepted');
    return Scaffold(
      appBar: AppBar(
        title: Text((c['vehicles'] as Map?)?['title'] as String? ?? '계약'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            contractStatusLabel[status] ?? status,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: AppColors.blue,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${won(c['monthly_price'] as num)} × ${c['term_months']}개월 = ${won(c['total_amount'] as num)}',
          ),
          Text(
            '보증금 ${won(c['deposit'] as num)} · ${c['started_at'] ?? ''} ~ ${c['ends_at'] ?? ''}',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 13),
          ),
          const SizedBox(height: 20),
          const Text('계약 서류', style: TextStyle(fontWeight: FontWeight.w700)),
          for (final d in _docs)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.picture_as_pdf_outlined,
                color: AppColors.red,
              ),
              title: Text(d['name'] as String),
              subtitle: Text(
                d['requires_signature'] == true
                    ? '서명 필요 · v${d['version']}'
                    : '확인용 · v${d['version']}',
              ),
              onTap: () => Api.openPrivateFile(
                'contract-docs',
                d['file_path'] as String,
              ),
              trailing: closed
                  ? IconButton(
                      tooltip: '삭제',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () =>
                          _deleteDoc('contract_documents', d['id'] as String),
                    )
                  : null,
            ),
          if (['draft', 'sent', 'signed_uploaded'].contains(status))
            OutlinedButton.icon(
              onPressed: _busy ? null : _send,
              icon: const Icon(Icons.send_outlined),
              label: const Text('보관함 서류 보내기'),
            ),
          const SizedBox(height: 20),
          const Text('고객 서명본', style: TextStyle(fontWeight: FontWeight.w700)),
          if (_uploads.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '아직 올라온 서명본이 없습니다',
                style: TextStyle(color: AppColors.textMuted),
              ),
            ),
          for (final u in _uploads)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border.all(color: AppColors.border),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${u['page_count']}쪽 · ${(u['created_at'] as String).substring(0, 16).replaceFirst('T', ' ')}',
                        ),
                      ),
                      Text(
                        const {
                              'pending': '확인 대기',
                              'accepted': '승인',
                              'rejected': '반려',
                            }[u['review_status']] ??
                            '',
                      ),
                    ],
                  ),
                  if (u['reject_reason'] != null)
                    Text(
                      '사유: ${u['reject_reason']}',
                      style: const TextStyle(
                        color: AppColors.red,
                        fontSize: 12,
                      ),
                    ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: () => Api.openPrivateFile(
                          'contract-docs',
                          (u['file_paths'] as List).first as String,
                        ),
                        child: const Text('열기'),
                      ),
                      if (u['review_status'] == 'pending') ...[
                        FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(88, 48),
                          ),
                          onPressed: _busy ? null : () => _review(u, true),
                          child: const Text('승인'),
                        ),
                        OutlinedButton(
                          onPressed: _busy ? null : () => _review(u, false),
                          child: const Text('반려'),
                        ),
                      ],
                      if (closed)
                        IconButton(
                          tooltip: '삭제',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () =>
                              _deleteDoc('signed_uploads', u['id'] as String),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          const SizedBox(height: 28),
          if (status == 'signed_uploaded' && hasAccepted)
            FilledButton(
              onPressed: _busy
                  ? null
                  : () => _run(
                      () => sb.rpc(
                        'contract_verify',
                        params: {'p_contract_id': widget.contractId},
                      ),
                      '계약이 확정됐습니다',
                    ),
              child: const Text('차량 인도 확인 · 계약 확정'),
            ),
          if (!closed && status != 'verified')
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _run(
                      () => sb.rpc(
                        'contract_cancel',
                        params: {
                          'p_contract_id': widget.contractId,
                          'p_reason': '판매자 취소',
                        },
                      ),
                    ),
              child: const Text(
                '계약 취소',
                style: TextStyle(color: AppColors.textMuted),
              ),
            ),
          if (!closed)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                '진행 중인 계약의 서류는 지울 수 없습니다. 계약이 끝난 뒤(만료·취소) 삭제할 수 있습니다.',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ),
        ],
      ),
    );
  }
}

class _SendSheet extends StatefulWidget {
  const _SendSheet({required this.docs});
  final List<Map<String, dynamic>> docs;
  @override
  State<_SendSheet> createState() => _SendSheetState();
}

class _SendSheetState extends State<_SendSheet> {
  String _purpose = 'sign';

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'sign', label: Text('서명 필요')),
              ButtonSegment(value: 'view', label: Text('확인용')),
            ],
            selected: {_purpose},
            onSelectionChanged: (s) => setState(() => _purpose = s.first),
          ),
        ),
        if (widget.docs.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: TextButton(
              onPressed: () {
                Navigator.pop(context);
                Navigator.of(
                  context,
                ).push(MaterialPageRoute(builder: (_) => const VaultPage()));
              },
              child: const Text('보관함에 서류가 없습니다. 먼저 PDF를 올려 주세요'),
            ),
          ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final d in widget.docs)
                ListTile(
                  leading: const Icon(Icons.picture_as_pdf_outlined),
                  title: Text(d['name'] as String),
                  subtitle: Text(d['folder'] as String),
                  onTap: () => Navigator.pop(context, (
                    id: d['id'] as String,
                    purpose: _purpose,
                  )),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}
