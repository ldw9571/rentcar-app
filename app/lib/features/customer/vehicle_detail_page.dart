import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/auth.dart';
import '../../core/format.dart';
import '../../core/theme.dart';

/// 차량 상세 · 문의 대기 (디자인: CustomerDetail)
/// 대기 현황은 화면이 열려 있는 동안만 15초마다 새로 고침 (실시간 동시 접속 한도 절약)
class VehicleDetailPage extends StatefulWidget {
  const VehicleDetailPage({super.key, required this.vehicleId});
  final String vehicleId;
  @override
  State<VehicleDetailPage> createState() => _VehicleDetailPageState();
}

class _VehicleDetailPageState extends State<VehicleDetailPage> {
  Map<String, dynamic>? _v;
  List<Map<String, dynamic>> _images = [];
  Map<String, dynamic>? _seller;
  Map<String, dynamic>? _stats;
  List<Map<String, dynamic>> _queue = [];
  Map<String, dynamic>? _mine;
  bool _fav = false;
  bool _busy = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _loadQueue());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final v = await sb
        .from('vehicles')
        .select()
        .eq('id', widget.vehicleId)
        .maybeSingle();
    if (v == null) return;
    final imgs = await sb
        .from('vehicle_images')
        .select('path,thumb_path')
        .eq('vehicle_id', widget.vehicleId)
        .order('sort_order');
    final seller = await sb
        .from('seller_profiles')
        .select()
        .eq('user_id', v['seller_id'])
        .maybeSingle();
    final stats = await sb
        .from('seller_public_stats')
        .select()
        .eq('seller_id', v['seller_id'])
        .maybeSingle();
    final uid = sb.auth.currentUser?.id;
    final fav = uid == null
        ? null
        : await sb
              .from('favorites')
              .select('id')
              .eq('vehicle_id', widget.vehicleId)
              .maybeSingle();
    setState(() {
      _v = v;
      _images = List<Map<String, dynamic>>.from(imgs);
      _seller = seller;
      _stats = stats;
      _fav = fav != null;
    });
    await _loadQueue();
  }

  Future<void> _loadQueue() async {
    final q =
        await sb.rpc(
              'queue_public_view',
              params: {'p_vehicle_id': widget.vehicleId},
            )
            as List;
    final mine =
        await sb.rpc(
              'queue_my_position',
              params: {'p_vehicle_id': widget.vehicleId},
            )
            as List;
    if (!mounted) return;
    setState(() {
      _queue = List<Map<String, dynamic>>.from(q);
      _mine = mine.isEmpty ? null : mine.first as Map<String, dynamic>;
    });
  }

  Future<void> _join() async {
    setState(() => _busy = true);
    try {
      if (_mine == null) {
        await sb.rpc('queue_join', params: {'p_vehicle_id': widget.vehicleId});
      } else {
        await sb.rpc(
          'queue_cancel',
          params: {'p_queue_id': _mine!['queue_id']},
        );
      }
      await _loadQueue();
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

  Future<void> _toggleFav() async {
    if (_fav) {
      await sb.from('favorites').delete().eq('vehicle_id', widget.vehicleId);
    } else {
      await sb.from('favorites').insert({'vehicle_id': widget.vehicleId});
    }
    setState(() => _fav = !_fav);
  }

  @override
  Widget build(BuildContext context) {
    final v = _v;
    if (v == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final total = _queue.length;
    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            tooltip: _fav ? '관심 해제' : '관심 등록',
            onPressed: _toggleFav,
            icon: Icon(
              _fav ? Icons.favorite : Icons.favorite_border,
              color: _fav ? AppColors.red : AppColors.text,
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 120),
        children: [
          SizedBox(
            height: 240,
            child: _images.isEmpty
                ? Container(
                    color: AppColors.surfaceAlt,
                    child: const Icon(Icons.directions_car_filled, size: 96),
                  )
                : PageView(
                    children: [
                      for (final i in _images)
                        Image.network(
                          sb.storage
                              .from('vehicle-images')
                              .getPublicUrl(i['path'] as String),
                          fit: BoxFit.cover,
                        ),
                    ],
                  ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  v['title'] as String,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: won(v['monthly_price'] as num),
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const TextSpan(
                        text: ' / 월',
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _Spec(
                  '보증금',
                  (v['deposit'] as num) == 0 ? '무보증' : won(v['deposit'] as num),
                ),
                _Spec('계약 기간', '${v['term_months']}개월'),
                if (v['year'] != null) _Spec('연식', '${v['year']}년'),
                if (v['mileage_km'] != null)
                  _Spec('주행거리', '${v['mileage_km']}km'),
                if (v['accident_grade'] != null)
                  _Spec('사고 등급', v['accident_grade'] as String),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.red.withValues(alpha: 0.05),
                    border: Border.all(
                      color: AppColors.red.withValues(alpha: 0.25),
                    ),
                    borderRadius: BorderRadius.circular(AppRadius.card),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '문의 대기 $total명',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: AppColors.red,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _mine == null
                                  ? '대기 등록하면 순서대로 판매자가 연락합니다'
                                  : '내 순번 ${_mine!['my_position']}번',
                              style: const TextStyle(
                                fontSize: 13,
                                color: AppColors.textSub,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.groups_outlined, color: AppColors.red),
                    ],
                  ),
                ),
                if (_seller != null) ...[
                  const SizedBox(height: 20),
                  const Text(
                    '담당 판매자',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(AppRadius.card),
                    ),
                    child: Row(
                      children: [
                        const CircleAvatar(
                          backgroundColor: AppColors.surfaceAlt,
                          child: Icon(Icons.person, color: AppColors.textMuted),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            '경력 ${_seller!['career_years']}년 · 검증 계약 ${_stats?['total_contracts'] ?? 0}건'
                            '${_stats?['avg_rating'] != null ? ' · ★ ${_stats!['avg_rating']}' : ''}',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
      bottomSheet: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: _mine == null
              ? FilledButton(
                  onPressed: _busy ? null : _join,
                  child: const Text('문의 대기 등록'),
                )
              : OutlinedButton(
                  onPressed: _busy ? null : _join,
                  child: const Text('대기 취소'),
                ),
        ),
      ),
    );
  }
}

class _Spec extends StatelessWidget {
  const _Spec(this.k, this.v);
  final String k, v;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        SizedBox(
          width: 90,
          child: Text(
            k,
            style: const TextStyle(color: AppColors.textMuted, fontSize: 13),
          ),
        ),
        Text(v, style: const TextStyle(fontSize: 14)),
      ],
    ),
  );
}
