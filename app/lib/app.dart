import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/auth.dart';
import 'core/config.dart';
import 'core/theme.dart';
import 'features/auth/login_page.dart';
import 'features/auth/signup_page.dart';
import 'features/customer/customer_shell.dart';
import 'features/master/master_console.dart';
import 'features/seller/seller_shell.dart';
import 'features/superadmin/super_console.dart';

/// 같은 코드에서 나오는 세 가지 빌드
///   mobile : 고객·판매자 Android 앱 (역할에 따라 화면 전환)
///   master : 마스터 웹
///   superadmin : 최고마스터 웹 (별도 도메인)
enum AppFlavor { mobile, master, superadmin }

Future<void> bootstrap(AppFlavor flavor) async {
  WidgetsFlutterBinding.ensureInitialized();
  // 릴리스 빌드의 회색 오류 화면 대신 오류 내용을 보여 줌 (원인 파악용)
  ErrorWidget.builder = (details) => Material(
    color: Colors.white,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: SelectableText(
        '화면 오류: ${details.exceptionAsString()}',
        style: const TextStyle(color: Colors.red, fontSize: 12),
      ),
    ),
  );
  if (AppConfig.isConfigured) {
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: AppConfig.supabaseKey,
      // 마스터 웹과 최고마스터 웹이 같은 주소(github.io)를 써도 로그인이 섞이지 않게 저장 키를 나눔
      authOptions: FlutterAuthClientOptions(
        localStorage: SharedPreferencesLocalStorage(
          persistSessionKey: 'sb-rentcar-${flavor.name}-auth-token',
        ),
      ),
    );
  }
  runApp(ProviderScope(child: RentcarApp(flavor: flavor)));
}

class RentcarApp extends StatelessWidget {
  RentcarApp({super.key, required this.flavor});
  final AppFlavor flavor;

  late final GoRouter _router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => RoleGate(flavor: flavor),
      ),
      if (flavor != AppFlavor.superadmin) ...[
        GoRoute(path: '/signup', builder: (_, _) => const SignupPage()),
        // 판매자 초대 링크: https://<도메인>/invite/<code> → 앱 딥링크
        GoRoute(
          path: '/invite/:code',
          builder: (_, s) => SignupPage(initialCode: s.pathParameters['code']),
        ),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: switch (flavor) {
        AppFlavor.mobile => '장기렌트',
        AppFlavor.master => '장기렌트 마스터',
        AppFlavor.superadmin => '플랫폼 운영 콘솔',
      },
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      locale: const Locale('ko', 'KR'),
      supportedLocales: const [Locale('ko', 'KR')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      routerConfig: _router,
    );
  }
}

/// 로그인 여부와 역할을 보고 알맞은 화면을 고릅니다.
class RoleGate extends ConsumerWidget {
  const RoleGate({super.key, required this.flavor});
  final AppFlavor flavor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!AppConfig.isConfigured) {
      return const _Message(
        'SUPABASE_URL / SUPABASE_KEY 를 --dart-define 으로 넣어 실행해 주세요',
      );
    }
    ref.watch(authStateProvider);
    final session = sb.auth.currentSession;
    if (session == null) {
      return switch (flavor) {
        AppFlavor.mobile => const LoginPage(),
        // 마스터는 최고마스터가 준 초대코드로 여기서 가입
        AppFlavor.master => const LoginPage(title: '마스터 콘솔'),
        AppFlavor.superadmin => const LoginPage(
          title: '운영 콘솔',
          allowSignup: false,
          emailLogin: true,
        ),
      };
    }

    if (flavor == AppFlavor.superadmin) return const SuperGate();

    final profile = ref.watch(profileProvider);
    return profile.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (e, _) => _Message(friendlyError(e), signOut: true),
      data: (p) {
        if (p == null) return const _Message('계정 정보를 찾을 수 없습니다', signOut: true);
        return switch ((flavor, p.role)) {
          (AppFlavor.mobile, AppRole.user) => const CustomerShell(),
          (AppFlavor.mobile, AppRole.seller) => const SellerShell(),
          (AppFlavor.mobile, AppRole.master) => const _Message(
            '마스터 계정은 마스터 웹에서 이용해 주세요',
            signOut: true,
          ),
          (AppFlavor.master, AppRole.master) => MasterConsole(profile: p),
          _ => const _Message('이 화면을 쓸 권한이 없습니다', signOut: true),
        };
      },
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text, {this.signOut = false});
  final String text;
  final bool signOut;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSub),
            ),
            if (signOut) ...[
              const SizedBox(height: 16),
              SizedBox(
                width: 200,
                child: OutlinedButton(
                  onPressed: AuthService.signOut,
                  child: const Text('로그아웃'),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
