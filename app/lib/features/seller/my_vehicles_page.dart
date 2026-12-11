import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import 'vehicle_edit_page.dart';

final myVehiclesProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
      final uid = sb.auth.currentUser!.id;
      final rows = await sb
          .from('vehicles')
          .select()
          .eq('seller_id', uid)
          .order('created_at', ascending: false);
      return List<Map<String, dynamic>>.from(rows);
    });

const vehicleStatusLabel = {
  'draft': '임시 저장',
  'pending': '승인 대기',
  'active': '게시 중',
  'reserved': '계약 중',
  'sold': '판매 완료',
  'hidden': '숨김',
};

class MyVehiclesPage extends ConsumerWidget {
  const MyVehiclesPage({super.key});

  Future<void> _open(
    BuildContext context,
    WidgetRef ref, [
    Map<String, dynamic>? v,
  ]) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => VehicleEditPage(vehicle: v)));
    ref.invalidate(myVehiclesProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(myVehiclesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('내 매물')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open(context, ref),
        backgroundColor: AppColors.red,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('매물 등록'),
      ),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(myVehiclesProvider),
        child: list.when(
          data: (rows) => rows.isEmpty
              ? ListView(
                  children: const [
                    SizedBox(height: 160),
                    Center(
                      child: Text(
                        '등록한 매물이 없습니다',
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                    ),
                  ],
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, i) {
                    final v = rows[i];
                    final status = v['status'] as String;
                    return Material(
                      color: AppColors.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.card),
                        side: const BorderSide(color: AppColors.border),
                      ),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 6,
                        ),
                        title: Text(
                          v['title'] as String,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${won(v['monthly_price'] as num)} / 월 · ${v['term_months']}개월'
                          '${status == 'draft' && v['reject_reason'] != null ? '\n반려: ${v['reject_reason']}' : ''}',
                        ),
                        trailing: Text(
                          vehicleStatusLabel[status] ?? status,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: status == 'active'
                                ? AppColors.green
                                : status == 'pending'
                                ? AppColors.orange
                                : AppColors.textMuted,
                          ),
                        ),
                        onTap: status == 'sold'
                            ? null
                            : () => _open(context, ref, v),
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
