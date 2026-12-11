import 'package:intl/intl.dart';

final _won = NumberFormat('#,###', 'ko_KR');

String won(num v) => '${_won.format(v)}원';

String maskPhone(String digits) => digits.length >= 10
    ? '${digits.substring(0, 3)}-****-${digits.substring(digits.length - 4)}'
    : digits;

String normalizePhone(String s) => s.replaceAll(RegExp(r'\D'), '');
