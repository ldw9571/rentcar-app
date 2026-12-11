import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth.dart';

class VehicleSummary {
  VehicleSummary.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      title = j['title'] as String,
      year = j['year'] as int?,
      mileageKm = j['mileage_km'] as int?,
      fuel = j['fuel'] as String?,
      monthlyPrice = (j['monthly_price'] as num).toInt(),
      deposit = (j['deposit'] as num).toInt(),
      termMonths = j['term_months'] as int,
      thumbPath = j['thumb_path'] as String?,
      queueCount = (j['queue_count'] as num?)?.toInt() ?? 0,
      totalCount = (j['total_count'] as num?)?.toInt() ?? 0;

  final String id;
  final String title;
  final int? year;
  final int? mileageKm;
  final String? fuel;
  final int monthlyPrice;
  final int deposit;
  final int termMonths;
  final String? thumbPath;
  final int queueCount;
  final int totalCount;

  String? get thumbUrl => thumbPath == null
      ? null
      : sb.storage.from('vehicle-images').getPublicUrl(thumbPath!);
}

class SearchQuery {
  const SearchQuery({
    this.categoryId,
    this.q,
    this.priceMax,
    this.termMonths,
    this.noDeposit = false,
    this.sort = 'popular',
  });
  final String? categoryId;
  final String? q;
  final int? priceMax;
  final int? termMonths;
  final bool noDeposit;
  final String sort;

  Map<String, dynamic> toFilters() => {
    if (categoryId != null) 'category_id': categoryId,
    if (q != null && q!.isNotEmpty) 'q': q,
    if (priceMax != null) 'price_max': priceMax,
    if (termMonths != null) 'term_months': termMonths,
    if (noDeposit) 'deposit_max': 0,
  };

  SearchQuery copyWith({
    String? categoryId,
    String? q,
    int? priceMax,
    int? termMonths,
    bool? noDeposit,
    String? sort,
    bool clearCategory = false,
  }) => SearchQuery(
    categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
    q: q ?? this.q,
    priceMax: priceMax ?? this.priceMax,
    termMonths: termMonths ?? this.termMonths,
    noDeposit: noDeposit ?? this.noDeposit,
    sort: sort ?? this.sort,
  );

  @override
  bool operator ==(Object other) =>
      other is SearchQuery &&
      other.categoryId == categoryId &&
      other.q == q &&
      other.priceMax == priceMax &&
      other.termMonths == termMonths &&
      other.noDeposit == noDeposit &&
      other.sort == sort;

  @override
  int get hashCode =>
      Object.hash(categoryId, q, priceMax, termMonths, noDeposit, sort);
}

final topCategoriesProvider = FutureProvider<List<Map<String, dynamic>>>((
  ref,
) async {
  final rows = await sb
      .from('vehicle_categories')
      .select('id,name,level')
      .eq('level', 1)
      .order('sort_order');
  return List<Map<String, dynamic>>.from(rows);
});

final vehicleSearchProvider =
    FutureProvider.family<List<VehicleSummary>, SearchQuery>((ref, q) async {
      final rows =
          await sb.rpc(
                'search_vehicles',
                params: {
                  'p_filters': q.toFilters(),
                  'p_sort': q.sort,
                  'p_page': 0,
                  'p_page_size': 20,
                },
              )
              as List;
      return rows
          .map((e) => VehicleSummary.fromJson(e as Map<String, dynamic>))
          .toList();
    });
