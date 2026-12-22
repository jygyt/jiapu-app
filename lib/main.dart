import 'dart:ui' as ui;
import 'package:flutter/services.dart' show MethodChannel;
import 'publish.dart';
import 'records.dart';
import 'kin.dart';
import 'relations.dart';
import 'overview.dart';
import 'profile.dart';

import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'storage.dart';

import 'book.dart';
import 'tree.dart';
part 'workbench.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final store = await LocalStore.open();
    final loaded = await store.load();
    largeText.value = loaded.books.firstOrNull?.meta['large'] == '1';
    runApp(App(loaded, store.save, store: store));
  } catch (e) {
    runApp(
      const MaterialApp(
        home: Scaffold(body: Center(child: Text('无法打开本地族谱，请保留应用数据并重试。'))),
      ),
    );
  }
}

final largeText = ValueNotifier<bool>(false);

class App extends StatelessWidget {
  final Library lib;
  final Future<void> Function(String) save;
  final LocalStore? store;
  const App(this.lib, this.save, {super.key, this.store});
  @override
  Widget build(BuildContext context) => MaterialApp(
        builder: (ctx, child) => ValueListenableBuilder<bool>(
            valueListenable: largeText,
            builder: (ctx, on, _) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                    textScaler:
                        on && MediaQuery.textScalerOf(ctx).scale(1) < 1.25
                            ? TextScaler.linear(1.25)
                            : MediaQuery.textScalerOf(ctx)),
                child: child!)),
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh'),
        supportedLocales: const [Locale('zh')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: pine, primary: pine),
          navigationBarTheme: const NavigationBarThemeData(
            height: 68,
            backgroundColor: Colors.white,
            indicatorColor: Color(0xffdcece3),
          ),
          listTileTheme: const ListTileThemeData(iconColor: pine),
          scaffoldBackgroundColor: const Color(0xfff8f6ef),
          appBarTheme: const AppBarTheme(
            backgroundColor: Color(0xfff8f6ef),
            foregroundColor: pine,
          ),
        ),
        home: Home(lib, save, store: store),
      );
}

