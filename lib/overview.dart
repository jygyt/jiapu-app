import 'dart:math';

import 'package:flutter/material.dart';

import 'book.dart';
import 'profile.dart';
import 'tree.dart';

const ink = TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: pine);

class Mountains extends CustomPainter {
  const Mountains();
  @override
  void paint(Canvas c, Size size) {
    final w = size.width, h = size.height;
    c.drawCircle(
      Offset(w * .81, h * .29),
      21,
      Paint()..color = const Color(0xffe7b77b),
    );
    for (var i = 0; i < 3; i++) {
      final path = Path()..moveTo(0, h);
      for (double x = 0; x <= w + 2; x += 2) {
        final y = h *
                (.65 +
                    .14 * i -
                    .22 * exp(-pow((x / w - .82 + i * .08) * 6, 2))) +
            sin(x * .049 + i * 2) * 8 +
            sin(x * .15) * 2 +
            sin(x * .35);
        path.lineTo(x, y);
      }
      path.lineTo(w, h);
      path.close();
      c.drawPath(
        path,
        Paint()
          ..color = const [
            Color(0xff508375),
            Color(0xff34685d),
            Color(0xff103e36),
          ][i],
      );
    }
  }

  @override
  bool shouldRepaint(Mountains old) => false;
}

class Cover extends StatelessWidget {
  final Book b;
  final VoidCallback edit;
  const Cover(this.b, this.edit, {super.key});
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: ColoredBox(
          color: pine,
          child: CustomPaint(
            painter: const Mountains(),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          b.meta['hall']?.isNotEmpty == true
                              ? b.meta['hall']!
                              : '家 族 世 系',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xffffdda8),
                            letterSpacing: 2,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '编辑封面',
                        onPressed: edit,
                        icon: const Icon(
                          Icons.edit_outlined,
                          color: Colors.white,
                          size: 19,
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 46),
                    child: Text(
                      b.title,
                      style: const TextStyle(
                        fontFamily: 'serif',
                        fontSize: 30,
                        letterSpacing: 3,
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 32),
                  Text(
                    b.meta['origin'] ?? '',
                    style: const TextStyle(color: Colors.white),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

class Overview extends StatelessWidget {
  final Book b;
  final VoidCallback edit, tree, add, members;
  final ValueChanged<Person> open;
  final Widget? dashboard;
  const Overview(
    this.b,
    this.edit,
    this.tree,
    this.add,
    this.members,
    this.open, {
    this.dashboard,
    super.key,
  });
  @override
  Widget build(BuildContext context) {
    final people = b.people, me = b.me;
    final levels = people.map((p) => p.level).toSet();
    final first = 1 - b.offset;
    final words = (b.meta['words'] ?? '')
        .replaceAll(RegExp(r'[\s，。、,]+'), '')
        .characters
        .toList();
    final start = int.tryParse(b.meta['start'] ?? '') ?? 1;
    final own = me == null ? -1 : me.level - first + 1;
    final known = <int, Set<String>>{};
    for (final p in people) {
      final word = p.info['word'] ?? '';
      if (word.isNotEmpty) (known[p.level - first + 1] ??= {}).add(word);
    }
    final keys = known.keys.toList()..sort();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        Cover(b, edit),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Row(
            children: [
              for (final item in [
                (people.length, '家族成员'),
                (levels.length, '已录世代'),
                (people.where((p) => p.info['state'] == '在世').length, '标记在世'),
              ])
                Expanded(
                  child: Column(
                    children: [
                      Text('${item.$1}', style: ink.copyWith(fontSize: 25)),
                      Text(
                        item.$2,
                        style: const TextStyle(
                          color: Colors.black54,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: tree,
                icon: const Icon(Icons.account_tree_outlined),
                label: const Text('查看族谱'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: add,
                icon: const Icon(Icons.add),
                label: Text(people.isEmpty ? '添加第一位成员' : '添加亲属'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          child: ListTile(
            contentPadding: const EdgeInsets.all(12),
            onTap: me == null ? members : () => open(me),
            leading: me == null
                ? const CircleAvatar(child: Icon(Icons.person_outline))
                : portrait(me.name, me.info['avatar']),
            title: Text(
              me == null ? '设置本人' : '${me.name} · 第 $own 世',
              style: ink,
            ),
            subtitle: Text(me == null ? '在成员详情中选择「设为本人」' : '查看本人资料与亲属'),
            trailing: const Icon(Icons.chevron_right),
          ),
        ),
        if (dashboard != null) dashboard!,
        const SizedBox(height: 18),
        Row(
          children: [
            const Expanded(child: Text('字辈排行', style: ink)),
            TextButton(onPressed: edit, child: const Text('编辑')),
          ],
        ),
        if (words.isEmpty && keys.isEmpty) const Text('可填写家族字辈诗，或在人物档案中记录字辈。'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final n in words.isEmpty
                ? keys
                : List.generate(words.length, (i) => start + i))
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: own == n ? pine : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  children: [
                    Text(
                      words.isEmpty ? known[n]!.join(' / ') : words[n - start],
                      style: ink.copyWith(
                        color: own == n ? Colors.white : pine,
                      ),
                    ),
                    Text(
                      '第 $n 世',
                      style: TextStyle(
                        fontSize: 11,
                        color: own == n ? Colors.white70 : seal,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        if ((b.meta['motto'] ?? '').isNotEmpty) ...[
          const SizedBox(height: 24),
          const Text('家训', style: ink),
          const SizedBox(height: 8),
          SelectableText(b.meta['motto']!, style: const TextStyle(height: 1.8)),
        ],
      ],
    );
  }
}

Future<Map<String, String>?> editCover(BuildContext context, Book b) {
  final values = {
    'start': '1',
    ...b.meta,
    'first': '${b.earliest + b.offset}',
    'title': b.title
  };
  final form = GlobalKey<FormState>();
  return Navigator.push(
    context,
    MaterialPageRoute(
      builder: (c) => Scaffold(
        appBar: AppBar(
          title: const Text('族谱资料'),
          actions: [
            TextButton(
              onPressed: () {
                if (form.currentState!.validate()) Navigator.pop(c, values);
              },
              child: const Text('保存'),
            ),
          ],
        ),
        body: SafeArea(
          child: Form(
            key: form,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(18),
              child: Column(
                children: [
                  for (final e in {
                    'title': '族谱名称',
                    'hall': '堂号',
                    'origin': '祖籍',
                    'first': '当前最早一代为第几世',
                    'words': '字辈诗',
                    'start': '字辈诗首字对应的世代',
                    'motto': '家训',
                  }.entries)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: TextFormField(
                        key: ValueKey(e.key),
                        initialValue: values[e.key],
                        maxLines: e.key == 'motto' || e.key == 'words' ? 3 : 1,
                        maxLength: e.key == 'motto'
                            ? 800
                            : e.key == 'words'
                                ? 200
                                : null,
                        decoration: InputDecoration(
                          labelText: e.value,
                          border: const OutlineInputBorder(),
                          helperText:
                              e.key == 'words' ? '每字一世，留空则按人物档案汇总' : null,
                        ),
                        onChanged: (s) => values[e.key] = s.trim(),
                        validator: (s) {
                          if (e.key == 'title' && values['title']!.isEmpty)
                            return '请填写族谱名称';
                          if ((e.key == 'start' || e.key == 'first') &&
                              (int.tryParse(values[e.key]!) ?? 0) < 1)
                            return '请输入正整数';
                          return null;
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class PersonHeader extends StatelessWidget {
  final Person p;
  final Book b;
  const PersonHeader(this.p, this.b, {super.key});
  @override
  Widget build(BuildContext context) {
    final generation = b.generation(p);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: pine,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          portrait(p.name, p.info['avatar'], 32),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '第 $generation 世${p == b.me ? "  ·  本人" : ""}',
                  style: const TextStyle(color: Color(0xfff8d8a5)),
                ),
                Text(
                  p.name,
                  style: ink.copyWith(color: Colors.white, fontSize: 23),
                ),
                if (summary(p).isNotEmpty)
                  Text(
                    summary(p),
                    style: const TextStyle(color: Colors.white70),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
