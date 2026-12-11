import 'package:flutter/material.dart';

import '../../core/auth.dart';
import 'contracts_page.dart';
import 'my_vehicles_page.dart';
import 'seller_queue_page.dart';
import 'vault_page.dart';

/// 판매자 로그인 시 전환되는 탭: 홈 · 매물 · 대기 고객 · 계약 · 보관함
class SellerShell extends StatefulWidget {
  const SellerShell({super.key});
  @override
  State<SellerShell> createState() => _SellerShellState();
}

class _SellerShellState extends State<SellerShell> {
  int _i = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      Scaffold(
        appBar: AppBar(
          title: const Text('영업 현황'),
          actions: [
            IconButton(
              onPressed: AuthService.signOut,
              icon: const Icon(Icons.logout),
              tooltip: '로그아웃',
            ),
          ],
        ),
        body: const Center(child: Text('오늘 할 일 · 내 매물 요약 (매물 마일스톤)')),
      ),
      const MyVehiclesPage(),
      const SellerQueuePage(),
      const ContractsPage(),
      const VaultPage(),
    ];
    return Scaffold(
      body: IndexedStack(index: _i, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _i,
        onDestinationSelected: (i) => setState(() => _i = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: '홈'),
          NavigationDestination(
            icon: Icon(Icons.directions_car_outlined),
            label: '매물',
          ),
          NavigationDestination(
            icon: Icon(Icons.groups_outlined),
            label: '대기 고객',
          ),
          NavigationDestination(
            icon: Icon(Icons.assignment_outlined),
            label: '계약',
          ),
          NavigationDestination(
            icon: Icon(Icons.folder_outlined),
            label: '보관함',
          ),
        ],
      ),
    );
  }
}