class Home extends StatefulWidget {
  final Library lib;
  final Future<void> Function(String) save;
  final LocalStore? store;
  const Home(this.lib, this.save, {super.key, this.store});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  late Library lib = widget.lib;
  int index = 0, tab = 0;
  bool busy = false;
  Person? selected;
  String query = '';
  Book? get book => lib.books.isEmpty ? null : lib.books[index];
  void toast(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  Future<void> commit(VoidCallback change) async {
    if (busy) return;
    final before = lib.encode();
    try {
      setState(() {
        busy = true;
        change();
        filters.clear();
        query = '';
      });
      await widget.save(lib.encode());
      largeText.value = book?.meta['large'] == '1';
    } catch (_) {
      lib = Library.parse(before);
      index = 0;
      selected = null;
      toast('保存失败，已撤销本次修改');
    } finally {
      setState(() {
        busy = false;
      });
    }
  }

  Future<bool> confirm(String msg) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          content: SingleChildScrollView(child: Text(msg)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('确认'),
            ),
          ],
        ),
      ) ??
      false;

  Future<Person?> choose(String title, List<Person> people) async {
    var filter = '';
    return showModalBottomSheet<Person>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => StatefulBuilder(
        builder: (c, update) {
          final matches = people.where((p) => p.name.contains(filter)).toList();
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
            child: SizedBox(
              height: MediaQuery.sizeOf(c).height * .7,
              child: Column(
                children: [
                  ListTile(title: Text(title), trailing: CloseButton()),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      decoration: const InputDecoration(
                        hintText: '姓名、籍贯、房支、字辈或出生年',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (s) => update(() => filter = s),
                    ),
                  ),
                  Expanded(
                    child: matches.isEmpty
                        ? const Center(child: Text('暂无符合条件的成员'))
                        : ListView(
                            children: [
                              for (final p in matches)
                                ListTile(
                                  leading: portrait(p.name, p.info['avatar']),
                                  title: Text(p.name),
                                  subtitle: Text(
                                    [
                                      p.info['birth'],
                                      summary(p),
                                      p.info['rank'],
                                    ]
                                        .whereType<String>()
                                        .where((s) => s.isNotEmpty)
                                        .join(' · '),
                                  ),
                                  onTap: () => Navigator.pop(c, p),
                                ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> linkExisting(Person p) async {
    final b = book!;
    final delta = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text('关联为「${p.name}」的'),
        children: [
          for (final e in {-1: '父母', 0: '配偶', 1: '子女'}.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, e.key),
              child: Text(e.value),
            ),
        ],
      ),
    );
    if (delta == null) return;
    final candidates =
        b.people.where((x) => b.problem(p, x, delta) == null).toList();
    if (candidates.isEmpty) {
      toast('没有世代匹配且可关联的人物，请检查已有关系或新建亲属');
      return;
    }
    final x = await choose('选择已有成员', candidates);
    if (x == null) return;
    final rel = delta == 0
        ? '配偶'
        : delta > 0
            ? '子女'
            : '家长';
    if (await confirm('把「${x.name}」关联为「${p.name}」的$rel？')) {
      await commit(() {
        b.connect(p, x, delta);
        selected = p;
        tab = 1;
      });
    }
  }

  Future<void> bin() async {
    final b = book;
    if (b == null || b.trash.isEmpty) {
      toast('当前族谱的回收站为空');
      return;
    }
    final p = await choose('回收站 · 选择要恢复的人物', b.trash);
    if (p == null || !await confirm('恢复「${p.name}」和可用的原关系？若家长名额已满，将保留现有关系。'))
      return;
    int skipped = 0;
    await commit(() {
      skipped = b.restore(p);
      selected = p;
      tab = 1;
    });
    if (skipped > 0 && selected == p) toast('有 $skipped 条关系冲突未恢复，请手动核对');
  }

  Future<void> edit(
    String title, {
    bool create = false,
    Person? person,
    Person? base,
    int delta = 0,
  }) async {
    if (!create) {
      if (base != null && delta < 0 && book!.parents(base) >= 2) {
        toast('已有两位家长，请先解除错误关系');
        return;
      }
      if (delta < 0 &&
          base != null &&
          book!.meta.containsKey('offset') &&
          book!.generation(base) <= 1) {
        toast('请先在族谱资料调整起始世代');
        return;
      }
      final data = await Navigator.push<Map<String, String>>(
        context,
        MaterialPageRoute(
            builder: (_) => ProfileEditor(title, person,
                defaults:
                    person == null ? book!.suggest(base, delta) : const {},
                branches: book!.branches)),
      );
      if (data == null) return;
      Person? second;
      if (base != null && delta == 1) {
        final spouses = [
          for (final e in book!.links)
            if (e.$3 == 0 && (e.$1 == base.id || e.$2 == base.id))
              book!.person(e.$1 == base.id ? e.$2 : e.$1),
        ];
        if (spouses.isNotEmpty) {
          final choice = await showDialog<int>(
            context: context,
            builder: (c) => SimpleDialog(
              title: const Text('是否同时关联另一位家长？'),
              children: [
                for (final (i, x) in spouses.indexed)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(c, i),
                    child: Text(x.name),
                  ),
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(c, -1),
                  child: Text('仅关联${base.name}'),
                ),
              ],
            ),
          );
          if (choice == null) return;
          if (choice >= 0) second = spouses[choice];
        }
      }
      await commit(() {
        final name = data.remove('name')!, note = data.remove('note')!;
        final p = person ?? book!.add(name, note, base, delta);
        p.name = name;
        p.note = note;
        p.info = data;
        if (second != null) book!.connect(second, p, 1);
        selected = p;
        tab = 1;
      });
      return;
    }
    var name = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: name,
                autofocus: true,
                onChanged: (s) => name = s.trim(),
                maxLength: 32,
                decoration: InputDecoration(labelText: create ? '族谱名称' : '姓名'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (name.isNotEmpty) Navigator.pop(c, true);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await commit(() {
      lib.books.add(Book(name));
      index = lib.books.length - 1;
      selected = null;
      tab = 0;
    });
  }

  Future<void> relations([Person? start]) async {
    final b = book!;
    if (b.people.isEmpty) {
      toast('请先添加成员');
      return;
    }
    final result = await Navigator.push<Person>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            Relations(b, start ?? b.me ?? selected ?? b.people.first, choose),
      ),
    );
    if (result != null && mounted)
      setState(() {
        selected = result;
        tab = 1;
        query = '';
      });
  }

  Future<void> open(Person p) async {
    final kin = Kin(book!);
    final me = book!.me;
    final action = await Navigator.push<String>(
        context,
        MaterialPageRoute(
            builder: (c) => Scaffold(
                  appBar: AppBar(title: const Text('人物档案')),
                  body: SafeArea(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PersonHeader(p, book!),
                          ListTile(
                            leading: const Icon(Icons.hub_outlined),
                            title: Text(
                              me == null || p == me
                                  ? '查看直系亲属'
                                  : '与本人关系 · ${kin.label(kin.path(me, p))}',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => Navigator.pop(c, 'kin'),
                          ),
                          for (final entry in {...labels, 'note': '备注'}.entries)
                            if ((entry.key == 'note'
                                    ? p.note
                                    : p.info[entry.key] ?? '')
                                .isNotEmpty)
                              ListTile(
                                dense: true,
                                title: Text(
                                  entry.value,
                                  style: const TextStyle(color: pine),
                                ),
                                subtitle: SelectableText(
                                  entry.key == 'note'
                                      ? p.note
                                      : p.info[entry.key]!,
                                ),
                              ),
                          for (final e in book!.links.where(
                            (e) => e.$1 == p.id || e.$2 == p.id,
                          ))
                            ListTile(
                              trailing: IconButton(
                                tooltip: '解除关系',
                                icon: const Icon(Icons.link_off),
                                onPressed: () => Navigator.pop(
                                    c, 'unlink:${book!.links.indexOf(e)}'),
                              ),
                              leading: Text(
                                e.$3 == 0
                                    ? '配偶'
                                    : e.$1 == p.id
                                        ? '子女'
                                        : '父母',
                              ),
                              title: Text(book!
                                  .person(e.$1 == p.id ? e.$2 : e.$1)
                                  .name),
                              onTap: () => Navigator.pop(
                                  c, '#${e.$1 == p.id ? e.$2 : e.$1}'),
                            ),
                          for (final a in [
                            '定位人物',
                            book!.me == p ? '取消本人标记' : '设为本人',
                            '添加父母',
                            '添加配偶',
                            '添加子女',
                            '关联已有成员',
                            '编辑资料',
                            '删除人物',
                          ])
                            ListTile(
                              title: Text(
                                a,
                                style:
                                    TextStyle(color: a == '删除人物' ? seal : pine),
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.pop(c, a),
                            ),
                        ],
                      ),
                    ),
                  ),
                )));
    if (action == null) return;
    if (action == 'kin') {
      await relations(p);
      return;
    }
    if (action == '定位人物' || action.startsWith('#')) {
      setState(() {
        selected =
            action.startsWith('#') ? book!.person(action.substring(1)) : p;
        tab = 1;
        query = '';
      });
      return;
    }
    if (action == '设为本人' || action == '取消本人标记') {
      if (book!.me != null &&
          book!.me != p &&
          !await confirm('将本人从「${book!.me!.name}」改为「${p.name}」？')) return;
      await commit(() {
        book!.setSelf(action == '设为本人' ? p : null);
        selected = p;
        tab = 1;
      });
      return;
    }
    if (action == '关联已有成员') {
      await linkExisting(p);
      return;
    }
    if (action.startsWith('unlink:')) {
      final e = book!.links[int.parse(action.substring(7))];
      if (await confirm(
        '解除「${book!.person(e.$1).name}」与「${book!.person(e.$2).name}」的${e.$3 == 0 ? "配偶" : "亲子"}关系？双方档案均保留。',
      )) {
        await commit(() => book!.links.remove(e));
      }
      return;
    }
    if (action == '删除人物') {
      if (await confirm(
        '将「${p.name}」移入回收站？暂时隐藏 ${book!.links.where((e) => e.$1 == p.id || e.$2 == p.id).length} 条关系，可从右上角恢复。',
      ))
        await commit(() {
          book!.remove(p);
          selected = null;
        });
      return;
    }
    await edit(
      action,
      person: action == '编辑资料' ? p : null,
      base: p,
      delta: action == '添加父母'
          ? -1
          : action == '添加子女'
              ? 1
              : 0,
    );
  }

  final filters = <String, String>{};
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

  Future<void> filterPeople() async {
    final b = book!;
    final d = Map.of(filters);
    final offset = b.offset;
    final result = await showDialog<bool>(
        context: context,
        builder: (c) => StatefulBuilder(
            builder: (c, update) => AlertDialog(
                    title: const Text('筛选成员'),
                    content: SingleChildScrollView(
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                      for (final item in [
                        ('branch', '房支', b.branches.toList()),
                        (
                          'level',
                          '世代',
                          b.people
                              .map((x) => '${x.level + offset}')
                              .toSet()
                              .toList()
                        ),
                        ('gender', '性别', ['男', '女', '未知']),
                        ('state', '状态', ['在世', '已故', '未知'])
                      ])
                        DropdownButtonFormField<String>(
                            isExpanded: true,
                            decoration: InputDecoration(labelText: item.$2),
                            initialValue:
                                item.$3.contains(d[item.$1]) ? d[item.$1] : '',
                            items: [
                              const DropdownMenuItem(
                                  value: '', child: Text('全部')),
                              for (final v in item.$3)
                                DropdownMenuItem(value: v, child: Text(v))
                            ],
                            onChanged: (s) => update(() {
                                  if (s == '') {
                                    d.remove(item.$1);
                                  } else {
                                    d[item.$1] = s!;
                                  }
                                }))
                    ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c, false),
                          child: const Text('清空')),
                      FilledButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('应用'))
                    ])));
    if (result != null)
      setState(() {
        filters.clear();
        if (result) filters.addAll(d);
      });
  }

  Future<void> settings() async {
    final b = book!;
    final data = await editCover(context, b);
    if (data != null)
      await commit(() {
        b.title = data.remove('title')!;
        data['offset'] = '${int.parse(data.remove('first')!) - b.earliest}';
        b.meta = data;
      });
  }

  Future<void> addRelative() async {
    final b = book!;
    if (b.people.isEmpty) {
      await edit('添加第一位成员');
      return;
    }
    final p = await choose('为哪位成员添加亲属？', b.people);
    if (p != null) await open(p);
  }

  Future<void> menu(String a) async {
    if (a == '回收站') {
      await bin();
      return;
    }
    if (a == '新建族谱') {
      await edit(a, create: true);
      return;
    }
    if (a.startsWith('#')) {
      setState(() {
        filters.clear();
        index = int.parse(a.substring(1));
        largeText.value = book?.meta['large'] == '1';
        selected = null;
        tab = 0;
        query = '';
      });
      return;
    }
    try {
      if (a == '导出备份') {
        if (!await confirm('将全部族谱（含回收站）导出为未加密文件，请妥善保管。')) return;
        final path = await FilePicker.platform.saveFile(
          fileName: 'jiapu-${DateTime.now().millisecondsSinceEpoch}.json',
          bytes: Uint8List.fromList(utf8.encode(lib.encode())),
        );
        if (path != null) toast('备份已导出');
      } else {
        final result = await FilePicker.platform.pickFiles(withData: true);
        if (result == null) return;
        final other = Library.parse(utf8.decode(result.files.single.bytes!));
        if (other.books.isEmpty) throw const FormatException();
        if (await confirm('导入 ${other.books.length} 本族谱？会新增副本，保留手机上的原有族谱。')) {
          await commit(() {
            index = lib.books.length;
            lib.books.addAll(other.books);
            selected = null;
            tab = 0;
          });
        }
      }
    } catch (_) {
      toast('操作失败，请检查文件格式和存储权限');
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = book;
    final list = b?.people ?? <Person>[];
    final origin = b?.offset ?? 1;
    final matches = list
        .where((p) =>
            [
              p.name,
              for (final k in ['native', 'alias', 'branch', 'word', 'birth'])
                p.info[k] ?? ''
            ].any((s) => s.contains(query)) &&
            filters.entries.every((e) =>
                (e.key == 'level'
                    ? '${origin + p.level}'
                    : p.info[e.key] ?? '未知') ==
                e.value))
        .toList();
    return AbsorbPointer(
      absorbing: busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            b == null
                ? '家谱'
                : tab == 0
                    ? '首页'
                    : tab == 3
                        ? '更多'
                        : b.title,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (tab == 2)
              IconButton(
                  tooltip: '筛选成员',
                  onPressed: filterPeople,
                  icon: Icon(filters.isEmpty
                      ? Icons.filter_alt_outlined
                      : Icons.filter_alt)),
            if (list.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.hub_outlined),
                tooltip: '亲属关系',
                onPressed: () => relations(),
              ),
            PopupMenuButton<String>(
              onSelected: menu,
              itemBuilder: (_) => [
                for (final (i, x) in lib.books.indexed)
                  PopupMenuItem(value: '#$i', child: Text(x.title)),
                for (final a in ['新建族谱', '回收站', '导出备份', '导入备份'])
                  PopupMenuItem(value: a, child: Text(a)),
              ],
            ),
          ],
        ),
        body: b != null && tab == 0
            ? Overview(
                b,
                settings,
                () => setState(() => tab = 1),
                addRelative,
                () => setState(() => tab = 2),
                open,
              )
            : b != null && tab == 3
                ? ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      ListTile(
                        leading: const Icon(Icons.hub_outlined),
                        title: const Text('亲属关系'),
                        subtitle: const Text('两人称谓、共同祖先与直系亲属'),
                        onTap: () => relations(),
                      ),
                      const Text('修谱工具', style: ink),
                      ListTile(
                          leading: const Icon(Icons.groups_outlined),
                          title: const Text('家庭与批量录入'),
                          onTap: () => batchPeople()),
                      ListTile(
                          leading: const Icon(Icons.account_tree_outlined),
                          title: const Text('房支管理'),
                          onTap: branches),
                      ListTile(
                          leading: const Icon(Icons.fact_check_outlined),
                          title: const Text('族谱检查'),
                          onTap: audit),
                      ListTile(
                          leading: const Icon(Icons.document_scanner_outlined),
                          title: const Text('老谱识别'),
                          subtitle: const Text('离线识别中文图片，核对后再录入'),
                          onTap: () => task(scan)),
                      const Text('备份与协作', style: ink),
                      ListTile(
                          leading: const Icon(Icons.merge),
                          title: const Text('合并与增量导入'),
                          onTap: () => task(merge)),
                      ListTile(
                          leading: const Icon(Icons.print_outlined),
                          title: const Text('导出中心'),
                          subtitle: const Text('高清长图、PDF、Excel 与单谱备份'),
                          onTap: () => task(publish)),
                      ListTile(
                          leading: const Icon(Icons.history),
                          title: const Text('修谱历史'),
                          subtitle: const Text('本机自动保留最近 8 次修改前的版本'),
                          onTap: () => task(revisions)),
                      const Text('家族文化', style: ink),
                      for (final kind in ['大事记', '家族相册', '宗祠', '历史文献'])
                        ListTile(
                            leading: Icon(kind == '家族相册'
                                ? Icons.photo_library_outlined
                                : Icons.auto_stories_outlined),
                            title: Text(kind),
                            onTap: () => task(() => culture(kind))),
                      SwitchListTile(
                          title: const Text('大字模式'),
                          value: b.meta['large'] == '1',
                          onChanged: (v) => commit(() {
                                b.meta['large'] = v ? '1' : '0';
                              })),
                      const Text('族谱管理', style: ink),
                      ListTile(
                        leading: const Icon(Icons.edit_note),
                        title: const Text('族谱资料'),
                        subtitle: const Text('名称、堂号、祖籍、字辈与家训'),
                        onTap: settings,
                      ),
                      for (final (i, x) in lib.books.indexed)
                        ListTile(
                          leading: Icon(
                            i == index
                                ? Icons.check_circle
                                : Icons.menu_book_outlined,
                            color: pine,
                          ),
                          title: Text(x.title),
                          subtitle: Text('${x.people.length} 人'),
                          onTap: () => menu('#$i'),
                        ),
                      ListTile(
                        leading: const Icon(Icons.add),
                        title: const Text('新建族谱'),
                        onTap: () => menu('新建族谱'),
                      ),
                      const Divider(),
                      const Text('数据管理', style: ink),
                      for (final e in {
                        '回收站': Icons.restore_from_trash_outlined,
                        '导出备份': Icons.file_upload_outlined,
                        '导入备份': Icons.file_download_outlined,
                      }.entries)
                        ListTile(
                          leading: Icon(e.value),
                          title: Text(e.key),
                          trailing: e.key == '回收站'
                              ? Text('${b.trash.length} 人')
                              : null,
                          onTap: () => menu(e.key),
                        ),
                      const Text(
                        '备份包含全部族谱、头像及回收站资料，文件未加密。导入会追加副本。',
                        style: TextStyle(color: Colors.black54, height: 1.6),
                      ),
                    ],
                  )
                : list.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.account_tree_outlined,
                              size: 58,
                              color: pine,
                            ),
                            const SizedBox(height: 22),
                            Text(
                              b == null ? '从一本家谱开始' : '从自己或一位先祖开始',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 20),
                            FilledButton.icon(
                              icon: const Icon(Icons.add),
                              onPressed: () => b == null
                                  ? edit('新建族谱', create: true)
                                  : edit('添加第一位成员'),
                              label: Text(b == null ? '新建族谱' : '添加第一位成员'),
                            ),
                            if (b == null)
                              TextButton(
                                onPressed: () => menu('导入备份'),
                                child: const Text('从备份导入'),
                              ),
                          ],
                        ),
                      )
                    : tab == 1
                        ? Tree(
                            b!,
                            selected ?? b.me ?? list.first,
                            open,
                            key: ValueKey((
                              b,
                              selected,
                              list.length,
                              b.links.length,
                              b.me
                            )),
                          )
                        : Column(
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(16),
                                child: TextField(
                                  key: ValueKey((b, list.length)),
                                  decoration: const InputDecoration(
                                    prefixIcon: Icon(Icons.search),
                                    hintText: '姓名、籍贯、房支、字辈或出生年',
                                  ),
                                  onChanged: (s) =>
                                      setState(() => query = s.trim()),
                                ),
                              ),
                              Expanded(
                                child: matches.isEmpty
                                    ? const Center(child: Text('没有找到匹配的成员'))
                                    : ListView.builder(
                                        itemCount: matches.length,
                                        itemBuilder: (_, i) {
                                          final p = matches[i];
                                          return ListTile(
                                            leading: portrait(
                                                p.name, p.info["avatar"]),
                                            title: Text(p.name),
                                            subtitle: Text(
                                              [
                                                '第 ${origin + p.level} 世',
                                                p.info['branch'],
                                                p.info['birth'],
                                                summary(p)
                                              ]
                                                  .whereType<String>()
                                                  .where((v) => v.isNotEmpty)
                                                  .join(' · '),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            onTap: () => open(p),
                                            trailing: IconButton(
                                              icon:
                                                  const Icon(Icons.my_location),
                                              onPressed: () => setState(() {
                                                selected = p;
                                                tab = 1;
                                                query = '';
                                              }),
                                            ),
                                          );
                                        },
                                      ),
                              ),
                            ],
                          ),
        bottomNavigationBar: b == null
            ? null
            : NavigationBar(
                selectedIndex: tab,
                onDestinationSelected: (i) => setState(() {
                  tab = i;
                  query = '';
                }),
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.home_outlined),
                    label: "首页",
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.account_tree_outlined),
                    label: '族谱',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.people_outline),
                    label: '成员',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.grid_view_outlined),
                    label: '更多',
                  ),
                ],
              ),
      ),
    );
  }
}
