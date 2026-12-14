import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../console/widgets.dart';

/// 최고마스터 API 호출 (admin Edge Function)
Future<T> adm<T>(
  String action, [
  Map<String, dynamic> params = const {},
]) async {
  final r = await Api.invoke('admin', {'action': action, ...params});
  return r['data'] as T;
}

List<Map<String, dynamic>> _rows(dynamic v) =>
    List<Map<String, dynamic>>.from(v as List);
String _mb(num b) => '${(b / 1024 / 1024).toStringAsFixed(0)}MB';

// ---------------------------------------------------------------- 전체 현황
class SuperDashboardPage extends StatelessWidget {
  const SuperDashboardPage({super.key});
  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
    load: () => adm<Map<String, dynamic>>('dashboard'),
    builder: (context, d, reload) {
      final u = d['users'] as Map,
          v = d['vehicles'] as Map,
          c = d['contracts'] as Map,
          m = d['money'] as Map;
      final usage = d['usage'] as Map;
      Widget bar(String label, num used, num limit) {
        final ratio = (used / limit).clamp(0, 1).toDouble();
        final warn = ratio >= 0.8;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$label ${_mb(used)} / ${_mb(limit)}${warn ? '  · 80% 넘음, Pro 전환 검토' : ''}',
                style: TextStyle(
                  fontSize: 13,
                  color: warn ? AppColors.red : AppColors.textSub,
                ),
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: ratio,
                minHeight: 8,
                color: warn ? AppColors.red : AppColors.blue,
                backgroundColor: AppColors.chip,
              ),
            ],
          ),
        );
      }

      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              StatTile('고객', '${u['users']}명'),
              StatTile('판매자', '${u['sellers']}명'),
              StatTile('마스터', '${u['masters']}명'),
              StatTile('게시 매물', '${v['active']}대'),
              StatTile('승인 대기', '${v['pending']}대', color: AppColors.orange),
              StatTile('확정 계약', '${c['verified']}건'),
              StatTile('이번 달 확정', '${c['this_month']}건', color: AppColors.blue),
              StatTile('수수료 합계', won(m['commission_total'] as num)),
              StatTile(
                '지급 예정',
                won(m['expected'] as num),
                color: AppColors.orange,
              ),
            ],
          ),
          const SizedBox(height: 16),
          Panel(
            title: '무료 플랜 사용량',
            child: Column(
              children: [
                bar(
                  '파일',
                  usage['storage_bytes'] as num,
                  usage['storage_limit'] as num,
                ),
                bar('DB', usage['db_bytes'] as num, usage['db_limit'] as num),
              ],
            ),
          ),
          Panel(
            title: '조직별 실적',
            child: SimpleTable(
              columns: const ['조직', '확정 계약', '계약 금액'],
              rows: [
                for (final o in _rows(d['orgs']))
                  [
                    Text('${o['name']}'),
                    Text('${o['contracts']}건'),
                    Text(won(num.parse('${o['amount']}'))),
                  ],
              ],
            ),
          ),
        ],
      );
    },
  );
}

