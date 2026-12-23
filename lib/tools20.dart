part of 'main.dart';

extension Tools20 on _HomeState {
  Future<void> encrypted() async {
    final password = await passwordDialog(context, true);
    if (password == null) return;
    await working('加密全部族谱', () async {
      final bytes = await protect(lib.encode(), password);
      final path = await FilePicker.platform.saveFile(
          fileName: 'jiapu-${DateTime.now().millisecondsSinceEpoch}.jiapu',
          bytes: bytes);
      if (path != null) toast('已保存加密备份');
    });
  }

  Future<void> excelImport() async {
    if (!await confirm(
        '导入第一张工作表，首行需有姓名列。世代用正整数，出生和逝世用文本日期。家长、配偶用姓名，多个以顿号分隔。可用未脱敏的成员表作模板。'))
      return;
    final f = await FilePicker.platform.pickFiles(
        withData: true, type: FileType.custom, allowedExtensions: ['xlsx']);
    if (f == null) return;
    final b = spreadsheet(f.files.single.bytes!);
    if (await confirm(
        '新增独立族谱，含 ${b.people.length} 人、${b.links.length} 条关系。\n${b.people.take(10).map((p) => p.name).join("、")}'))
      await appendBook(b);
  }

  Future<void> duplicates() async {
    final b = book!;
    final p = await choose('选择保留的记录', b.people);
    if (p == null) return;
    final q = await choose('选择同世代的重复记录',
        b.people.where((x) => x != p && x.level == p.level).toList());
    if (q == null) return;
    final result = consolidate(b, p, q);
    final diff = [
      for (final k in p.info.keys)
        if (q.info.containsKey(k) && q.info[k] != p.info[k])
          k == 'avatar'
              ? '头像不同'
              : '${labels[k] ?? k}：${p.info[k]} / ${q.info[k]}'
    ];
    if (await confirm(
        '把「${q.name}」合入「${p.name}」。保留第一人的非空资料，合并备注与关系，另存副本。\n${diff.join("\n")}'))
      await appendBook(result);
  }

  Future<void> pending() async {
    final b = book!;
    final keys = b.meta.keys.where((s) => s.startsWith('pending:')).toList();
    if (keys.isEmpty) {
      toast('没有待处理关系');
      return;
    }
    final all = {
      for (final p in [...b.people, ...b.trash]) p.id: p
    };
    final rows = keys.map((x) => jsonDecode(b.meta[x]!)).toList();
    final names = [
      for (final (i, e) in rows.indexed)
        '${i + 1} · ${all[e[0]]?.name} 与 ${all[e[1]]?.name}（${e[2] == 0 ? "配偶" : "亲子"}）'
    ];
    final s = await options('选择要重试的关系', names);
    if (s == null) return;
    final i = names.indexOf(s), e = rows[i];
    final a = all[e[0]], c = all[e[1]];
    if (!b.people.contains(a) || !b.people.contains(c)) {
      toast('请先恢复双方档案');
      return;
    }
    final exists = b.links.contains((a!.id, c!.id, e[2])) ||
        e[2] == 0 && b.links.contains((c.id, a.id, 0));
    final issue = b.problem(a, c, e[2]);
    if (!exists && issue != null) {
      toast(issue);
      return;
    }
    if (await confirm(exists ? '关系已存在，移出待处理列表？' : '确认恢复这条关系？'))
      await commit(() {
        if (!exists) b.connect(a, c, e[2]);
        b.meta.remove(keys[i]);
      });
  }

