import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import 'vehicle_detail_page.dart';

final favoritesProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((
  ref,
) async {
  final rows = await sb
      .from('favorites')
      .select(
        'id, vehicle_id, vehicles(id, title, monthly_price, term_months, status)',
      )
      .order('created_at', ascending: false);
  return List<Map<String, dynamic>>.from(rows);
});

class FavoritesPage extends ConsumerWidget {
  const FavoritesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favs = ref.watch(favoritesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('관심 차량')),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(favoritesProvider),
        child: favs.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text(friendlyError(e))),
          data: (rows) {
            // 판매 완료·숨김 차량은 RLS로 vehicles가 null
            final visible = rows.where((r) => r['vehicles'] != null).toList();
            if (visible.isEmpty) {
              return ListView(
                children: const [
                  SizedBox(height: 160),
                  Center(
                    child: Text(
                      '관심 등록한 차량이 없습니다',
                      style: TextStyle(color: AppColors.textMuted),
                    ),
                  ),
                ],
              );
            }
            return ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: visible.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final v = visible[i]['vehicles'] as Map<String, dynamic>;
                return ListTile(
                  tileColor: AppColors.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    side: const BorderSide(color: AppColors.border),
                  ),
                  title: Text(v['title'] as String),
                  subtitle: Text(
                    '${won(v['monthly_price'] as num)} / 월 · ${v['term_months']}개월',
                  ),
                  trailing: v['status'] == 'reserved'
                      ? const Text(
                          '계약 중',
                          style: TextStyle(color: AppColors.orange),
                        )
                      : null,
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            VehicleDetailPage(vehicleId: v['id'] as String),
                      ),
                    );
                    ref.invalidate(favoritesProvider);
                  },
                );
              },
            );
          },
        ),
      ),
    );
  }
}