// ---------------------------------------------------------------- 공개 설정·가입 정책
class SuperPolicyPage extends StatelessWidget {
  const SuperPolicyPage({super.key});
  static const itemLabel = {
    'count': '계약 건수',
    'amount': '계약 금액',
    'per_seller': '판매자별',
    'full': '전체 내역',
  };
  static const modeLabel = {
    'open': '자유 가입',
    'invite_only': '초대코드만',
    'closed': '가입 막기',
  };

  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
    load: () async => {
      'rv': await adm('report_visibility.list'),
      'sp': await adm('signup_policy.list'),
    },
    builder: (context, d, reload) => ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Panel(
          title: '보고서 공개 설정',
          child: SimpleTable(
            columns: const ['대상', '항목', '조직', '열람', '다운로드', '공개 기간'],
            rows: [
              for (final r in _rows(d['rv']))
                [
                  Text(r['role'] == 'master' ? '마스터' : '판매자'),
                  Text(itemLabel[r['item']] ?? ''),
                  Text(r['org_id'] == null ? '전체' : '지정 조직'),
                  Switch(
                    value: r['can_view'] as bool,
                    onChanged: (v) => runAction(
                      context,
                      () => adm('report_visibility.update', {
                        'id': r['id'],
                        'can_view': v,
                      }),
                      then: reload,
                    ),
                  ),
                  Switch(
                    value: r['can_download'] as bool,
                    onChanged: (v) => runAction(
                      context,
                      () => adm('report_visibility.update', {
                        'id': r['id'],
                        'can_download': v,
                      }),
                      then: reload,
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      final range = await showDateRangePicker(
                        context: context,
                        firstDate: DateTime(2024),
                        lastDate: DateTime(2100),
                      );
                      if (!context.mounted) return;
                      await runAction(
                        context,
                        () => adm('report_visibility.update', {
                          'id': r['id'],
                          'period_start': range?.start
                              .toIso8601String()
                              .substring(0, 10),
                          'period_end': range?.end.toIso8601String().substring(
                            0,
                            10,
                          ),
                        }),
                        then: reload,
                      );
                    },
                    child: Text(
                      r['period_start'] == null
                          ? '기간 제한 없음'
                          : '${r['period_start']} ~ ${r['period_end']}',
                    ),
                  ),
                ],
            ],
          ),
        ),
        Panel(
          title: '가입 정책',
          actions: [
            TextButton.icon(
              onPressed: () => runAction(context, () async {
                final r = await adm<Map<String, dynamic>>('invite.user_code', {
                  'max_uses': 100,
                  'expires_days': 30,
                });
                await Clipboard.setData(
                  ClipboardData(text: r['code'] as String),
                );
                if (context.mounted) {
                  await showDialog<void>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: const Text('고객 초대코드 (복사됨)'),
                      content: SelectableText(
                        '${r['code']}\n100회 사용 가능 · ${shortDate(r['expires_at'])}까지',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(c),
                          child: const Text('닫기'),
                        ),
                      ],
                    ),
                  );
                }
              }),
              icon: const Icon(Icons.confirmation_number_outlined),
              label: const Text('고객 초대코드 만들기'),
            ),
          ],
          child: SimpleTable(
            columns: const ['대상', '방식'],
            rows: [
              for (final p in _rows(d['sp']))
                [
                  Text(p['target'] == 'user' ? '고객' : '판매자·마스터'),
                  DropdownButton<String>(
                    value: p['mode'] as String,
                    items: [
                      for (final e in modeLabel.entries)
                        DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => runAction(
                      context,
                      () => adm('signup_policy.update', {
                        'target': p['target'],
                        'mode': v,
                      }),
                      then: reload,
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

// ---------------------------------------------------------------- 조직·카테고리·구분값·감사 로그
class SuperOrgPage extends StatelessWidget {
  const SuperOrgPage({super.key});
  @override
  Widget build(BuildContext context) => const DefaultTabController(
    length: 5,
    child: Column(
      children: [
        TabBar(
          isScrollable: true,
          tabs: [
            Tab(text: '조직'),
            Tab(text: '계정'),
            Tab(text: '카테고리'),
            Tab(text: '구분값'),
            Tab(text: '감사 로그'),
          ],
        ),
        Expanded(
          child: TabBarView(
            children: [_Orgs(), _Users(), _Categories(), _DocTypes(), _Audit()],
          ),
        ),
      ],
    ),
  );
}

Future<void> _showCode(BuildContext context, String title, Map inv) async {
  final text = '초대코드: ${inv['code']} (${shortDate(inv['expires_at'])}까지)';
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) {
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: SelectableText(
          '$text\n\n복사됐습니다. 마스터에게 보내 주세요. 앱이나 마스터 웹 가입에서 이 코드로 가입합니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('닫기'),
          ),
        ],
      ),
    );
  }
}

class _Orgs extends StatelessWidget {
  const _Orgs();
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
    load: () async => _rows(await adm('orgs.list')),
    builder: (context, rows, reload) => ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Panel(
          title: '판매 조직',
          actions: [
            TextButton.icon(
              onPressed: () async {
                final name = await promptText(
                  context,
                  '새 조직 이름',
                  hint: '예: 서울 오토',
                );
                if (name == null || name.isEmpty || !context.mounted) return;
                await runAction(context, () async {
                  final r = await adm<Map<String, dynamic>>('orgs.create', {
                    'name': name,
                    'can_invite_sellers': true,
                  });
                  if (context.mounted) {
                    await _showCode(
                      context,
                      '조직을 만들었습니다 · 마스터 초대코드',
                      r['master_invite'] as Map,
                    );
                  }
                }, then: reload);
              },
              icon: const Icon(Icons.add_business_outlined),
              label: const Text('조직·마스터 만들기'),
            ),
          ],
          child: SimpleTable(
            columns: const ['조직', '판매자 초대', '상태', ''],
            rows: [
              for (final o in rows)
                [
                  Text(o['name'] as String),
                  Switch(
                    value: o['can_invite_sellers'] as bool,
                    onChanged: (v) => runAction(
                      context,
                      () => adm('orgs.upsert', {
                        'id': o['id'],
                        'can_invite_sellers': v,
                      }),
                      then: reload,
                    ),
                  ),
                  Switch(
                    value: o['status'] == 'active',
                    onChanged: (v) => runAction(
                      context,
                      () => adm('orgs.upsert', {
                        'id': o['id'],
                        'status': v ? 'active' : 'suspended',
                      }),
                      then: reload,
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        onPressed: () => runAction(context, () async {
                          final r = await adm<Map<String, dynamic>>(
                            'invite.master',
                            {'org_id': o['id']},
                          );
                          if (context.mounted) {
                            await _showCode(context, '마스터 초대코드', r);
                          }
                        }),
                        child: const Text('마스터 초대'),
                      ),
                      TextButton(
                        onPressed: () => runAction(context, () async {
                          final r = await adm<Map<String, dynamic>>(
                            'invite.seller',
                            {'org_id': o['id']},
                          );
                          if (context.mounted) {
                            await _showCode(context, '판매자 초대코드', r);
                          }
                        }),
                        child: const Text('판매자 초대'),
                      ),
                    ],
                  ),
                ],
            ],
          ),
        ),
      ],
    ),
  );
}

