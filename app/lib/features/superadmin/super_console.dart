import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/auth.dart';
import '../../core/theme.dart';
import 'super_pages.dart';

/// 최고마스터: JWT app_metadata.is_super + 2단계 인증(aal2) 필수.
/// 데이터는 admin-* Edge Function만 호출 (ops 스키마는 API에 노출되지 않음).
class SuperGate extends StatefulWidget {
  const SuperGate({super.key});
  @override
  State<SuperGate> createState() => _SuperGateState();
}

class _SuperGateState extends State<SuperGate> {
  final _code = TextEditingController();
  String? _error;
  String? _factorId;
  String? _enrollSecret;
  String? _enrollUri;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  /// OTP가 없으면 처음 한 번 등록 (Google Authenticator 등에 비밀키 입력)
  Future<void> _prepare() async {
    if (!_isSuper) return;
    final factors = await sb.auth.mfa.listFactors();
    final verified = factors.totp
        .where((f) => f.status == FactorStatus.verified)
        .firstOrNull;
    if (verified != null) {
      setState(() => _factorId = verified.id);
      return;
    }
    // 끝나지 않은 등록은 지우고 새로
    for (final f in factors.all.where(
      (f) => f.status == FactorStatus.unverified,
    )) {
      await sb.auth.mfa.unenroll(f.id);
    }
    final r = await sb.auth.mfa.enroll(
      factorType: FactorType.totp,
      issuer: '장기렌트 운영 콘솔',
    );
    setState(() {
      _factorId = r.id;
      _enrollSecret = r.totp?.secret;
      _enrollUri = r.totp?.uri;
    });
  }

  bool get _isSuper => sb.auth.currentUser?.appMetadata['is_super'] == true;

  Future<void> _verify() async {
    final id = _factorId;
    if (id == null) return;
    try {
      final ch = await sb.auth.mfa.challenge(factorId: id);
      await sb.auth.mfa.verify(
        factorId: id,
        challengeId: ch.id,
        code: _code.text.trim(),
      );
      setState(() {
        _enrollSecret = null;
        _enrollUri = null;
      });
    } catch (e) {
      setState(() => _error = 'OTP 코드가 맞지 않습니다');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_isSuper) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('접근 권한이 없습니다'),
              const SizedBox(height: 12),
              TextButton(
                onPressed: AuthService.signOut,
                child: const Text('로그아웃'),
              ),
            ],
          ),
        ),
      );
    }
    final aal = sb.auth.mfa.getAuthenticatorAssuranceLevel();
    if (aal.currentLevel != AuthenticatorAssuranceLevels.aal2) {
      return Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  '2단계 인증',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  _enrollSecret == null
                      ? 'OTP 앱의 6자리 코드를 입력하세요'
                      : '처음 한 번 OTP를 등록합니다. Google Authenticator 같은 OTP 앱에서 "설정 키 입력"을 고르고 아래 키를 넣은 뒤, 앱에 나온 6자리 코드를 입력하세요.',
                  style: const TextStyle(color: AppColors.textMuted),
                ),
                if (_enrollSecret != null) ...[
                  const SizedBox(height: 12),
                  SelectableText(
                    _enrollSecret!,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (_enrollUri != null)
                    SelectableText(
                      _enrollUri!,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textMuted,
                      ),
                    ),
                ],
                const SizedBox(height: 16),
                TextField(
                  controller: _code,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'OTP 코드'),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: AppColors.red),
                    ),
                  ),
                const SizedBox(height: 16),
                FilledButton(onPressed: _verify, child: const Text('확인')),
              ],
            ),
          ),
        ),
      );
    }
    return const SuperConsole();
  }
}

class SuperConsole extends StatefulWidget {
  const SuperConsole({super.key});
  @override
  State<SuperConsole> createState() => _SuperConsoleState();
}

class _SuperConsoleState extends State<SuperConsole> {
  int _i = 0;
  static const _menus = [
    (Icons.insights, '전체 현황'),
    (Icons.visibility_outlined, '공개 설정·가입 정책'),
    (Icons.account_tree_outlined, '조직·카테고리·감사 로그'),
    (Icons.payments_outlined, '수익 관리'),
    (Icons.settings_outlined, '시스템 설정'),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Row(
      children: [
        NavigationRail(
          extended: true,
          selectedIndex: _i,
          onDestinationSelected: (i) => setState(() => _i = i),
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
            body: switch (_i) {
              0 => const SuperDashboardPage(),
              1 => const SuperPolicyPage(),
              2 => const SuperOrgPage(),
              3 => const SuperRevenuePage(),
              _ => const SuperSettingsPage(),
            },
          ),
        ),
      ],
    ),
  );
}
