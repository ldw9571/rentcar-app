import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/auth.dart';
import '../../core/image_compress.dart';
import '../../core/theme.dart';

/// 매물 등록·수정: 카테고리(대·중·소), 가격·조건, 구분값별 사진(자동 압축), 승인 요청, 판매 완료
class VehicleEditPage extends StatefulWidget {
  const VehicleEditPage({super.key, this.vehicle});
  final Map<String, dynamic>? vehicle;
  @override
  State<VehicleEditPage> createState() => _VehicleEditPageState();
}

class _NewPhoto {
  _NewPhoto(this.bytes, this.docTypeId);
  final Uint8List bytes;
  String? docTypeId;
}

class _VehicleEditPageState extends State<VehicleEditPage> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(
    text: widget.vehicle?['title'] as String?,
  );
  late final _year = TextEditingController(
    text: widget.vehicle?['year']?.toString(),
  );
  late final _mileage = TextEditingController(
    text: widget.vehicle?['mileage_km']?.toString(),
  );
  late final _monthly = TextEditingController(
    text: widget.vehicle?['monthly_price']?.toString(),
  );
  late final _deposit = TextEditingController(
    text: (widget.vehicle?['deposit'] ?? 0).toString(),
  );
  late final _term = TextEditingController(
    text: (widget.vehicle?['term_months'] ?? 48).toString(),
  );
  late String? _fuel = widget.vehicle?['fuel'] as String?;
  late String? _categoryId = widget.vehicle?['category_id'] as String?;

  List<Map<String, dynamic>> _categories = [];
  List<Map<String, dynamic>> _imageTypes = [];
  List<Map<String, dynamic>> _existing = [];
  final List<_NewPhoto> _photos = [];
  String? _l1, _l2;
  bool _busy = false;
  final int _maxPhotos = 8;

  bool get _isEdit => widget.vehicle != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cats = await sb
        .from('vehicle_categories')
        .select('id,parent_id,level,name')
        .order('sort_order');
    final types = await sb
        .from('doc_types')
        .select('id,name,is_default')
        .contains('applies_to', ['vehicle_image'])
        .eq('is_active', true)
        .order('sort_order');
    List existing = [];
    if (_isEdit) {
      existing = await sb
          .from('vehicle_images')
          .select()
          .eq('vehicle_id', widget.vehicle!['id'])
          .order('sort_order');
    }
    setState(() {
      _categories = List<Map<String, dynamic>>.from(cats);
      _imageTypes = List<Map<String, dynamic>>.from(types);
      _existing = List<Map<String, dynamic>>.from(existing);
      // 저장된 소분류에서 대·중분류 찾기
      if (_categoryId != null) {
        final c3 = _categories.firstWhere(
          (c) => c['id'] == _categoryId,
          orElse: () => {},
        );
        _l2 = c3['parent_id'] as String?;
        final c2 = _categories.firstWhere(
          (c) => c['id'] == _l2,
          orElse: () => {},
        );
        _l1 = c2['parent_id'] as String?;
      }
    });
  }

  List<Map<String, dynamic>> _children(String? parent, int level) => _categories
      .where((c) => c['level'] == level && c['parent_id'] == parent)
      .toList();

  String? get _defaultImageType =>
      (_imageTypes.firstWhere(
            (t) => t['is_default'] == true,
            orElse: () => _imageTypes.isEmpty ? {} : _imageTypes.first,
          ))['id']
          as String?;

  Future<void> _pickPhotos() async {
    final left = _maxPhotos - _existing.length - _photos.length;
    if (left <= 0) return;
    final picked = await ImagePicker().pickMultiImage(limit: left);
    for (final x in picked.take(left)) {
      _photos.add(_NewPhoto(await x.readAsBytes(), _defaultImageType));
    }
    setState(() {});
  }

  Future<void> _save({required bool submit}) async {
    if (!_form.currentState!.validate()) return;
    if (_categoryId == null) {
      _snack('소분류까지 카테고리를 골라 주세요');
      return;
    }
    setState(() => _busy = true);
    try {
      final me = await sb
          .from('profiles')
          .select('org_id')
          .eq('user_id', sb.auth.currentUser!.id)
          .single();
      final data = {
        'category_id': _categoryId,
        'title': _title.text.trim(),
        'year': int.tryParse(_year.text),
        'mileage_km': int.tryParse(_mileage.text),
        'fuel': _fuel,
        'monthly_price': int.parse(_monthly.text),
        'deposit': int.tryParse(_deposit.text) ?? 0,
        'term_months': int.parse(_term.text),
        if (submit) 'status': 'pending' else if (!_isEdit) 'status': 'draft',
      };
      final String vid;
      if (_isEdit) {
        vid = widget.vehicle!['id'] as String;
        await sb.from('vehicles').update(data).eq('id', vid);
      } else {
        final row = await sb
            .from('vehicles')
            .insert({
              ...data,
              'seller_id': sb.auth.currentUser!.id,
              'org_id': me['org_id'],
            })
            .select('id')
            .single();
        vid = row['id'] as String;
      }
      await _uploadPhotos(vid);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      _snack(friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 사진은 앱에서 1600px WebP + 400px 썸네일로 줄여 올림 (경로: {seller_id}/{vehicle_id}/)
  Future<void> _uploadPhotos(String vid) async {
    final uid = sb.auth.currentUser!.id;
    var order = _existing.length;
    for (final p in _photos) {
      final full = await ImageCompressor.vehiclePhoto(p.bytes);
      final thumb = await ImageCompressor.vehicleThumb(p.bytes);
      final name = '${DateTime.now().microsecondsSinceEpoch}';
      final path = '$uid/$vid/$name.webp';
      final thumbPath = '$uid/$vid/${name}_t.webp';
      final bucket = sb.storage.from('vehicle-images');
      await bucket.uploadBinary(
        path,
        full,
        fileOptions: const FileOptions(
          contentType: 'image/webp',
          cacheControl: '31536000',
        ),
      );
      await bucket.uploadBinary(
        thumbPath,
        thumb,
        fileOptions: const FileOptions(
          contentType: 'image/webp',
          cacheControl: '31536000',
        ),
      );
      await sb.from('vehicle_images').insert({
        'vehicle_id': vid,
        'doc_type_id': p.docTypeId,
        'path': path,
        'thumb_path': thumbPath,
        'sort_order': order++,
        'size_bytes': full.lengthInBytes + thumb.lengthInBytes,
      });
    }
    _photos.clear();
  }

  Future<void> _deleteExisting(Map<String, dynamic> img) async {
    try {
      await sb.rpc(
        'doc_soft_delete',
        params: {
          'p_table': 'vehicle_images',
          'p_id': img['id'],
          'p_reason': '판매자 삭제',
        },
      );
      setState(() => _existing.remove(img));
    } catch (e) {
      _snack(friendlyError(e));
    }
  }

  Future<void> _markSold() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('판매 완료 처리'),
        content: const Text('남은 대기 고객은 모두 마감되고 알림이 갑니다. 진행할까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('판매 완료'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await sb.rpc(
        'vehicle_mark_sold',
        params: {'p_vehicle_id': widget.vehicle!['id']},
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      _snack(friendlyError(e));
    }
  }

  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  @override
  Widget build(BuildContext context) {
    final status = widget.vehicle?['status'] as String?;
    InputDecoration dec(String l, {String? suffix}) =>
        InputDecoration(labelText: l, suffixText: suffix);
    String? req(String? v) =>
        (v == null || v.trim().isEmpty) ? '입력해 주세요' : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? '매물 수정' : '매물 등록'),
        actions: [
          if (_isEdit && ['active', 'reserved', 'hidden'].contains(status))
            TextButton(onPressed: _markSold, child: const Text('판매 완료')),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const _Section('카테고리'),
            DropdownButtonFormField<String>(
              initialValue: _l1,
              decoration: dec('대분류'),
              items: [
                for (final c in _children(null, 1))
                  DropdownMenuItem(
                    value: c['id'] as String,
                    child: Text(c['name'] as String),
                  ),
              ],
              onChanged: (v) => setState(() {
                _l1 = v;
                _l2 = null;
                _categoryId = null;
              }),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: ValueKey('l2$_l1'),
              initialValue: _l2,
              decoration: dec('중분류'),
              items: [
                for (final c in _children(_l1, 2))
                  DropdownMenuItem(
                    value: c['id'] as String,
                    child: Text(c['name'] as String),
                  ),
              ],
              onChanged: (v) => setState(() {
                _l2 = v;
                _categoryId = null;
              }),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: ValueKey('l3$_l2'),
              initialValue: _categoryId,
              decoration: dec('소분류'),
              items: [
                for (final c in _children(_l2, 3))
                  DropdownMenuItem(
                    value: c['id'] as String,
                    child: Text(c['name'] as String),
                  ),
              ],
              onChanged: (v) => setState(() => _categoryId = v),
            ),
            const _Section('차량 정보'),
            TextFormField(
              controller: _title,
              decoration: dec('매물 이름 (예: 2024 GV80 3.5T AWD)'),
              validator: req,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _year,
                    keyboardType: TextInputType.number,
                    decoration: dec('연식', suffix: '년'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _mileage,
                    keyboardType: TextInputType.number,
                    decoration: dec('주행거리', suffix: 'km'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _fuel,
              decoration: dec('연료'),
              items: const [
                DropdownMenuItem(value: 'gasoline', child: Text('가솔린')),
                DropdownMenuItem(value: 'diesel', child: Text('디젤')),
                DropdownMenuItem(value: 'hybrid', child: Text('하이브리드')),
                DropdownMenuItem(value: 'electric', child: Text('전기')),
                DropdownMenuItem(value: 'lpg', child: Text('LPG')),
                DropdownMenuItem(value: 'hydrogen', child: Text('수소')),
              ],
              onChanged: (v) => setState(() => _fuel = v),
            ),
            const _Section('가격·조건'),
            TextFormField(
              controller: _monthly,
              keyboardType: TextInputType.number,
              decoration: dec('월 요금', suffix: '원'),
              validator: req,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _deposit,
                    keyboardType: TextInputType.number,
                    decoration: dec('보증금', suffix: '원'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _term,
                    keyboardType: TextInputType.number,
                    decoration: dec('계약 기간', suffix: '개월'),
                    validator: req,
                  ),
                ),
              ],
            ),
            _Section(
              '사진 (${_existing.length + _photos.length}/$_maxPhotos, 자동 압축)',
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final img in _existing)
                  _Thumb(
                    image: Image.network(
                      sb.storage
                          .from('vehicle-images')
                          .getPublicUrl(img['thumb_path'] as String),
                      fit: BoxFit.cover,
                    ),
                    label: _typeName(img['doc_type_id'] as String?),
                    onRemove: () => _deleteExisting(img),
                  ),
                for (final p in _photos)
                  _Thumb(
                    image: Image.memory(p.bytes, fit: BoxFit.cover),
                    label: _typeName(p.docTypeId),
                    onLabelTap: () => _chooseType(p),
                    onRemove: () => setState(() => _photos.remove(p)),
                  ),
                if (_existing.length + _photos.length < _maxPhotos)
                  InkWell(
                    onTap: _pickPhotos,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: 96,
                      height: 96,
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        border: Border.all(color: AppColors.border),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.add_a_photo_outlined,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 28),
            FilledButton(
              onPressed: _busy ? null : () => _save(submit: true),
              child: Text(_busy ? '저장 중…' : '저장하고 승인 요청'),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: _busy ? null : () => _save(submit: false),
              child: const Text('임시 저장'),
            ),
          ],
        ),
      ),
    );
  }

  String _typeName(String? id) =>
      (_imageTypes.firstWhere(
            (t) => t['id'] == id,
            orElse: () => {'name': '구분 없음'},
          ))['name']
          as String;

  Future<void> _chooseType(_NewPhoto p) async {
    final id = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final t in _imageTypes)
              ListTile(
                title: Text(t['name'] as String),
                onTap: () => Navigator.pop(c, t['id'] as String),
              ),
          ],
        ),
      ),
    );
    if (id != null) setState(() => p.docTypeId = id);
  }
}

class _Section extends StatelessWidget {
  const _Section(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 10),
    child: Text(
      text,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
    ),
  );
}

class _Thumb extends StatelessWidget {
  const _Thumb({
    required this.image,
    required this.label,
    required this.onRemove,
    this.onLabelTap,
  });
  final Widget image;
  final String label;
  final VoidCallback onRemove;
  final VoidCallback? onLabelTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 96,
    child: Column(
      children: [
        Stack(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(width: 96, height: 96, child: image),
            ),
            Positioned(
              right: 0,
              top: 0,
              child: IconButton(
                tooltip: '사진 삭제',
                onPressed: onRemove,
                icon: const CircleAvatar(
                  radius: 12,
                  backgroundColor: Colors.black54,
                  child: Icon(Icons.close, size: 14, color: Colors.white),
                ),
              ),
            ),
          ],
        ),
        TextButton(
          onPressed: onLabelTap,
          style: TextButton.styleFrom(
            minimumSize: const Size(96, 32),
            padding: EdgeInsets.zero,
          ),
          child: Text(label, style: const TextStyle(fontSize: 11)),
        ),
      ],
    ),
  );
}