class _Users extends StatelessWidget {
  const _Users();
  static const roleLabel = {'user': '고객', 'seller': '판매자', 'master': '마스터'};
  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
    load: () async => {
      'users': await adm('users.list'),
      'orgs': await adm('orgs.list'),
    },
    builder: (context, d, reload) {
      final orgs = _rows(d['orgs']);
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Panel(
            title: '계정',
            child: SimpleTable(
              columns: const ['이름', '휴대폰', '역할', '조직', '상태', ''],
              rows: [
                for (final u in _rows(d['users']))
                  [
                    Text(u['name'] as String),
                    Text(u['phone'] as String),
                    Text(roleLabel[u['role']] ?? ''),
                    Text(u['org_name'] as String? ?? '-'),
                    DropdownButton<String>(
                      value: u['status'] as String,
                      items: const [
                        DropdownMenuItem(value: 'active', child: Text('활동')),
                        DropdownMenuItem(value: 'suspended', child: Text('정지')),
                        DropdownMenuItem(value: 'withdrawn', child: Text('탈퇴')),
                      ],
                      onChanged: (v) => runAction(
                        context,
                        () => adm('users.set_status', {
                          'user_id': u['user_id'],
                          'status': v,
                        }),
                        then: reload,
                      ),
                    ),
                    if (u['role'] == 'user')
                      PopupMenuButton<String>(
                        tooltip: '판매자로 전환',
                        icon: const Icon(Icons.swap_horiz),
                        itemBuilder: (_) => [
                          for (final o in orgs)
                            PopupMenuItem(
                              value: o['id'] as String,
                              child: Text('${o['name']} 판매자로'),
                            ),
                        ],
                        onSelected: (org) => runAction(
                          context,
                          () => adm('users.set_role', {
                            'user_id': u['user_id'],
                            'role': 'seller',
                            'org_id': org,
                          }),
                          then: reload,
                        ),
                      )
                    else if (u['role'] == 'seller')
                      TextButton(
                        onPressed: () => runAction(
                          context,
                          () => adm('users.set_role', {
                            'user_id': u['user_id'],
                            'role': 'user',
                          }),
                          then: reload,
                        ),
                        child: const Text('고객으로 전환'),
                      )
                    else
                      const SizedBox.shrink(),
                  ],
              ],
            ),
          ),
        ],
      );
    },
  );
}

class _Categories extends StatelessWidget {
  const _Categories();
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
    load: () async => _rows(await adm('categories.list')),
    builder: (context, rows, reload) {
      Future<void> add(String? parent, int level) async {
        final name = await promptText(
          context,
          '${const {1: '대', 2: '중', 3: '소'}[level]}분류 추가',
        );
        if (name == null || name.isEmpty || !context.mounted) return;
        await runAction(
          context,
          () => adm('categories.upsert', {
            'parent_id': parent,
            'level': level,
            'name': name,
            'sort_order': 99,
          }),
          then: reload,
        );
      }

      List<Widget> tree(String? parent, int level) => [
        for (final c in rows.where(
          (c) => c['parent_id'] == parent && c['level'] == level,
        )) ...[
          Padding(
            padding: EdgeInsets.only(left: (level - 1) * 28.0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    c['name'] as String,
                    style: TextStyle(
                      fontWeight: level == 1
                          ? FontWeight.w700
                          : FontWeight.w400,
                      color: c['is_active'] == true
                          ? AppColors.text
                          : AppColors.textMuted,
                    ),
                  ),
                ),
                if (level < 3)
                  TextButton(
                    onPressed: () => add(c['id'] as String, level + 1),
                    child: const Text('하위 추가'),
                  ),
                TextButton(
                  onPressed: () async {
                    final name = await promptText(
                      context,
                      '이름 바꾸기',
                      initial: c['name'] as String,
                    );
                    if (name == null || name.isEmpty || !context.mounted) {
                      return;
                    }
                    await runAction(
                      context,
                      () => adm('categories.upsert', {
                        'id': c['id'],
                        'name': name,
                      }),
                      then: reload,
                    );
                  },
                  child: const Text('이름'),
                ),
                Switch(
                  value: c['is_active'] as bool,
                  onChanged: (v) => runAction(
                    context,
                    () => adm('categories.upsert', {
                      'id': c['id'],
                      'is_active': v,
                    }),
                    then: reload,
                  ),
                ),
              ],
            ),
          ),
          ...tree(c['id'] as String, level + 1),
        ],
      ];
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Panel(
            title: '차량 카테고리 (대·중·소)',
            actions: [
              TextButton.icon(
                onPressed: () => add(null, 1),
                icon: const Icon(Icons.add),
                label: const Text('대분류 추가'),
              ),
            ],
            child: Column(children: tree(null, 1)),
          ),
        ],
      );
    },
  );
}

