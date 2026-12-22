import 'package:flutter/material.dart';

import 'book.dart';
import 'kin.dart';
import 'tree.dart';
import 'profile.dart';

class Relations extends StatefulWidget {
  final Book book;
  final Person start;
  final Future<Person?> Function(String, List<Person>) choose;
  const Relations(this.book, this.start, this.choose, {super.key});
  @override
  State<Relations> createState() => _RelationsState();
}

class _RelationsState extends State<Relations> {
  late Person from = widget.start;
  Person? to;
  late final kin = Kin(widget.book);
  Future<void> pick(bool first) async {
    final p = await widget.choose(
      first ? '以谁为起点？' : '选择要查询的亲属',
      widget.book.people.where((x) => x != (first ? to : from)).toList(),
    );
    if (p != null && mounted)
      setState(() {
        if (first) {
          from = p;
        } else {
          to = p;
        }
      });
  }

  Widget row(Person p, String text) => ListTile(
        leading: portrait(p.name, p.info['avatar'], 19),
        title: Text(p.name),
        subtitle: Text(
          [
            text,
            p.info['birth'] ?? '',
            p.info['rank'] ?? '',
          ].where((s) => s.isNotEmpty).join(' · '),
        ),
        trailing: const Icon(Icons.my_location, size: 19),
        onTap: () => Navigator.pop(context, p),
      );
  Widget heading(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
        child: Text(
          text,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: pine,
          ),
        ),
      );
  @override
  Widget build(BuildContext context) {
    final b = to;
    final path = b == null ? <Person>[] : kin.path(from, b);
    final shared = b == null ? <Person>[] : kin.common(from, b);
    final ancestors = kin.walk(from, kin.up)..remove(from);
    final descendants = kin.walk(from, kin.down)..remove(from);
    return Scaffold(
      appBar: AppBar(title: const Text('亲属关系')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.person_outline),
                    title: Text(from.name),
                    subtitle: const Text('从此人看关系'),
                    onTap: () => pick(true),
                    trailing: const Icon(Icons.expand_more),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.people_outline),
                    title: Text(b?.name ?? '选择另一位成员'),
                    onTap: () => pick(false),
                    trailing: const Icon(Icons.expand_more),
                  ),
                ],
              ),
            ),
            if (b != null) ...[
              heading('${b.name} 是 ${from.name} 的谁？'),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      kin.label(path),
                      style: const TextStyle(
                        color: seal,
                        fontSize: 23,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => setState(() {
                      to = from;
                      from = b;
                    }),
                    icon: const Icon(Icons.swap_vert),
                    label: const Text('互换'),
                  ),
                ],
              ),
              if (path.isEmpty) const Text('当前族谱中没有连接两人的关系记录。'),
              for (int i = 0; i < path.length; i++)
                row(
                  path[i],
                  i == 0 ? '起点' : '上一步的${kin.edge(path[i - 1], path[i])}',
                ),
              heading('最近共同祖先'),
              if (shared.isEmpty) const Text('未记录双方共同的上一代或更早祖先。'),
              for (final p in shared) row(p, '距起点 ${from.level - p.level} 代'),
              TextButton(
                onPressed: () => setState(() => to = null),
                child: const Text('查看起点的直系亲属'),
              ),
            ] else ...[
              if (widget.book.people.length == 1)
                const Text('添加更多成员后即可查询两人关系。'),
              for (final group in [
                (ancestors, '直系祖先'),
                (descendants, '直系后代'),
              ]) ...[
                heading('${group.$2} · ${group.$1.length} 人'),
                if (group.$1.isEmpty) const Text('暂无记录'),
                for (final p in group.$1.keys)
                  row(p, kin.label(kin.route(p, group.$1))),
              ],
            ],
            const SizedBox(height: 18),
            const Text(
              '称谓按已录入的亲子和配偶关系推算。生日不足以判断长幼时显示合称。点击成员可在族谱中定位。',
              style: TextStyle(color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }
}
