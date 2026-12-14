import 'package:flutter/material.dart';

import '../../core/auth.dart';
import 'master_pages.dart';

/// 마스터 웹 · 판매 조직 운영 (메뉴 골격). 수수료·공개 설정·수익 메뉴는 존재하지 않음
class MasterConsole extends StatefulWidget {
  const MasterConsole({super.key, required this.profile});
  final Profile profile;
  @override
  State<MasterConsole> createState() => _MasterConsoleState();
}

class _MasterConsoleState extends State<MasterConsole> {
  int _i = 0;
  static const _menus = [
    (Icons.dashboard_outlined, '요약'),
    (Icons.badge_outlined, '판매자 관리'),
    (Icons.fact_check_outlined, '매물 승인'),
    (Icons.account_tree_outlined, '조직·팀'),
    (Icons.tune, '권한 프리셋'),
    (Icons.bar_chart, '계약 보고서'),
    (Icons.folder_delete_outlined, '서류 정리'),
    (Icons.label_outline, '구분값'),
    (Icons.history, '감사 로그'),
  ];

  Widget _page() {
    final org = widget.profile.orgId!;
    return switch (_i) {
      0 => const MasterSummaryPage(),
      1 => const MasterSellersPage(),
      2 => const MasterApprovalPage(),
      3 => MasterTeamsPage(orgId: org),
      4 => MasterPresetsPage(orgId: org),
      5 => const MasterReportPage(),
      6 => const MasterDocCleanupPage(),
      7 => MasterDocTypesPage(orgId: org),
      _ => const MasterAuditPage(),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            extended: MediaQuery.sizeOf(context).width > 1100,
            selectedIndex: _i,
            onDestinationSelected: (i) => setState(() => _i = i),
            leading: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                widget.profile.name,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            trailing: IconButton(
              onPressed: AuthService.signOut,
              icon: const Icon(Icons.logout),
              tooltip: '로그아웃',
            ),
            destinations: [
              for (final m in _menus)
                NavigationRailDestination(icon: Icon(m.$1), label: Text(m.$2)),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: Scaffold(
              appBar: AppBar(title: Text(_menus[_i].$2)),
              backgroundColor: const Color(0xFFF8F9FB),
              body: _page(),
            ),
          ),
        ],
      ),
    );
  }
}
