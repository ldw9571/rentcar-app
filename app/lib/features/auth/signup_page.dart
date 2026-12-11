import 'package:flutter/material.dart';

import '../../core/auth.dart';
import '../../core/theme.dart';

/// 자유 가입 또는 초대코드 가입. 판매자는 초대 링크의 코드로 가입하면 조직·팀이 자동 배정됩니다.
class SignupPage extends StatefulWidget {
  const SignupPage({super.key, this.initialCode});
  final String? initialCode;

  @override
  State<SignupPage> createState() => _SignupPageState();
}

class _SignupPageState extends State<SignupPage> {
  late final _code = TextEditingController(text: widget.initialCode ?? '');
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _pw = TextEditingController();
  bool _agree = false;
  bool _busy = false;
  String? _error;
  String? _inviteInfo;

  Future<void> _checkCode() async {
    if (_code.text.trim().isEmpty) return;
    final r = await AuthService.checkInvite(_code.text);
    setState(
      () => _inviteInfo = r.valid
          ? '${r.orgName ?? ''} ${r.kind == 'seller'
                ? '판매자'
                : r.kind == 'master'
                ? '마스터'
                : '고객'} 초대코드 확인됨'
          : '초대코드가 없거나 만료되었습니다',
    );
  }

  Future<void> _submit() async {
    if (!_agree) {
      setState(() => _error = '약관과 개인정보 처리방침에 동의해 주세요');
      return;
    }
    if (_pw.text.length < 8) {
      setState(() => _error = '비밀번호는 8자 이상으로 정해 주세요');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AuthService.signUp(
        phone: _phone.text,
        password: _pw.text,
        name: _name.text,
        inviteCode: _code.text,
      );
      if (mounted) Navigator.of(context).maybePop();
    } catch (e) {
      setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('회원가입')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: '이름'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: '휴대폰 번호',
              hintText: '010-0000-0000',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pw,
            obscureText: true,
            decoration: const InputDecoration(labelText: '비밀번호 (8자 이상)'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            decoration: InputDecoration(
              labelText: '초대코드 (있으면 입력)',
              suffixIcon: TextButton(
                onPressed: _checkCode,
                child: const Text('확인'),
              ),
            ),
          ),
          if (_inviteInfo != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _inviteInfo!,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textMuted,
                ),
              ),
            ),
          const SizedBox(height: 12),
          CheckboxListTile(
            value: _agree,
            onChanged: (v) => setState(() => _agree = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text(
              '이용약관, 개인정보 처리방침(위탁: Supabase)에 동의합니다',
              style: TextStyle(fontSize: 13),
            ),
          ),
          if (_error != null)
            Text(_error!, style: const TextStyle(color: AppColors.red)),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: Text(_busy ? '가입 중…' : '가입하기'),
          ),
        ],
      ),
    );
  }
}
