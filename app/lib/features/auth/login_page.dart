import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth.dart';
import '../../core/theme.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({
    super.key,
    this.title = '장기렌트',
    this.allowSignup = true,
    this.emailLogin = false,
  });
  final String title;
  final bool allowSignup;

  /// 최고마스터는 이메일 계정으로 로그인
  final bool emailLogin;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _phone = TextEditingController();
  final _pw = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AuthService.signIn(_phone.text, _pw.text);
    } catch (e) {
      setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ListView(
              padding: const EdgeInsets.all(24),
              shrinkWrap: true,
              children: [
                Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  widget.emailLogin
                      ? '이메일과 비밀번호로 로그인하세요'
                      : '휴대폰 번호와 비밀번호로 로그인하세요',
                  style: const TextStyle(color: AppColors.textMuted),
                ),
                const SizedBox(height: 28),
                TextField(
                  controller: _phone,
                  keyboardType: widget.emailLogin
                      ? TextInputType.emailAddress
                      : TextInputType.phone,
                  autofillHints: [
                    widget.emailLogin
                        ? AutofillHints.email
                        : AutofillHints.telephoneNumber,
                  ],
                  decoration: InputDecoration(
                    labelText: widget.emailLogin ? '이메일' : '휴대폰 번호',
                    hintText: widget.emailLogin
                        ? 'name@example.com'
                        : '010-0000-0000',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _pw,
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
                  decoration: const InputDecoration(labelText: '비밀번호'),
                  onSubmitted: (_) => _submit(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: AppColors.red)),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: Text(_busy ? '확인 중…' : '로그인'),
                ),
                if (widget.allowSignup) ...[
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: () => context.push('/signup'),
                    child: const Text('회원가입'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
