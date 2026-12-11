/// 빌드 시 --dart-define 으로 넣는 값.
/// flutter run --dart-define=SUPABASE_URL=https://xxxx.supabase.co --dart-define=SUPABASE_KEY=sb_publishable_...
/// (SUPABASE_KEY에는 Publishable key 또는 예전 anon key를 넣습니다. secret/service_role 키는 절대 넣지 마세요)
class AppConfig {
  static const supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://mxxzmqkcbcelivgwxvgu.supabase.co',
  );
  // Publishable key는 공개되어도 되는 키 (권한은 RLS가 막음)
  static const supabaseKey = String.fromEnvironment(
    'SUPABASE_KEY',
    defaultValue: 'sb_publishable_4fXvOk2sYDVZ9xhGVit4tQ_DWHfw0Lj',
  );

  /// 휴대폰 번호 가입을 SMS 비용 없이 하려고 이메일 형식으로 바꿔 Supabase Auth에 넣습니다.
  static const phoneEmailDomain = 'phone.carrent.local';

  static bool get isConfigured =>
      supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty;
}
