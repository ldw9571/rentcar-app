import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api.dart';
import '../../core/auth.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../console/widgets.dart';
import '../seller/my_vehicles_page.dart' show vehicleStatusLabel;

// 마스터 웹 화면들. 데이터는 모두 RLS가 자기 조직 범위로 제한

class MasterSummaryPage extends StatelessWidget {
  const MasterSummaryPage({super.key});
  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
    load: () async {
      final sellers = await sb
          .from('profiles')
          .select('user_id,status')
          .eq('role', 'seller');
      final vehicles = await sb.from('vehicles').select('status');
      final queue = await sb.from('inquiry_queue').select('status').inFilter(
        'status',
        ['waiting', 'consulting', 'contracting'],
      );
      final contracts = await sb.from('contracts').select('status');
      return {
        'sellers': sellers,
        'vehicles': vehicles,
        'queue': queue,
        'contracts': contracts,
      };
    },
    builder: (context, d, reload) {
      int count(String k, [bool Function(Map)? f]) =>
          (d[k] as List).where((e) => f == null || f(e as Map)).length;
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              StatTile(
                '활동 판매자',
                '${count('sellers', (e) => e['status'] == 'active')}명',
              ),
              StatTile(
                '게시 매물',
                '${count('vehicles', (e) => e['status'] == 'active')}대',
              ),
              StatTile(
                '승인 대기',
                '${count('vehicles', (e) => e['status'] == 'pending')}대',
                color: AppColors.orange,
              ),
              StatTile('문의 대기', '${count('queue')}건', color: AppColors.red),
              StatTile(
                '진행 중 계약',
                '${count('contracts', (e) => ['sent', 'signed_uploaded'].contains(e['status']))}건',
              ),
            ],
          ),
        ],
      );
    },
  );
}

class MasterSellersPage extends StatelessWidget {
  const MasterSellersPage({super.key});

