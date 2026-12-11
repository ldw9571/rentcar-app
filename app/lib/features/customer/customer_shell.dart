import 'package:flutter/material.dart';

import '../../core/auth.dart';
import 'customer_docs_page.dart';
import 'customer_home_page.dart';
import 'favorites_page.dart';

/// 고객 앱 하단 탭: 검색 · 관심 · 문서함 · 내 정보
class CustomerShell extends StatefulWidget {
  const CustomerShell({super.key});
  @override
  State<CustomerShell> createState() => _CustomerShellState();
}

class _CustomerShellState extends State<CustomerShell> {
  int _i = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      const CustomerHomePage(),
      const FavoritesPage(),
      const CustomerDocsPage(),
      Scaffold(
        appBar: AppBar(title: const Text('내 정보')),
        body: Center(
          child: OutlinedButton(
            onPressed: AuthService.signOut,
            child: const Text('로그아웃'),
          ),
        ),
      ),
    ];
    return Scaffold(
      body: IndexedStack(index: _i, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _i,
        onDestinationSelected: (i) => setState(() => _i = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.search), label: '검색'),
          NavigationDestination(icon: Icon(Icons.favorite_border), label: '관심'),
          NavigationDestination(
            icon: Icon(Icons.description_outlined),
            label: '문서함',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            label: '내 정보',
          ),
        ],
      ),
    );
  }
}