class _DocTypes extends StatelessWidget {
  const _DocTypes();
  static const applies = {
    'contract_doc': '계약 서류',
    'signed_upload': '서명본',
    'seller_vault': '보관함',
    'vehicle_image': '차량 사진',
  };
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
    load: () async => _rows(await adm('doc_types.list')),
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
                  '공통 구분값 이름',
                  hint: '예: 보험 증권',
                );
                if (name == null || name.isEmpty || !context.mounted) return;
                await runAction(
                  context,
                  () => adm('doc_types.upsert', {
                    'name': name,
                    'applies_to': ['contract_doc', 'seller_vault'],
                    'sort_order': 99,
                  }),
                  then: reload,
                );
              },
              icon: const Icon(Icons.add),
              label: const Text('공통 구분값 추가'),
            ),
          ],
          child: SimpleTable(
            columns: const ['이름', '쓰는 곳', '범위', '서명 필요', '사용', ''],
            rows: [
              for (final t in rows)
                [
                  Text(t['name'] as String),
                  Wrap(
                    spacing: 4,
                    children: [
                      for (final e in applies.entries)
                        FilterChip(
                          label: Text(
                            e.value,
                            style: const TextStyle(fontSize: 11),
                          ),
                          selected: (t['applies_to'] as List).contains(e.key),
                          onSelected: (on) {
                            final list = List<String>.from(
                              t['applies_to'] as List,
                            );
                            on ? list.add(e.key) : list.remove(e.key);
                            if (list.isEmpty) return;
                            runAction(
                              context,
                              () => adm('doc_types.upsert', {
                                'id': t['id'],
                                'applies_to': list,
                              }),
                              then: reload,
                            );
                          },
                        ),
                    ],
                  ),
                  Text(t['org_id'] == null ? '공통' : '조직 전용'),
                  Switch(
                    value: t['requires_signature'] as bool,
                    onChanged: (v) => runAction(
                      context,
                      () => adm('doc_types.upsert', {
                        'id': t['id'],
                        'requires_signature': v,
                      }),
                      then: reload,
                    ),
                  ),
                  Switch(
                    value: t['is_active'] as bool,
                    onChanged: (v) => runAction(
                      context,
                      () => adm('doc_types.upsert', {
                        'id': t['id'],
                        'is_active': v,
                      }),
                      then: reload,
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        onPressed: () async {
                          final name = await promptText(
                            context,
                            '이름 바꾸기',
                            initial: t['name'] as String,
                          );
                          if (name == null ||
                              name.isEmpty ||
                              !context.mounted) {
                            return;
                          }
                          await runAction(
                            context,
                            () => adm('doc_types.upsert', {
                              'id': t['id'],
                              'name': name,
                            }),
                            then: reload,
                          );
                        },
                        child: const Text('이름'),
                      ),
                      TextButton(
                        onPressed: () => _bulk(context, t),
                        child: const Text('일괄·영구 삭제'),
                      ),
                    ],
                  ),
                ],
            ],
          ),
        ),
      ],
    ),
  );

  /// 구분값별 일괄 소프트 삭제, 지금 영구 삭제(파일 제거)
  static Future<void> _bulk(
    BuildContext context,
    Map<String, dynamic> t,
  ) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(t['name'] as String),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, 'soft'),
            child: const Text('끝난 계약의 이 구분 서류 일괄 삭제 (파일은 보관)'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, 'purge'),
            child: const Text('삭제된 이 구분 파일을 지금 영구 삭제 (용량 확보)'),
          ),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    if (choice == 'soft') {
      final pv = await adm<Map<String, dynamic>>('docs.bulk_preview', {
        'doc_type_id': t['id'],
      });
      if (!context.mounted) return;
      if (!await confirm(
        context,
        '일괄 삭제',
        '${pv['doc_count']}건, ${_mb(num.parse('${pv['total_bytes']}'))}를 삭제합니다.',
      )) {
        return;
      }
      if (!context.mounted) return;
      await runAction(
        context,
        () => adm('docs.bulk_delete', {'doc_type_id': t['id']}),
        done: '삭제했습니다',
      );
    } else {
      final pv = await Api.invoke('purge-documents', {
        'doc_type_id': t['id'],
        'now': true,
        'dry_run': true,
      });
      if (!context.mounted) return;
      if (!await confirm(
        context,
        '지금 영구 삭제',
        '${pv['count']}개 파일, ${_mb(pv['total_bytes'] as num)}를 서버에서 지웁니다. 되돌릴 수 없습니다.',
      )) {
        return;
      }
      if (!context.mounted) return;
      await runAction(
        context,
        () => Api.invoke('purge-documents', {
          'doc_type_id': t['id'],
          'now': true,
        }),
        done: '영구 삭제했습니다',
      );
    }
  }
}

class _Audit extends StatefulWidget {
  const _Audit();
  @override
  State<_Audit> createState() => _AuditState();
}

