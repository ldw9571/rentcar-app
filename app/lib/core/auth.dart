import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'format.dart';

SupabaseClient get sb => Supabase.instance.client;

enum AppRole { user, seller, master, unknown }

class Profile {
  Profile({
    required this.userId,
    required this.role,
    required this.name,
    required this.phone,
    this.orgId,
  });
  final String userId;
  final AppRole role;
  final String name;
  final String phone;
  final String? orgId;

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
    userId: j['user_id'] as String,
    role: switch (j['role']) {
      'user' => AppRole.user,
      'seller' => AppRole.seller,
      'master' => AppRole.master,
      _ => AppRole.unknown,
    },
    name: (j['name'] ?? '') as String,
    phone: (j['phone'] ?? '') as String,
    orgId: j['org_id'] as String?,
  );
}

/// 로그인 상태 스트림
final authStateProvider = StreamProvider<AuthState>(
  (ref) => sb.auth.onAuthStateChange,
);

/// 내 프로필 (SUPER MASTER는 profiles가 없으므로 null)
final profileProvider = FutureProvider<Profile?>((ref) async {
  ref.watch(authStateProvider);
  final uid = sb.auth.currentUser?.id;
  if (uid == null) return null;
  final row = await sb
      .from('profiles')
      .select()
      .eq('user_id', uid)
      .maybeSingle();
  return row == null ? null : Profile.fromJson(row);
});

class AuthService {
  static String phoneToEmail(String phone) =>
      '${normalizePhone(phone)}@${AppConfig.phoneEmailDomain}';

  /// 휴대폰 번호 또는 이메일(최고마스터)로 로그인
  static Future<void> signIn(String id, String password) =>
      sb.auth.signInWithPassword(
        email: id.contains('@') ? id.trim() : phoneToEmail(id),
        password: password,
      );

  /// 가입. 초대코드가 있으면 서버 트리거가 역할·조직을 배정합니다.
  static Future<void> signUp({
    required String phone,
    required String password,
    required String name,
    String? inviteCode,
  }) => sb.auth.signUp(
    email: phoneToEmail(phone),
    password: password,
    data: {
      'name': name,
      'phone': normalizePhone(phone),
      if (inviteCode != null && inviteCode.trim().isNotEmpty)
        'invite_code': inviteCode.trim(),
    },
  );

  static Future<({bool valid, String? kind, String? orgName})> checkInvite(
    String code,
  ) async {
    final rows =
        await sb.rpc('validate_invite_code', params: {'p_code': code.trim()})
            as List;
    final r = rows.first as Map<String, dynamic>;
    return (
      valid: r['valid'] == true,
      kind: r['kind'] as String?,
      orgName: r['org_name'] as String?,
    );
  }

  static Future<void> signOut() => sb.auth.signOut();
}

/// 서버 에러 코드를 화면 문구로
String friendlyError(Object e) {
  final s = e.toString();
  const map = {
    'INVITE_INVALID': '초대코드가 없거나 만료되었습니다',
    'INVITE_PHONE_MISMATCH': '초대받은 휴대폰 번호와 다릅니다',
    'SIGNUP_INVITE_ONLY': '지금은 초대코드가 있어야 가입할 수 있습니다',
    'SIGNUP_CLOSED': '지금은 가입을 받지 않습니다',
    'PHONE_REQUIRED': '휴대폰 번호를 확인해 주세요',
    'ALREADY_IN_QUEUE': '이미 이 차량에 대기 중입니다',
    'VEHICLE_NOT_AVAILABLE': '지금은 문의할 수 없는 차량입니다',
    'CONTRACT_ACTIVE': '계약이 끝난 뒤(만료·취소)에만 삭제할 수 있습니다',
    'Invalid login credentials': '휴대폰 번호 또는 비밀번호가 맞지 않습니다',
    'User already registered': '이미 가입된 휴대폰 번호입니다',
  };
  for (final e in map.entries) {
    if (s.contains(e.key)) return e.value;
  }
  return '문제가 생겼습니다. 잠시 후 다시 시도해 주세요';
}
