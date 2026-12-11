import 'package:flutter/material.dart';

import '../../core/theme.dart';

/// 다음 마일스톤에서 채울 화면 자리
class PlaceholderPage extends StatelessWidget {
  const PlaceholderPage(this.title, {super.key, this.note});
  final String title;
  final String? note;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: Center(
      child: Text(
        note ?? '준비 중인 화면입니다',
        style: const TextStyle(color: AppColors.textMuted),
      ),
    ),
  );
}