class _AuditState extends State<_Audit> {
  String? _table;
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
    key: ValueKey(_table),
    load: () async =>
        _rows(await adm('audit.search', {'table': _table, 'limit': 300})),
    builder: (context, rows, reload) => ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Panel(
          title: '감사 로그',
          actions: [
            DropdownButton<String?>(
              value: _table,
              hint: const Text('전체'),
              items: const [
                DropdownMenuItem(value: null, child: Text('전체')),
                DropdownMenuItem(value: 'public.contracts', child: Text('계약')),
                DropdownMenuItem(
                  value: 'public.contract_documents',
                  child: Text('계약 서류'),
                ),
                DropdownMenuItem(
                  value: 'public.signed_uploads',
                  child: Text('서명본'),
                ),
                DropdownMenuItem(value: 'public.profiles', child: Text('계정')),
                DropdownMenuItem(value: 'public.vehicles', child: Text('매물')),
                DropdownMenuItem(
                  value: 'ops.commission_rules',
                  child: Text('수수료 규칙'),
                ),
                DropdownMenuItem(
                  value: 'ops.settlement_records',
                  child: Text('정산'),
                ),
              ],
              onChanged: (v) => setState(() => _table = v),
            ),
          ],
          child: SimpleTable(
            columns: const ['시각', '행위자', '작업', '대상', '내용'],
            rows: [
              for (final r in rows)
                [
                  Text(shortDate(r['created_at'])),
                  Text('${r['actor_kind']}'),
                  Text('${r['action']}'),
                  Text('${r['target_table']}'),
                  TextButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: const Text('변경 내용'),
                        content: SingleChildScrollView(
                          child: SelectableText(
                            const JsonEncoder.withIndent('  ').convert({
                              'before': r['before'],
                              'after': r['after'],
                            }),
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                            ),
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(c),
                            child: const Text('닫기'),
                          ),
                        ],
                      ),
                    ),
                    child: const Text('보기'),
                  ),
                ],
            ],
          ),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------- 수익 관리
