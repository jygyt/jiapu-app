part of 'main.dart';

extension EntryTools on _HomeState {
  Future<Map<String, String>?> form(String title, Map<String, String> fields,
      {Map<String, String> initial = const {},
      Set<String> multi = const {},
      String? help,
      String button = '保存',
      String? Function(Map<String, String>)? validate}) async {
    final data = Map<String, String>.of(initial);
    final key = GlobalKey<FormState>();
    return Navigator.push<Map<String, String>>(
        context,
        MaterialPageRoute(
            builder: (c) => Scaffold(
                appBar: AppBar(title: Text(title), actions: [
                  TextButton(
                      onPressed: () {
                        if (!key.currentState!.validate()) return;
                        final problem = validate?.call(data);
                        if (problem != null) {
                          ScaffoldMessenger.of(c)
                              .showSnackBar(SnackBar(content: Text(problem)));
                          return;
                        }
                        Navigator.pop(c, data);
                      },
                      child: Text(button))
                ]),
                body: SafeArea(
                    child: Form(
                        key: key,
                        child: SingleChildScrollView(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (help != null)
                                    Text(help,
                                        style: const TextStyle(
                                            height: 1.7, color: pine)),
                                  for (final e in fields.entries)
                                    Padding(
                                        padding: const EdgeInsets.only(top: 16),
                                        child: TextFormField(
                                            initialValue: data[e.key],
                                            validator: (s) =>
                                                e.value.endsWith('*') &&
                                                        (s ?? '').trim().isEmpty
                                                    ? '请填写此项'
                                                    : null,
                                            minLines:
                                                multi.contains(e.key) ? 6 : 1,
                                            maxLines: multi.contains(e.key)
                                                ? null
                                                : 1,
                                            decoration: InputDecoration(
                                                labelText: e.value,
                                                border:
                                                    const OutlineInputBorder(),
                                                fillColor: Colors.white,
                                                filled: true),
                                            onChanged: (s) =>
                                                data[e.key] = s.trim()))
                                ])))))));
  }

  Future<String?> options(String title, List<String> choices) =>
      showDialog<String>(
          context: context,
          builder: (c) => SimpleDialog(title: Text(title), children: [
                for (final s in choices)
                  SimpleDialogOption(
                      onPressed: () => Navigator.pop(c, s), child: Text(s))
              ]));
  Future<void> branches() async {
    final b = book!;
    final names = b.branches.toList();
    final choices = [
      for (final n in names)
        '$n · ${b.people.where((x) => x.info['branch'] == n).length} 人',
      '新建房支'
    ];
    final picked = await options('房支管理', choices);
    if (picked == null) return;
    final old = picked == choices.last ? '' : names[choices.indexOf(picked)];
    final d = await form(
        '房支资料',
        {
          'name': '房支名称 *',
          'founder': '房祖',
          'region': '地区',
          'description': '简介及迁徙记录'
        },
        initial: {
          'name': old,
          if (old.isNotEmpty)
            ...Map<String, String>.from(
                jsonDecode(b.meta['branch:$old'] ?? '{}'))
        },
        multi: {'description'},
        help: '在人物档案中选择所属房支。修改名称会同步更新该房成员。',
        validate: (v) =>
            v['name'] != old && names.contains(v['name']) ? '房支已存在' : null);
    if (d == null) return;
    await commit(() {
      if (old.isNotEmpty) {
        b.meta.remove('branch:$old');
        for (final p in [...b.people, ...b.trash]) {
          if (p.info['branch'] == old) p.info['branch'] = d['name']!;
        }
      }
      b.meta['branch:${d["name"]}'] = jsonEncode(d);
    });
  }

  Future<void> batchPeople({String? scan}) async {
    final b = book!;
    final mode = await options('录入方式', ['为已有家长添加子女', '新建家庭', '独立成员']);
    if (mode == null) return;
    Person? parent, second;
    if (mode.startsWith('为')) {
      parent = await choose('选择家长', b.people);
      if (parent == null) return;
      final spouses = [
        for (final e in b.links)
          if (e.$3 == 0 && (e.$1 == parent.id || e.$2 == parent.id))
            b.person(e.$1 == parent.id ? e.$2 : e.$1)
      ];
      if (spouses.isNotEmpty) {
        final names = [
          '仅关联当前家长',
          for (final (i, x) in spouses.indexed) '${i + 1} · ${x.name}'
        ];
        final s = await options('另一位家长', names);
        if (s == null) return;
        final i = names.indexOf(s);
        if (i > 0) second = spouses[i - 1];
      }
    }
    final family = mode == '新建家庭', single = mode == '独立成员';
    final anchor = parent?.level ?? b.earliest;
    final data = await form(
        mode,
        {
          if (parent == null) 'level': single ? '成员世代 *' : '家长世代 *',
          if (family) ...{'a': '家长姓名 *', 'b': '配偶姓名（选填）'},
          'branch': '所属房支',
          'rows': single ? '成员名单 *' : '子女名单 *'
        },
        initial: {
          'level': '${anchor + b.offset}',
          'branch': parent?.info['branch'] ?? '',
          'rows': scan ?? ''
        },
        multi: {'rows'},
        button: '预览',
        help:
            '一人一行，按「姓名，性别，出生日期，备注」填写。仅姓名必填，例如\n陈明，男，1980\n陈芳，女，1982-05\n识别结果请逐条核对后再保存。',
        validate: (v) {
      if ((int.tryParse(v['level'] ?? '') ?? 0) < 1) return '世代须为正整数';
      try {
        parseRows(v['rows']!);
      } on FormatException catch (e) {
        return e.message;
      }
      return null;
    });
    if (data == null) return;
    final rows = parseRows(data['rows']!);
    final seen = b.people.map((x) => x.name).toSet();
    final preview = [
      for (final n in [
        if (family) data['a']!,
        if ((data['b'] ?? '').isNotEmpty) data['b']!,
        for (final r in rows) r['name']!
      ])
        seen.add(n) ? n : '$n（同名，仍会新建）'
    ];
    if (!await confirm('确认新增 ${preview.length} 人？\n${preview.join("、")}'))
      return;
    await commit(() {
      final offset = b.offset;
      if (b.people.isEmpty || parent == null) b.meta['offset'] = '$offset';
      final level = int.parse(data['level']!) - offset;
      Person root(String name) {
        final x = b.add(name, '')..level = level;
        x.info = {'branch': data['branch'] ?? '', 'word': b.wordFor(level)};
        return x;
      }

      if (family) {
        parent = root(data['a']!);
        if ((data['b'] ?? '').isNotEmpty) {
          second = root(data['b']!);
          b.connect(parent!, second!, 0);
        }
      }
      for (final row in rows) {
        final p =
            single ? root(row['name']!) : b.add(row['name']!, '', parent, 1);
        p.note = row['note']!;
        p.info = {
          'branch': data['branch'] ?? '',
          'word': b.wordFor(p.level),
          'gender': row['gender']!,
          'birth': row['birth']!
        };
        if (second != null) b.connect(second!, p, 1);
      }
      selected = parent ?? b.people.last;
      tab = 1;
    });
  }

  Future<void> audit() async {
    final results = issues(book!);
    final p = await Navigator.push<Person>(
        context,
        MaterialPageRoute(
            builder: (c) => Scaffold(
                appBar: AppBar(title: Text('族谱检查 · ${results.length} 项')),
                body: results.isEmpty
                    ? const Center(child: Text('未发现待核对项目'))
                    : ListView.builder(
                        itemCount: results.length,
                        itemBuilder: (_, i) => ListTile(
                            title: Text(results[i].$1.name),
                            subtitle: Text(results[i].$2),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => Navigator.pop(c, results[i].$1))))));
    if (p != null) await open(p);
  }
}