  Future<void> _invite(BuildContext context, VoidCallback reload) async {
    final teams = await sb.from('teams').select('id,name').order('name');
    if (!context.mounted) return;
    String? team;
    String preset = 'normal';
    final phone = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('판매자 초대'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String?>(
                  initialValue: team,
                  decoration: const InputDecoration(labelText: '팀'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('팀 없음')),
                    for (final t in teams)
                      DropdownMenuItem(
                        value: t['id'] as String,
                        child: Text(t['name'] as String),
                      ),
                  ],
                  onChanged: (v) => set(() => team = v),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: preset,
                  decoration: const InputDecoration(labelText: '권한 프리셋'),
                  items: const [
                    DropdownMenuItem(value: 'normal', child: Text('일반')),
                    DropdownMenuItem(value: 'leader', child: Text('팀장')),
                  ],
                  onChanged: (v) => set(() => preset = v ?? 'normal'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: phone,
                  decoration: const InputDecoration(
                    labelText: '초대할 휴대폰 번호 (선택)',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('취소'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('초대 코드 만들기'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    await runAction(context, () async {
      final r =
          (await sb.rpc(
                        'invite_seller',
                        params: {
                          'p_team_id': team,
                          'p_preset': preset,
                          'p_target_phone': phone.text.isEmpty
                              ? null
                              : phone.text,
                        },
                      )
                      as List)
                  .first
              as Map<String, dynamic>;
      final text =
          '장기렌트 판매자 초대코드: ${r['code']}\n앱 회원가입 화면에 입력하세요. (${shortDate(r['expires_at'])}까지)';
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) {
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('초대코드를 만들었습니다'),
            content: SelectableText('$text\n\n위 내용이 복사됐습니다. 문자나 메신저로 보내 주세요.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('닫기'),
              ),
            ],
          ),
        );
      }
    }, then: reload);
  }

  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
    load: () async => List<Map<String, dynamic>>.from(
      await sb
          .from('profiles')
          .select(
            'user_id,name,phone,status,preset,team_id,teams!profiles_team_id_fkey(name)',
          )
          .eq('role', 'seller')
          .order('name'),
    ),
    builder: (context, rows, reload) => ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Panel(
          title: '판매자 ${rows.length}명',
          actions: [
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: () => _invite(context, reload),
              icon: const Icon(Icons.person_add_alt),
              label: const Text('판매자 초대'),
            ),
          ],
          child: SimpleTable(
            columns: const ['이름', '연락처', '팀', '프리셋', '상태', ''],
            rows: [
              for (final r in rows)
                [
                  Text(r['name'] as String),
                  Text(maskPhone(r['phone'] as String)),
                  Text((r['teams'] as Map?)?['name'] as String? ?? '-'),
                  Text(r['preset'] == 'leader' ? '팀장' : '일반'),
                  Text(
                    r['status'] == 'active' ? '활동' : '정지',
                    style: TextStyle(
                      color: r['status'] == 'active'
                          ? AppColors.green
                          : AppColors.red,
                    ),
                  ),
                  TextButton(
                    onPressed: () => runAction(
                      context,
                      () => sb.rpc(
                        'master_set_member_status',
                        params: {
                          'p_user_id': r['user_id'],
                          'p_status': r['status'] == 'active'
                              ? 'suspended'
                              : 'active',
                        },
                      ),
                      then: reload,
                    ),
                    child: Text(r['status'] == 'active' ? '정지' : '해제'),
                  ),
                ],
            ],
          ),
        ),
        Loader<List<Map<String, dynamic>>>(
          load: () async => List<Map<String, dynamic>>.from(
            await sb
                .from('invitations')
                .select()
                .order('created_at', ascending: false)
                .limit(50),
          ),
          builder: (context, inv, _) => Panel(
            title: '초대 내역',
            child: SimpleTable(
              columns: const ['코드', '만료', '사용'],
              rows: [
                for (final i in inv)
                  [
                    SelectableText(i['code'] as String),
                    Text(shortDate(i['expires_at'])),
                    Text(i['used_at'] == null ? '미사용' : '가입 완료'),
                  ],
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class MasterApprovalPage extends StatelessWidget {
  const MasterApprovalPage({super.key});
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
    load: () async => List<Map<String, dynamic>>.from(
      await sb
          .from('vehicles')
          .select(
            'id,title,monthly_price,deposit,term_months,status,created_at,profiles!vehicles_seller_id_fkey(name)',
          )
          .order('created_at', ascending: false),
    ),
    builder: (context, rows, reload) {
      final pending = rows.where((r) => r['status'] == 'pending').toList();
      List<Widget> row(Map<String, dynamic> r, {required bool approve}) => [
        Text(r['title'] as String),
        Text((r['profiles'] as Map?)?['name'] as String? ?? ''),
        Text('${won(r['monthly_price'] as num)} · ${r['term_months']}개월'),
        Text(vehicleStatusLabel[r['status']] ?? ''),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (approve) ...[
              TextButton(
                onPressed: () => runAction(
                  context,
                  () => sb.rpc(
                    'vehicle_approve',
                    params: {'p_vehicle_id': r['id'], 'p_ok': true},
                  ),
                  done: '승인했습니다',
                  then: reload,
                ),
                child: const Text('승인'),
              ),
              TextButton(
                onPressed: () async {
                  final reason = await promptText(
                    context,
                    '반려 사유',
                    hint: '예: 사진 부족',
                  );
                  if (reason == null || reason.isEmpty || !context.mounted) {
                    return;
                  }
                  await runAction(
                    context,
                    () => sb.rpc(
                      'vehicle_approve',
                      params: {
                        'p_vehicle_id': r['id'],
                        'p_ok': false,
                        'p_reason': reason,
                      },
                    ),
                    then: reload,
                  );
                },
                child: const Text('반려'),
              ),
            ] else if (['active', 'hidden'].contains(r['status']))
              TextButton(
                onPressed: () => runAction(
                  context,
                  () => sb.rpc(
                    'vehicle_set_hidden',
                    params: {
                      'p_vehicle_id': r['id'],
                      'p_hidden': r['status'] == 'active',
                    },
                  ),
                  then: reload,
                ),
                child: Text(r['status'] == 'active' ? '숨기기' : '다시 게시'),
              ),
          ],
        ),
      ];
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Panel(
            title: '승인 대기 ${pending.length}대',
            child: SimpleTable(
              columns: const ['매물', '판매자', '조건', '상태', ''],
              rows: [for (final r in pending) row(r, approve: true)],
              empty: '승인할 매물이 없습니다',
            ),
          ),
          Panel(
            title: '조직 매물 전체',
            child: SimpleTable(
              columns: const ['매물', '판매자', '조건', '상태', ''],
              rows: [
                for (final r in rows.where((r) => r['status'] != 'pending'))
                  row(r, approve: false),
              ],
            ),
          ),
        ],
      );
    },
  );
}