  Future<void> special(Person p) async {
    final b = book!;
    final op =
        await options('家庭档案', ['婚姻记录', '收养', '过继', '继亲', '长幼排序', '未考证占位']);
    if (op == null) return;
    if (op == '未考证占位') {
      await commit(() {
        if (p.info['placeholder'] == '1') {
          p.info.remove('placeholder');
        } else {
          p.info['placeholder'] = '1';
        }
      });
      return;
    }
    if (op == '长幼排序') {
      final v = await form(op, {'order': '同辈顺序（正整数） *', 'rank': '排行称呼'},
          initial: {
            'order': p.info['order'] ?? '',
            'rank': p.info['rank'] ?? ''
          },
          validate: (m) =>
              (int.tryParse(m['order'] ?? '') ?? 0) < 1 ? '请输入正整数' : null);
      if (v != null) await commit(() => p.info.addAll(v));
      return;
    }
    final spouse = op == '婚姻记录';
    final candidates = b.people
        .where((x) => spouse
            ? b.links.contains((p.id, x.id, 0)) ||
                b.links.contains((x.id, p.id, 0))
            : x.level == p.level - 1)
        .toList();
    if (candidates.isEmpty) {
      toast(spouse ? '请先关联配偶' : '请先录入上一代成员');
      return;
    }
    final other =
        await choose(spouse ? '选择配偶' : '选择${p.name}的非生亲家长', candidates);
    if (other == null) return;
    final key = spouse ? '婚姻 · ${other.id}' : '$op · ${other.id}';
    final reverse = '${spouse ? "婚姻" : "$op 子女"} · ${p.id}';
    if (p.info.containsKey(key)) {
      final action = await options(p.info[key]!, ['重新填写', '移除此记录']);
      if (action == null) return;
      if (action == '移除此记录') {
        if (await confirm('从双方档案移除这条补充记录？原有谱图连线保留。'))
          await commit(() {
            p.info.remove(key);
            other.info.remove(reverse);
            if (spouse) {
              p.info.remove('marriage:${other.id}');
              other.info.remove('marriage:${p.id}');
            }
          });
        return;
      }
    }
    if (!spouse &&
        (b.links.contains((other.id, p.id, 1)) ||
            [
              '收养',
              '过继',
              '继亲'
            ].any((s) => s != op && p.info.containsKey('$s · ${other.id}')))) {
      toast('已有其他亲子关系，请先核对');
      return;
    }
    final status =
        spouse ? await options('婚姻状态', ['已婚', '离异', '丧偶', '待考']) : op;
    if (status == null) return;
    final data = await form(op, {'date': '起止日期', 'note': '说明与子女'},
        help: '$status · 参与关系查询，保留原有谱图。', initial: {'status': status});
    if (data == null) return;
    final value = data.values.where((s) => s.isNotEmpty).join(' · ');
    await commit(() {
      if (spouse) {
        p.info['marriage:${other.id}'] = status;
        other.info['marriage:${p.id}'] = status;
      }
      p.info[key] = '${other.name} · $value';
      other.info['${spouse ? "婚姻" : "$op 子女"} · ${p.id}'] =
          '${p.name} · $value';
    });
  }

  Future<void> closeFamily() async {
    final b = book!;
    final p = await choose('选择查看起点', b.people);
    if (p == null) return;
    final mode =
        await options('查看范围', ['两步近亲', '直系祖先', '全部后代', '夫妻与子女', '同房支']);
    if (mode == null) return;
    final kin = Kin(b);
    final ids = {p};
    if (mode == '同房支') {
      final branch = p.info['branch'];
      if (branch == null || branch.isEmpty) {
        toast('起点未填写房支');
        return;
      }
      ids.addAll(b.people.where((x) => x.info['branch'] == branch));
    } else if (mode == '直系祖先' || mode == '全部后代') {
      ids.addAll(kin.walk(p, mode == '直系祖先' ? kin.up : kin.down).keys);
    } else if (mode == '夫妻与子女') {
      ids.addAll(kin.down[p] ?? []);
      ids.addAll((kin.all[p] ?? <Person>[]).where((x) => x.level == p.level));
    } else
      for (int i = 0; i < 2; i++) {
        for (final x in ids.toList()) {
          ids.addAll(kin.all[x] ?? []);
        }
      }
    final view = Book(b.title)
      ..meta = {'offset': '${b.offset}'}
      ..people.addAll(ids);
    final keys = ids.map((x) => x.id).toSet();
    view.links.addAll(
        b.links.where((e) => keys.contains(e.$1) && keys.contains(e.$2)));
    final result = await Navigator.push<Person>(
        context,
        MaterialPageRoute(
            builder: (c) => Scaffold(
                appBar: AppBar(title: Text('${p.name} · $mode')),
                body: Tree(view, p, (x) => Navigator.pop(c, x)))));
    if (result != null) await open(result);
  }
}