class SuperRevenuePage extends StatelessWidget {
  const SuperRevenuePage({super.key});
  static const calcLabel = {'percent': '정률', 'flat': '정액', 'tiered': '구간별'};
  static const stLabel = {
    'expected': '예정',
    'confirmed': '확정',
    'paid': '지급',
    'void': '무효',
  };

  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
    load: () async => {
      'rules': await adm('commission.list'),
      'overlaps': await adm('commission.overlaps'),
      'settlements': await adm('settlements.list'),
      'orgs': await adm('orgs.list'),
      'cats': await adm('categories.list'),
    },
    builder: (context, d, reload) {
      final orgs = _rows(d['orgs']), cats = _rows(d['cats']);
      String orgName(Object? id) => id == null
          ? '전체'
          : (orgs.firstWhere(
                  (o) => o['id'] == id,
                  orElse: () => {'name': '?'},
                )['name']
                as String);
      String catName(Object? id) => id == null
          ? '전체'
          : (cats.firstWhere(
                  (c) => c['id'] == id,
                  orElse: () => {'name': '?'},
                )['name']
                as String);
      String amount(Map r) => switch (r['calc_type']) {
        'percent' => '${(r['rate_bp'] as num) / 100}%',
        'flat' => won(r['flat_amount'] as num),
        _ => '구간 ${(r['tiers'] as List?)?.length ?? 0}개',
      };
      final overlaps = _rows(d['overlaps']);
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Panel(
            title: '수수료 규칙',
            actions: [
              TextButton.icon(
                onPressed: () async {
                  final cid = await promptText(
                    context,
                    '적용 규칙 미리보기',
                    hint: '계약 ID',
                  );
                  if (cid == null || cid.isEmpty || !context.mounted) return;
                  await runAction(context, () async {
                    final r = await adm<Map<String, dynamic>>(
                      'commission.preview',
                      {'contract_id': cid},
                    );
                    if (!context.mounted) return;
                    await showDialog<void>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: const Text('적용될 규칙'),
                        content: Text(
                          r['rule'] == null
                              ? '맞는 규칙이 없어 기본 수수료가 적용됩니다'
                              : '${(r['rule'] as Map)['name']}\n수수료 ${won(num.parse('${(r['calc'] as Map)['commission']}'))}',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(c),
                            child: const Text('닫기'),
                          ),
                        ],
                      ),
                    );
                  });
                },
                icon: const Icon(Icons.calculate_outlined),
                label: const Text('미리보기'),
              ),
              TextButton.icon(
                onPressed: () async {
                  final r = await showDialog<Map<String, dynamic>>(
                    context: context,
                    builder: (_) => _RuleDialog(orgs: orgs, cats: cats),
                  );
                  if (r == null || !context.mounted) return;
                  await runAction(
                    context,
                    () => adm('commission.upsert', r),
                    then: reload,
                  );
                },
                icon: const Icon(Icons.add),
                label: const Text('규칙 추가'),
              ),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (overlaps.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      '기간이 겹치는 같은 조건 규칙: ${overlaps.map((o) => '${o['a_name']} ↔ ${o['b_name']}').join(', ')}',
                      style: const TextStyle(
                        color: AppColors.orange,
                        fontSize: 13,
                      ),
                    ),
                  ),
                SimpleTable(
                  columns: const [
                    '이름',
                    '방식',
                    '수수료',
                    '조직',
                    '카테고리',
                    '기간',
                    '우선',
                    '사용',
                    '',
                  ],
                  rows: [
                    for (final r in _rows(d['rules']))
                      [
                        Text(r['name'] as String),
                        Text(calcLabel[r['calc_type']] ?? ''),
                        Text(amount(r)),
                        Text(orgName(r['org_id'])),
                        Text(catName(r['category_id'])),
                        Text('${r['valid_from']} ~ ${r['valid_to'] ?? ''}'),
                        Text('${r['priority']}'),
                        Switch(
                          value: r['is_active'] as bool,
                          onChanged: (v) => runAction(
                            context,
                            () => adm('commission.upsert', {
                              'id': r['id'],
                              'is_active': v,
                            }),
                            then: reload,
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            final copy = Map<String, dynamic>.from(r)
                              ..remove('id')
                              ..remove('created_at')
                              ..remove('updated_at');
                            copy['name'] = '${r['name']} (복제)';
                            runAction(
                              context,
                              () => adm('commission.upsert', copy),
                              then: reload,
                            );
                          },
                          child: const Text('복제'),
                        ),
                      ],
                  ],
                ),
              ],
            ),
          ),
          Panel(
            title: '정산',
            child: SimpleTable(
              columns: const ['확정일', '계약 금액', '수수료', '규칙', '상태', ''],
              rows: [
                for (final s in _rows(d['settlements']))
                  [
                    Text(shortDate(s['verified_at'])),
                    Text(won(num.parse('${s['total_amount']}'))),
                    Text(won(num.parse('${s['commission_amount']}'))),
                    Text('${(s['rule_snapshot'] as Map?)?['name'] ?? ''}'),
                    Text(stLabel[s['status']] ?? ''),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (s['status'] == 'expected')
                          TextButton(
                            onPressed: () => runAction(
                              context,
                              () => adm('settlements.set_status', {
                                'id': s['id'],
                                'status': 'confirmed',
                              }),
                              then: reload,
                            ),
                            child: const Text('확정'),
                          ),
                        if (s['status'] == 'confirmed')
                          TextButton(
                            onPressed: () => runAction(
                              context,
                              () => adm('settlements.set_status', {
                                'id': s['id'],
                                'status': 'paid',
                              }),
                              then: reload,
                            ),
                            child: const Text('지급'),
                          ),
                        if (['expected', 'confirmed'].contains(s['status']))
                          TextButton(
                            onPressed: () => runAction(
                              context,
                              () => adm('settlements.set_status', {
                                'id': s['id'],
                                'status': 'void',
                              }),
                              then: reload,
                            ),
                            child: const Text('무효'),
                          ),
                      ],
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

class _RuleDialog extends StatefulWidget {
  const _RuleDialog({required this.orgs, required this.cats});
  final List<Map<String, dynamic>> orgs, cats;
  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  final _name = TextEditingController();
  final _value = TextEditingController();
  final _priority = TextEditingController(text: '0');
  final _termMin = TextEditingController();
  final _termMax = TextEditingController();
  String _calc = 'percent';
  String _base = 'total_amount';
  String _payer = 'org';
  String? _org, _cat;
  DateTimeRange? _range;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('수수료 규칙 추가'),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: '이름 (예: 수입 SUV 연말 프로모션)',
              ),
            ),
            const SizedBox(height: 10),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'percent', label: Text('정률')),
                ButtonSegment(value: 'flat', label: Text('정액')),
              ],
              selected: {_calc},
              onSelectionChanged: (s) => setState(() => _calc = s.first),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _value,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: _calc == 'percent' ? '요율 (%)' : '금액 (원)',
              ),
            ),
            if (_calc == 'percent') ...[
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _base,
                decoration: const InputDecoration(labelText: '기준 금액'),
                items: const [
                  DropdownMenuItem(
                    value: 'total_amount',
                    child: Text('총 계약 금액'),
                  ),
                  DropdownMenuItem(value: 'monthly_price', child: Text('월 요금')),
                  DropdownMenuItem(value: 'first_month', child: Text('첫 달 요금')),
                ],
                onChanged: (v) => setState(() => _base = v!),
              ),
            ],
            const SizedBox(height: 10),
            DropdownButtonFormField<String?>(
              initialValue: _org,
              decoration: const InputDecoration(labelText: '조직'),
              items: [
                const DropdownMenuItem(value: null, child: Text('전체')),
                for (final o in widget.orgs)
                  DropdownMenuItem(
                    value: o['id'] as String,
                    child: Text(o['name'] as String),
                  ),
              ],
              onChanged: (v) => setState(() => _org = v),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String?>(
              initialValue: _cat,
              decoration: const InputDecoration(labelText: '카테고리 (하위 포함)'),
              items: [
                const DropdownMenuItem(value: null, child: Text('전체')),
                for (final c in widget.cats)
                  DropdownMenuItem(
                    value: c['id'] as String,
                    child: Text(
                      '${'  ' * ((c['level'] as int) - 1)}${c['name']}',
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => _cat = v),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _termMin,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '최소 기간(개월)'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _termMax,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '최대 기간(개월)'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _priority,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '우선순위'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _payer,
                    decoration: const InputDecoration(labelText: '부담'),
                    items: const [
                      DropdownMenuItem(value: 'org', child: Text('조직')),
                      DropdownMenuItem(value: 'seller', child: Text('판매자')),
                      DropdownMenuItem(value: 'customer', child: Text('고객')),
                    ],
                    onChanged: (v) => setState(() => _payer = v!),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () async {
                final r = await showDateRangePicker(
                  context: context,
                  firstDate: DateTime(2024),
                  lastDate: DateTime(2100),
                );
                if (r != null) setState(() => _range = r);
              },
              icon: const Icon(Icons.date_range),
              label: Text(
                _range == null
                    ? '적용 기간: 오늘부터 계속'
                    : '${_range!.start.toIso8601String().substring(0, 10)} ~ ${_range!.end.toIso8601String().substring(0, 10)}',
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('취소'),
      ),
      TextButton(
        onPressed: () {
          final v = num.tryParse(_value.text);
          if (_name.text.trim().isEmpty || v == null) return;
          Navigator.pop(context, {
            'name': _name.text.trim(),
            'calc_type': _calc,
            'base': _base,
            if (_calc == 'percent') 'rate_bp': (v * 100).round(),
            if (_calc == 'flat') 'flat_amount': v.round(),
            'org_id': _org,
            'category_id': _cat,
            'term_min': int.tryParse(_termMin.text),
            'term_max': int.tryParse(_termMax.text),
            'priority': int.tryParse(_priority.text) ?? 0,
            'payer': _payer,
            if (_range != null)
              'valid_from': _range!.start.toIso8601String().substring(0, 10),
            if (_range != null)
              'valid_to': _range!.end.toIso8601String().substring(0, 10),
          });
        },
        child: const Text('저장'),
      ),
    ],
  );
}

// ---------------------------------------------------------------- 시스템 설정
class SuperSettingsPage extends StatelessWidget {
  const SuperSettingsPage({super.key});
  static const settingLabel = {
    'queue_no_response_hours': '대기 무응답 기준 (시간)',
    'invite_expire_hours': '판매자 초대 만료 (시간)',
    'default_commission': '기본 수수료 (JSON)',
    'signed_upload_max_pages': '서명본 최대 장수',
    'signed_upload_max_kb_per_page': '서명본 장당 최대 KB',
    'vehicle_images_max': '차량당 사진 수',
    'seller_vault_max_mb': '판매자 보관함 용량 (MB)',
    'storage_warn_percent': '용량 경고 기준 (%)',
    'reapprove_on_price_change': '가격 변경 시 재승인 (true/false)',
    'notice': '공지',
  };
  static const basisLabel = {
    'ended_at': '계약 종료일',
    'verified_at': '계약 확정일',
    'cancelled_at': '취소일',
    'vehicle_sold_at': '판매 완료일',
  };

  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
    load: () async => {
      'settings': await adm('settings.list'),
      'retention': await adm('retention.list'),
      'types': await adm('doc_types.list'),
      'candidates': await adm('retention.candidates', {'ahead_days': 7}),
      'deleted': await adm('docs.deleted', {'limit': 100}),
    },
    builder: (context, d, reload) {
      final types = _rows(d['types']);
      String typeName(Object? id) => id == null
          ? '기본 규칙'
          : (types.firstWhere(
                  (t) => t['id'] == id,
                  orElse: () => {'name': '?'},
                )['name']
                as String);
      final cands = _rows(d['candidates']);
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Panel(
            title: '운영 설정',
            child: SimpleTable(
              columns: const ['항목', '값', ''],
              rows: [
                for (final s in _rows(d['settings']))
                  [
                    Text(settingLabel[s['key']] ?? s['key'] as String),
                    Text(jsonEncode(s['value'])),
                    TextButton(
                      onPressed: () async {
                        final v = await promptText(
                          context,
                          settingLabel[s['key']] ?? '',
                          initial: jsonEncode(s['value']),
                        );
                        if (v == null || !context.mounted) return;
                        await runAction(
                          context,
                          () => adm('settings.update', {
                            'key': s['key'],
                            'value': jsonDecode(v),
                          }),
                          then: reload,
                        );
                      },
                      child: const Text('변경'),
                    ),
                  ],
              ],
            ),
          ),
          Panel(
            title: '서류 자동 삭제 기간',
            actions: [
              TextButton.icon(
                onPressed: () async {
                  final r = await showDialog<Map<String, dynamic>>(
                    context: context,
                    builder: (_) => _RetentionDialog(types: types),
                  );
                  if (r == null || !context.mounted) return;
                  await runAction(
                    context,
                    () => adm('retention.upsert', r),
                    then: reload,
                  );
                },
                icon: const Icon(Icons.add),
                label: const Text('규칙 추가'),
              ),
            ],
            child: SimpleTable(
              columns: const ['구분값', '기준일', '보관 기간', '알림', '사용'],
              rows: [
                for (final r in _rows(d['retention']))
                  [
                    Text(typeName(r['doc_type_id'])),
                    Text(basisLabel[r['basis']] ?? ''),
                    Text('${r['amount']}${r['unit'] == 'day' ? '일' : '개월'}'),
                    Text('${r['notify_days_before']}일 전'),
                    Switch(
                      value: r['is_active'] as bool,
                      onChanged: (v) => runAction(
                        context,
                        () => adm('retention.upsert', {
                          'id': r['id'],
                          'is_active': v,
                        }),
                        then: reload,
                      ),
                    ),
                  ],
              ],
            ),
          ),
          Panel(
            title: '7일 안에 삭제 예정 ${cands.length}건',
            actions: [
              TextButton.icon(
                onPressed: cands.isEmpty
                    ? null
                    : () => runAction(context, () async {
                        final urls = _rows(
                          await adm('retention.download_urls', {
                            'ahead_days': 7,
                          }),
                        );
                        for (final u in urls) {
                          await launchUrl(
                            Uri.parse(u['url'] as String),
                            webOnlyWindowName: '_blank',
                          );
                        }
                      }),
                icon: const Icon(Icons.download),
                label: const Text('모두 내려받기'),
              ),
              TextButton.icon(
                onPressed: () async {
                  final pv = await Api.invoke('purge-documents', {
                    'dry_run': true,
                  });
                  if (!context.mounted) return;
                  if (!await confirm(
                    context,
                    '지금 기한 지난 파일 정리',
                    '${pv['count']}개 파일, ${_mb(pv['total_bytes'] as num)}를 서버에서 지웁니다.',
                  )) {
                    return;
                  }
                  if (!context.mounted) return;
                  await runAction(
                    context,
                    () => Api.invoke('purge-documents', {}),
                    done: '정리했습니다',
                    then: reload,
                  );
                },
                icon: const Icon(Icons.cleaning_services_outlined),
                label: const Text('기한 지난 파일 지금 정리'),
              ),
            ],
            child: SimpleTable(
              columns: const ['종류', '삭제 예정일', '크기'],
              rows: [
                for (final c in cands)
                  [
                    Text('${c['tbl']}'),
                    Text(shortDate(c['due_at'])),
                    Text('${num.parse('${c['size_bytes'] ?? 0}') ~/ 1024}KB'),
                  ],
              ],
              empty: '삭제 예정 파일이 없습니다',
            ),
          ),
          Panel(
            title: '삭제된 서류 (복구 가능)',
            child: SimpleTable(
              columns: const ['종류', '이름', '삭제', '사유', ''],
              rows: [
                for (final x in _rows(d['deleted']))
                  [
                    Text('${x['tbl']}'),
                    Text('${x['name'] ?? '서명본'}'),
                    Text(
                      '${shortDate(x['deleted_at'])} · ${x['deleted_by_kind'] ?? ''}',
                    ),
                    Text('${x['delete_reason'] ?? ''}'),
                    x['purged_at'] == null
                        ? TextButton(
                            onPressed: () => runAction(
                              context,
                              () => adm('docs.restore', {
                                'table': x['tbl'],
                                'id': x['id'],
                              }),
                              done: '복구했습니다',
                              then: reload,
                            ),
                            child: const Text('복구'),
                          )
                        : const Text(
                            '파일 삭제됨',
                            style: TextStyle(color: AppColors.textMuted),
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

class _RetentionDialog extends StatefulWidget {
  const _RetentionDialog({required this.types});
  final List<Map<String, dynamic>> types;
  @override
  State<_RetentionDialog> createState() => _RetentionDialogState();
}

class _RetentionDialogState extends State<_RetentionDialog> {
  String? _type;
  String _basis = 'ended_at';
  String _unit = 'month';
  final _amount = TextEditingController(text: '6');

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('보관 기간 규칙'),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String?>(
            initialValue: _type,
            decoration: const InputDecoration(labelText: '구분값'),
            items: [
              const DropdownMenuItem(
                value: null,
                child: Text('기본 규칙 (구분값에 기간이 없을 때)'),
              ),
              for (final t in widget.types.where((t) => t['org_id'] == null))
                DropdownMenuItem(
                  value: t['id'] as String,
                  child: Text(t['name'] as String),
                ),
            ],
            onChanged: (v) => setState(() => _type = v),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _basis,
            decoration: const InputDecoration(labelText: '기간을 세는 기준일'),
            items: [
              for (final e in SuperSettingsPage.basisLabel.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => setState(() => _basis = v!),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _amount,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '기간'),
                ),
              ),
              const SizedBox(width: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'day', label: Text('일')),
                  ButtonSegment(value: 'month', label: Text('개월')),
                ],
                selected: {_unit},
                onSelectionChanged: (s) => setState(() => _unit = s.first),
              ),
            ],
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('취소'),
      ),
      TextButton(
        onPressed: () {
          final a = int.tryParse(_amount.text);
          if (a == null || a <= 0) return;
          Navigator.pop(context, {
            'doc_type_id': _type,
            'basis': _basis,
            'unit': _unit,
            'amount': a,
          });
        },
        child: const Text('저장'),
      ),
    ],
  );
}
