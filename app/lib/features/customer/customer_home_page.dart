import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import 'vehicle_detail_page.dart';
import 'vehicle_search.dart';

/// 고객 앱 · 매물 검색 (디자인: Main 화면)
class CustomerHomePage extends ConsumerStatefulWidget {
  const CustomerHomePage({super.key});

  @override
  ConsumerState<CustomerHomePage> createState() => _CustomerHomePageState();
}

class _CustomerHomePageState extends ConsumerState<CustomerHomePage> {
  SearchQuery _query = const SearchQuery();

  @override
  Widget build(BuildContext context) {
    final cats = ref.watch(topCategoriesProvider);
    final result = ref.watch(vehicleSearchProvider(_query));

    return SafeArea(
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
            sliver: SliverList.list(
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '안녕하세요, 고객님',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.textMuted,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            '장기렌트 찾기',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton.outlined(
                      onPressed: () {},
                      tooltip: '알림',
                      style: IconButton.styleFrom(
                        backgroundColor: AppColors.surface,
                        side: const BorderSide(color: AppColors.border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        fixedSize: const Size(44, 44),
                      ),
                      icon: const Icon(
                        Icons.notifications_none,
                        color: AppColors.text,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  textInputAction: TextInputAction.search,
                  onSubmitted: (v) =>
                      setState(() => _query = _query.copyWith(q: v)),
                  decoration: const InputDecoration(
                    hintText: '차종, 모델명으로 검색',
                    prefixIcon: Icon(Icons.search, color: AppColors.textMuted),
                    suffixText: '필터',
                    suffixStyle: TextStyle(
                      color: AppColors.red,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 36,
                  child: cats.when(
                    data: (list) => ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        _CatChip(
                          label: '전체',
                          selected: _query.categoryId == null,
                          onTap: () => setState(
                            () => _query = _query.copyWith(clearCategory: true),
                          ),
                        ),
                        for (final c in list)
                          _CatChip(
                            label: c['name'] as String,
                            selected: _query.categoryId == c['id'],
                            onTap: () => setState(
                              () => _query = _query.copyWith(
                                categoryId: c['id'] as String,
                              ),
                            ),
                          ),
                      ],
                    ),
                    loading: () => const SizedBox.shrink(),
                    error: (e, _) => const SizedBox.shrink(),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    _FilterPill(
                      '월 100만원 이하',
                      _query.priceMax == 1000000,
                      () => setState(
                        () => _query = SearchQuery(
                          categoryId: _query.categoryId,
                          q: _query.q,
                          priceMax: _query.priceMax == null ? 1000000 : null,
                          termMonths: _query.termMonths,
                          noDeposit: _query.noDeposit,
                          sort: _query.sort,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _FilterPill(
                      '48개월',
                      _query.termMonths == 48,
                      () => setState(
                        () => _query = SearchQuery(
                          categoryId: _query.categoryId,
                          q: _query.q,
                          priceMax: _query.priceMax,
                          termMonths: _query.termMonths == null ? 48 : null,
                          noDeposit: _query.noDeposit,
                          sort: _query.sort,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _FilterPill(
                      '무보증',
                      _query.noDeposit,
                      () => setState(
                        () => _query = _query.copyWith(
                          noDeposit: !_query.noDeposit,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          result.when(
            data: (list) => SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              sliver: SliverList.list(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      const Text(
                        '인기 매물 ',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${list.isEmpty ? 0 : list.first.totalCount}대',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textMuted,
                        ),
                      ),
                      const Spacer(),
                      const Text(
                        '문의 많은 순',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (list.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 48),
                      child: Center(
                        child: Text(
                          '조건에 맞는 매물이 없습니다',
                          style: TextStyle(color: AppColors.textMuted),
                        ),
                      ),
                    ),
                  for (final v in list)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: VehicleCard(v),
                    ),
                ],
              ),
            ),
            loading: () => const SliverFillRemaining(
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => const SliverFillRemaining(
              child: Center(
                child: Text(
                  '매물을 불러오지 못했습니다',
                  style: TextStyle(color: AppColors.textMuted),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CatChip extends StatelessWidget {
  const _CatChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: Material(
      color: selected ? AppColors.red : AppColors.surface,
      shape: StadiumBorder(
        side: BorderSide(color: selected ? AppColors.red : AppColors.border),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? Colors.white : AppColors.textSub,
            ),
          ),
        ),
      ),
    ),
  );
}

class _FilterPill extends StatelessWidget {
  const _FilterPill(this.label, this.on, this.onTap);
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Material(
      color: on ? AppColors.red.withValues(alpha: 0.06) : AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.chip),
        side: BorderSide(color: on ? AppColors.red : AppColors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.chip),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: on ? AppColors.red : AppColors.textSub,
            ),
          ),
        ),
      ),
    ),
  );
}

class VehicleCard extends StatelessWidget {
  const VehicleCard(this.v, {super.key});
  final VehicleSummary v;

  @override
  Widget build(BuildContext context) {
    final spec = [
      if (v.year != null) '${v.year}년',
      if (v.mileageKm != null)
        v.mileageKm == 0
            ? '신차'
            : '${(v.mileageKm! / 10000).toStringAsFixed(1)}만km',
      if (v.fuel != null) _fuel(v.fuel!),
    ].join(' · ');
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => VehicleDetailPage(vehicleId: v.id)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 112,
                  height: 96,
                  color: AppColors.surfaceAlt,
                  child: v.thumbUrl == null
                      ? const Icon(
                          Icons.directions_car_filled,
                          size: 48,
                          color: Color(0xFF1F2329),
                        )
                      : Image.network(v.thumbUrl!, fit: BoxFit.cover),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      v.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      spec,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: won(v.monthlyPrice),
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const TextSpan(
                            text: ' / 월',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 4,
                      children: [
                        _Tag(v.deposit == 0 ? '무보증' : '보증금 ${won(v.deposit)}'),
                        _Tag('${v.termMonths}개월'),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '문의 대기 ${v.queueCount}명',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.red,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _fuel(String f) =>
      const {
        'gasoline': '가솔린',
        'diesel': '디젤',
        'hybrid': '하이브리드',
        'electric': '전기',
        'lpg': 'LPG',
        'hydrogen': '수소',
      }[f] ??
      f;
}

class _Tag extends StatelessWidget {
  const _Tag(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: AppColors.chip,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: const TextStyle(fontSize: 10, color: AppColors.textSub),
    ),
  );
}
