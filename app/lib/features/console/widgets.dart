import 'package:flutter/material.dart';

import '../../core/auth.dart';
import '../../core/theme.dart';

/// 콘솔 공통: 데이터를 불러와 그리는 위젯 (새로 고침 포함)
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder});
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, VoidCallback reload)
  builder;
  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  late Future<T> _f = widget.load();
  void _reload() => setState(() => _f = widget.load());

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
    future: _f,
    builder: (context, s) {
      if (s.hasError) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                friendlyError(s.error!),
                style: const TextStyle(color: AppColors.textMuted),
              ),
              TextButton(onPressed: _reload, child: const Text('다시 시도')),
            ],
          ),
        );
      }
      if (!s.hasData) return const Center(child: CircularProgressIndicator());
      try {
        return widget.builder(context, s.data as T, _reload);
      } catch (e) {
        // 회색 화면 대신 원인과 다시 시도 버튼을 보여 줌
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('화면을 그리는 중 오류가 났습니다'),
              const SizedBox(height: 6),
              SelectableText(
                '$e',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textMuted,
                ),
              ),
              TextButton(onPressed: _reload, child: const Text('다시 시도')),
            ],
          ),
        );
      }
    },
  );
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
  });
  final String title;
  final Widget child;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 16),
    decoration: BoxDecoration(
      color: AppColors.bg,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(AppRadius.card),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 12, 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
              ),
              ...actions,
            ],
          ),
        ),
        const Divider(),
        Padding(padding: const EdgeInsets.all(14), child: child),
      ],
    ),
  );
}

class StatTile extends StatelessWidget {
  const StatTile(this.label, this.value, {super.key, this.color});
  final String label;
  final String value;
  final Color? color;
  @override
  Widget build(BuildContext context) => Container(
    width: 200,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.surface,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
        ),
        const SizedBox(height: 6),
        Text(
          value,
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            color: color ?? AppColors.text,
          ),
        ),
      ],
    ),
  );
}

/// 가로 스크롤되는 단순 표
class SimpleTable extends StatelessWidget {
  const SimpleTable({
    super.key,
    required this.columns,
    required this.rows,
    this.empty = '항목이 없습니다',
  });
  final List<String> columns;
  final List<List<Widget>> rows;
  final String empty;
  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(empty, style: const TextStyle(color: AppColors.textMuted)),
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingTextStyle: const TextStyle(
          fontWeight: FontWeight.w600,
          color: AppColors.textSub,
          fontSize: 13,
        ),
        dataTextStyle: const TextStyle(fontSize: 13, color: AppColors.text),
        columns: [for (final c in columns) DataColumn(label: Text(c))],
        rows: [
          for (final r in rows)
            DataRow(cells: [for (final w in r) DataCell(w)]),
        ],
      ),
    );
  }
}

Future<void> runAction(
  BuildContext context,
  Future<void> Function() f, {
  String? done,
  VoidCallback? then,
}) async {
  try {
    await f();
    then?.call();
    if (done != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }
}

Future<String?> promptText(
  BuildContext context,
  String title, {
  String hint = '',
  String initial = '',
}) {
  final ctl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctl,
        autofocus: true,
        decoration: InputDecoration(hintText: hint),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('취소')),
        TextButton(
          onPressed: () => Navigator.pop(c, ctl.text.trim()),
          child: const Text('확인'),
        ),
      ],
    ),
  );
}

Future<bool> confirm(BuildContext context, String title, String body) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('진행'),
          ),
        ],
      ),
    ) ??
    false;

String shortDate(Object? iso) =>
    iso == null ? '' : iso.toString().replaceFirst('T', ' ').substring(0, 16);
