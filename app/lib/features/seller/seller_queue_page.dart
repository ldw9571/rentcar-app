import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth.dart';
import '../../core/theme.dart';

final sellerQueueProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
      final rows = await sb.rpc('seller_queue') as List;
      return List<Map<String, dynamic>>.from(rows);
    });

const _statusLabel = {
  'waiting': '대기',
  'consulting': '상담 중',
  'contracting': '계약 진행',
};

/// 판매자 · 대기 고객 상담 (이름·연락처는 서버에서 마스킹)
class SellerQueuePage extends ConsumerWidget {
  const SellerQueuePage({super.key});

  Future<void> _set(
    BuildContext context,
    WidgetRef ref,
    String id,
    String status,
  ) async {
    try {
      await sb.rpc(
        'queue_set_status',
        params: {'p_queue_id': id, 'p_status': status},
      );
      ref.invalidate(sellerQueueProvider);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    }
  }

  Future<void> _createContract(
    BuildContext context,
    WidgetRef ref,
    String queueId,
  ) async {
    try {
      await sb.rpc('contract_create', params: {'p_queue_id': queueId});
      ref.invalidate(sellerQueueProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('계약을 만들었습니다. 계약 탭에서 서류를 보내세요')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = ref.watch(sellerQueueProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('대기 고객')),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(sellerQueueProvider),
        child: q.when(
          data: (rows) => rows.isEmpty
              ? ListView(
                  children: const [
                    SizedBox(height: 160),
                    Center(
                      child: Text(
                        '대기 중인 고객이 없습니다',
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
                    final r = rows[i];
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
                              Text(
                                '${r['queue_position']}번',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.red,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  r['vehicle_title'] as String,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Text(
                                _statusLabel[r['status']] ?? '',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.blue,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${r['customer_name']} · ${r['customer_phone']}',
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppColors.textSub,
                            ),
                          ),
                          if (r['no_response'] == true)
                            const Text(
                              '48시간 무응답',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.orange,
                              ),
                            ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              if (r['status'] == 'waiting')
                                _Btn(
                                  '상담 시작',
                                  () => _set(
                                    context,
                                    ref,
                                    r['queue_id'] as String,
                                    'consulting',
                                  ),
                                ),
                              if (r['status'] != 'waiting')
                                _Btn(
                                  '계약 만들기',
                                  () => _createContract(
                                    context,
                                    ref,
                                    r['queue_id'] as String,
                                  ),
                                ),
                              _Btn(
                                '순번 넘김',
                                () => _set(
                                  context,
                                  ref,
                                  r['queue_id'] as String,
                                  'skip',
                                ),
                              ),
                              _Btn(
                                '포기',
                                () => _set(
                                  context,
                                  ref,
                                  r['queue_id'] as String,
                                  'gave_up',
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text(friendlyError(e))),
        ),
      ),
    );
  }
}

class _Btn extends StatelessWidget {
  const _Btn(this.label, this.onTap);
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => OutlinedButton(
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(0, 40),
      padding: const EdgeInsets.symmetric(horizontal: 14),
    ),
    onPressed: onTap,
    child: Text(label, style: const TextStyle(fontSize: 13)),
  );
}