class MasterTeamsPage extends StatelessWidget {
  const MasterTeamsPage({super.key, required this.orgId});
  final String orgId;
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
    load: () async => List<Map<String, dynamic>>.from(
      await sb.from('teams').select().order('name'),
    ),
    builder: (context, rows, reload) => ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Panel(
          title: '팀',
          actions: [
            TextButton.icon(
              onPressed: () async {
                final name = await promptText(
                  context,
                  '새 팀 이름',
                  hint: '예: 서울 1팀',
                );
                if (name == null || name.isEmpty || !context.mounted) return;
                await runAction(
                  context,
                  () =>
                      sb.from('teams').insert({'org_id': orgId, 'name': name}),
                  then: reload,
                );
              },
              icon: const Icon(Icons.add),
              label: const Text('팀 추가'),
            ),
          ],
          child: SimpleTable(
            columns: const ['팀 이름', ''],
            rows: [
              for (final t in rows)
                [
                  Text(t['name'] as String),
                  TextButton(
                    onPressed: () async {
                      final name = await promptText(
                        context,
                        '팀 이름 바꾸기',
                        initial: t['name'] as String,
                      );
                      if (name == null || name.isEmpty || !context.mounted) {
                        return;
                      }
                      await runAction(
                        context,
                        () => sb
                            .from('teams')
                            .update({'name': name})
                            .eq('id', t['id']),
                        then: reload,
                      );
                    },
                    child: const Text('이름 변경'),
                  ),
                ],
            ],
          ),
        ),
      ],
    ),
  );
}

/// 판매자 권한 프리셋: 조직별로 전체 기본값을 덮어씀
class MasterPresetsPage extends StatelessWidget {
  const MasterPresetsPage({super.key, required this.orgId});
  final String orgId;
  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
    load: () async => {
      'perms': await sb.from('permissions').select().order('key'),
      'rp': await sb.from('role_permissions').select().eq('role', 'seller'),
    },
    builder: (context, d, reload) {
      final rp = List<Map<String, dynamic>>.from(d['rp'] as List);
      bool enabled(String preset, String key) {
        final org = rp.where(
          (r) =>
              r['preset'] == preset &&
              r['permission_key'] == key &&
              r['org_id'] == orgId,
        );
        if (org.isNotEmpty) return org.first['enabled'] as bool;
        return rp.any(
          (r) =>
              r['preset'] == preset &&
              r['permission_key'] == key &&
              r['org_id'] == null &&
              r['enabled'] == true,
        );
      }

      Future<void> toggle(String preset, String key, bool v) async {
        final org = rp.where(
          (r) =>
              r['preset'] == preset &&
              r['permission_key'] == key &&
              r['org_id'] == orgId,
        );
        if (org.isNotEmpty) {
          await sb
              .from('role_permissions')
              .update({'enabled': v})
              .eq('id', org.first['id']);
        } else {
          await sb.from('role_permissions').insert({
            'role': 'seller',
            'preset': preset,
            'permission_key': key,
            'org_id': orgId,
            'enabled': v,
          });
        }
      }

      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Panel(
            title: '판매자 권한 프리셋',
            child: SimpleTable(
              columns: const ['권한', '일반', '팀장'],
              rows: [
                for (final p in d['perms'] as List)
                  [
                    Text(p['description'] as String),
                    for (final preset in ['normal', 'leader'])
                      Switch(
                        value: enabled(preset, p['key'] as String),
                        onChanged: (v) => runAction(
                          context,
                          () => toggle(preset, p['key'] as String, v),
                          then: reload,
                        ),
                      ),
                  ],
              ],
            ),
          ),
        ],
      );
    },
  );
}

/// 계약 보고서: 최고마스터가 공개한 항목만 보이고, 다운로드는 따로 허용돼야 함
class MasterReportPage extends StatefulWidget {
  const MasterReportPage({super.key});
  @override
  State<MasterReportPage> createState() => _MasterReportPageState();
}

class _MasterReportPageState extends State<MasterReportPage> {
  DateTimeRange _range = DateTimeRange(
    start: DateTime(DateTime.now().year, 1, 1),
    end: DateTime.now(),
  );
  String _item = 'count';
  Map<String, dynamic>? _result;
  String? _error;

  String _d(DateTime d) => d.toIso8601String().substring(0, 10);

  Future<void> _run() async {
    setState(() {
      _error = null;
      _result = null;
    });
    try {
      final r = await sb.rpc(
        'report_contracts',
        params: {
          'p_from': _d(_range.start),
          'p_to': _d(_range.end),
          'p_item': _item,
        },
      );
      setState(() => _result = r as Map<String, dynamic>);
    } catch (e) {
      setState(
        () => _error = e.toString().contains('REPORT_NOT_ALLOWED')
            ? '이 항목은 공개되지 않았습니다'
            : friendlyError(e),
      );
    }
  }

  Future<void> _download() async {
    await runAction(context, () async {
      // CSV는 report-export 함수가 can_download를 확인한 뒤 만듦
      await Api.downloadCsv(
        'report-export',
        {'from': _d(_range.start), 'to': _d(_range.end), 'item': _item},
        'report_${_item}_${_d(_range.start)}_${_d(_range.end)}.csv',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = _result?['data'];
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Panel(
          title: '계약 보고서',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                    ),
                    onPressed: () async {
                      final r = await showDateRangePicker(
                        context: context,
                        firstDate: DateTime(2024),
                        lastDate: DateTime(2100),
                        initialDateRange: _range,
                      );
                      if (r != null) setState(() => _range = r);
                    },
                    icon: const Icon(Icons.date_range),
                    label: Text('${_d(_range.start)} ~ ${_d(_range.end)}'),
                  ),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'count', label: Text('건수')),
                      ButtonSegment(value: 'amount', label: Text('금액')),
                      ButtonSegment(value: 'per_seller', label: Text('판매자별')),
                      ButtonSegment(value: 'full', label: Text('전체')),
                    ],
                    selected: {_item},
                    onSelectionChanged: (s) => setState(() => _item = s.first),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(100, 44),
                    ),
                    onPressed: _run,
                    child: const Text('조회'),
                  ),
                  TextButton.icon(
                    onPressed: _download,
                    icon: const Icon(Icons.download),
                    label: const Text('CSV'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_error != null)
                Text(
                  _error!,
                  style: const TextStyle(color: AppColors.textMuted),
                ),
              if (data is Map)
                Wrap(
                  spacing: 12,
                  children: [
                    if (data['contract_count'] != null)
                      StatTile('확정 계약', '${data['contract_count']}건'),
                    if (data['contract_amount'] != null)
                      StatTile('계약 금액', won(data['contract_amount'] as num)),
                  ],
                ),
              if (data is List && _item == 'per_seller')
                SimpleTable(
                  columns: const ['판매자', '건수', '금액'],
                  rows: [
                    for (final r in data)
                      [
                        Text('${r['name']}'),
                        Text('${r['contract_count']}'),
                        Text(won(r['contract_amount'] as num)),
                      ],
                  ],
                ),
              if (data is List && _item == 'full')
                SimpleTable(
                  columns: const ['확정일', '월 요금', '기간', '총액', '상태'],
                  rows: [
                    for (final r in data)
                      [
                        Text(shortDate(r['verified_at'])),
                        Text(won(r['monthly_price'] as num)),
                        Text('${r['term_months']}개월'),
                        Text(won(r['total_amount'] as num)),
                        Text('${r['status']}'),
                      ],
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 끝난 계약 서류 정리: 구분값별 일괄 소프트 삭제 (미리보기 후 실행)
class MasterDocCleanupPage extends StatelessWidget {
  const MasterDocCleanupPage({super.key});
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
    load: () async => List<Map<String, dynamic>>.from(
      await sb
          .from('doc_types')
          .select('id,name,applies_to')
          .order('sort_order'),
    ),
    builder: (context, types, reload) => ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Panel(
          title: '끝난 계약 서류 일괄 삭제',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '만료되거나 취소된 계약의 서류만 대상입니다. 지워도 보관 기간 동안은 서버에 파일이 남습니다.',
                style: TextStyle(fontSize: 13, color: AppColors.textMuted),
              ),
              const SizedBox(height: 12),
              SimpleTable(
                columns: const ['구분값', ''],
                rows: [
                  for (final t in types.where(
                    (t) => (t['applies_to'] as List).any(
                      (a) => a == 'contract_doc' || a == 'signed_upload',
                    ),
                  ))
                    [
                      Text(t['name'] as String),
                      TextButton(
                        onPressed: () async {
                          final pv =
                              (await sb.rpc(
                                            'doc_bulk_preview',
                                            params: {'p_doc_type_id': t['id']},
                                          )
                                          as List)
                                      .first
                                  as Map;
                          if (!context.mounted) return;
                          final ok = await confirm(
                            context,
                            '${t['name']} 일괄 삭제',
                            '${pv['doc_count']}건, ${((pv['total_bytes'] as num) / 1024 / 1024).toStringAsFixed(1)}MB를 삭제합니다.',
                          );
                          if (!ok || !context.mounted) return;
                          await runAction(
                            context,
                            () => sb.rpc(
                              'doc_bulk_soft_delete',
                              params: {'p_doc_type_id': t['id']},
                            ),
                            done: '삭제했습니다',
                          );
                        },
                        child: const Text('미리보기 후 삭제'),
                      ),
                    ],
                ],
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// 조직 전용 구분값 (공통 구분값은 읽기만)
class MasterDocTypesPage extends StatelessWidget {
  const MasterDocTypesPage({super.key, required this.orgId});
  final String orgId;

  static const appliesLabel = {
    'contract_doc': '계약 서류',
    'signed_upload': '서명본',
    'seller_vault': '보관함',
    'vehicle_image': '차량 사진',
  };

  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
    load: () async => List<Map<String, dynamic>>.from(
      await sb.from('doc_types').select().order('sort_order'),
    ),
    builder: (context, rows, reload) => ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Panel(
          title: '서류·이미지 구분값',
          actions: [
            TextButton.icon(
              onPressed: () async {
                final name = await promptText(
                  context,
                  '조직 전용 구분값 이름',
                  hint: '예: 보험 서류',
                );
                if (name == null || name.isEmpty || !context.mounted) return;
                await runAction(
                  context,
                  () => sb.from('doc_types').insert({
                    'name': name,
                    'applies_to': ['contract_doc', 'seller_vault'],
                    'org_id': orgId,
                    'created_by_kind': 'master',
                    'created_by': sb.auth.currentUser!.id,
                    'sort_order': 100,
                  }),
                  then: reload,
                );
              },
              icon: const Icon(Icons.add),
              label: const Text('추가'),
            ),
          ],
          child: SimpleTable(
            columns: const ['이름', '쓰는 곳', '범위', '사용', ''],
            rows: [
              for (final t in rows)
                [
                  Text(t['name'] as String),
                  Text(
                    (t['applies_to'] as List)
                        .map((a) => appliesLabel[a] ?? a)
                        .join(', '),
                  ),
                  Text(t['org_id'] == null ? '공통' : '우리 조직'),
                  t['org_id'] == null
                      ? Text(t['is_active'] == true ? '사용' : '꺼짐')
                      : Switch(
                          value: t['is_active'] as bool,
                          onChanged: (v) => runAction(
                            context,
                            () => sb
                                .from('doc_types')
                                .update({'is_active': v})
                                .eq('id', t['id']),
                            then: reload,
                          ),
                        ),
                  if (t['org_id'] == null)
                    const SizedBox.shrink()
                  else
                    TextButton(
                      onPressed: () async {
                        final name = await promptText(
                          context,
                          '이름 바꾸기',
                          initial: t['name'] as String,
                        );
                        if (name == null || name.isEmpty || !context.mounted) {
                          return;
                        }
                        await runAction(
                          context,
                          () => sb
                              .from('doc_types')
                              .update({'name': name})
                              .eq('id', t['id']),
                          then: reload,
                        );
                      },
                      child: const Text('이름 변경'),
                    ),
                ],
            ],
          ),
        ),
      ],
    ),
  );
}

/// 감사 로그: 최고마스터 작업은 "시스템"으로만 표시
class MasterAuditPage extends StatelessWidget {
  const MasterAuditPage({super.key});
  static const actor = {
    'system': '시스템',
    'master': '마스터',
    'seller': '판매자',
    'user': '고객',
  };
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
    load: () async => List<Map<String, dynamic>>.from(
      await sb
          .from('audit_logs')
          .select('created_at,actor_kind,action,target_table')
          .order('created_at', ascending: false)
          .limit(300),
    ),
    builder: (context, rows, reload) => ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Panel(
          title: '감사 로그 (최근 300건)',
          actions: [
            IconButton(
              onPressed: reload,
              icon: const Icon(Icons.refresh),
              tooltip: '새로 고침',
            ),
          ],
          child: SimpleTable(
            columns: const ['시각', '누가', '무엇을', '대상'],
            rows: [
              for (final r in rows)
                [
                  Text(shortDate(r['created_at'])),
                  Text(actor[r['actor_kind']] ?? ''),
                  Text(r['action'] as String),
                  Text(
                    (r['target_table'] as String? ?? '').replaceFirst(
                      'public.',
                      '',
                    ),
                  ),
                ],
            ],
          ),
        ),
      ],
    ),
  );
}
