import 'dart:async' show Completer, runZonedGuarded;
import 'dart:io' show Directory, File, Platform;
import 'diagnostics.dart';
import 'ged.dart';
import 'insights.dart';
import 'media_ui.dart';
import 'calendar.dart';
import 'vault.dart';
import 'recovery.dart';
import 'importer.dart';
import 'dart:ui' as ui;
import 'package:flutter/services.dart' show MethodChannel, rootBundle;
import 'publish.dart';
import 'guapu.dart';
import 'guapu_codec.dart';
import 'records.dart';
import 'kin.dart';
import 'relations.dart';
import 'overview.dart';
import 'profile.dart';

import 'dart:convert';
import 'package:crypto/crypto.dart' show sha256;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'storage.dart';
import 'updater.dart';

import 'book.dart';
import 'tree.dart';
part 'workbench.dart';
part 'tools20.dart';
part 'reader.dart';
part 'desk.dart';
part 'guide.dart';
part 'tools_page.dart';
part 'entry_tools.dart';
part 'update_ui.dart';

Future<void> _boot() async {
  WidgetsFlutterBinding.ensureInitialized();
  await attachDiagnostics();
  diagnostics.installGlobalHandlers();
  try {
    final store = await activeStore();
    final loaded = await store.load(lazyMedia: true);
    largeText.value = loaded.books.firstOrNull?.meta['large'] == '1';
    runApp(App(loaded, store.save, store: store));
    refreshReminders(loaded);
  } catch (e, st) {
    diagnostics.record('startup', e, st);
    runApp(MaterialApp(home: Recovery(_boot)));
  }
}

void main() {
  runZonedGuarded(
    () => _boot(),
    (error, stack) => diagnostics.record('zone', error, stack),
  );
}

final largeText = ValueNotifier<bool>(false);

class App extends StatelessWidget {
  final Library lib;
  final Future<void> Function(String) save;
  final LocalStore? store;
  final UpdateBridge? updateBridge;
  const App(
    this.lib,
    this.save, {
    super.key,
    this.store,
    this.updateBridge,
  });
  @override
  Widget build(BuildContext context) => MaterialApp(
        builder: (ctx, child) => MediaScope(
            media: store?.media,
            child: ValueListenableBuilder<bool>(
                valueListenable: largeText,
                builder: (ctx, on, _) => MediaQuery(
                    data: MediaQuery.of(ctx).copyWith(
                        textScaler:
                            on && MediaQuery.textScalerOf(ctx).scale(1) < 1.25
                                ? const TextScaler.linear(1.25)
                                : MediaQuery.textScalerOf(ctx)),
                    child: child!))),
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
        home: Home(lib, save, store: store, updateBridge: updateBridge),
      );
}

class Home extends StatefulWidget {
  final Library lib;
  final Future<void> Function(String) save;
  final LocalStore? store;
  final UpdateBridge? updateBridge;
  const Home(
    this.lib,
    this.save, {
    super.key,
    this.store,
    this.updateBridge,
  });
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  late Library lib = widget.lib;
  int index = 0, tab = 0;
  bool busy = false;
  Person? selected;
  String query = '';
  UpdateBridge? _updateBridge;
  bool _updateAutoCheck = true;
  String _updateChannel = 'stable';
  DeviceAppInfo? _cachedAppInfo;
  bool _checkingUpdate = false;
  bool _downloadingUpdate = false;

  @override
  void initState() {
    super.initState();
    _setupUpdater();
  }

  void _updateState(VoidCallback fn) => setState(fn);
  Book? get book => lib.books.isEmpty ? null : lib.books[index];
  void toast(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  String? checkpoint;
  int? lastBook;
  bool redo = false;
  Future<void> rewind() async {
    final raw = checkpoint;
    if (raw == null || busy || index != lastBook) return;
    final label = redo ? '重做' : '撤销';
    final previous = widget.store == null
        ? Library.parse(raw)
        : await widget.store!.expand(raw, lazyMedia: true);
    final old = previous.books[index];
    if (!mounted ||
        !await confirm(
            '$label「${book!.title}」最近一次修改？\n成员 ${book!.people.length} → ${old.people.length}，关系 ${book!.links.length} → ${old.links.length}。'))
      return;
    await commit(() {
      lib.books[index] = old;
      selected = null;
      tab = 0;
    }, replay: true);
  }

  Future<void> commit(VoidCallback change, {bool replay = false}) async {
    if (busy) return;
    final priorIndex = index, count = lib.books.length;
    final before = widget.store?.previous ?? lib.encode();
    try {
      setState(() {
        busy = true;
        change();
        filters.clear();
        query = '';
      });
      await widget.save(lib.encode());
      if (widget.store != null) {
        await widget.store!.media.externalizeLibrary(lib);
      }
      checkpoint =
          count == lib.books.length && index == priorIndex ? before : null;
      lastBook = index;
      redo = replay && !redo;
      refreshReminders(lib);
      largeText.value = book?.meta['large'] == '1';
    } catch (e, st) {
      diagnostics.record('commit', e, st);
      try {
        lib = widget.store == null
            ? Library.parse(before)
            : await widget.store!.expand(before, lazyMedia: true);
      } catch (rollbackError, rollbackStack) {
        diagnostics.record('commit.rollback', rollbackError, rollbackStack);
        runApp(MaterialApp(home: Recovery(_boot)));
        return;
      }
      index = priorIndex;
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
    if (b.meta.containsKey('offset') &&
        b.generation(p) < 1 &&
        !await confirm('将所有世代顺延，恢复的祖先设为第一世，继续吗？')) return;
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
      final store = widget.store;
      final key = jsonEncode([index, person?.id, base?.id, delta]);
      final sourceStamp =
          sha256.convert(utf8.encode(jsonEncode(person ?? base))).toString();
      Map<String, String>? saved;
      try {
        saved = await store?.draft(key);
      } catch (e, st) {
        diagnostics.record('edit.draft', e, st);
        toast('草稿无法读取，已保留原草稿');
        return;
      }
      if (!mounted) return;
      Map<String, String>? draft;
      if (saved != null) {
        final choice = await options(
            '发现本机草稿 · ${saved["name"] ?? title}', ['继续填写', '丢弃草稿']);
        if (choice == null) return;
        if (choice == '继续填写') {
          final old = saved.remove('_sourceStamp');
          if ((person != null || base != null) && old != sourceStamp) {
            if (!await confirm(
                '原档案已有变化或草稿来自旧版。继续会把草稿中的姓名、资料和头像带入表单，保存前请逐项核对。取消将保留草稿。'))
              return;
          }
          draft = saved;
        } else {
          await store!.saveDraft(key, null);
        }
      }
      var pending = Future<void>.value();
      void write(Map<String, String>? data) {
        if (data != null) data['_sourceStamp'] = sourceStamp;
        pending = pending
            .then((_) => store!.saveDraft(key, data))
            .catchError((Object e) {
          if (mounted) toast('草稿写入失败，请及时保存');
        });
      }

      if (!mounted) return;
      final data = await Navigator.push<Map<String, String>>(
        context,
        MaterialPageRoute(
            builder: (_) => ProfileEditor(title, person,
                draft: draft,
                onDraft: store == null ? null : write,
                repeatable: base != null && delta == 1,
                defaults:
                    person == null ? book!.suggest(base, delta) : const {},
                branches: book!.branches)),
      );
      await pending;
      if (data == null || !mounted) return;
      final again = data.remove('_again') == '1';
      if (person == null &&
          book!.people.any((p) =>
              p.name == data['name'] &&
              p.level == (base?.level ?? 0) + delta)) {
        if (!await confirm('同世代已有同名成员「${data["name"]}」，确认仍要新增？')) return;
        if (!mounted) return;
      }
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
      final current = book!;
      await commit(() {
        final name = data.remove('name')!, note = data.remove('note')!;
        final p = person ?? book!.add(name, note, base, delta);
        book!.rename(p, name);
        p.note = note;
        p.info = data;
        if (second != null) book!.connect(second, p, 1);
        selected = p;
        tab = 1;
      });
      if (!mounted || book != current) return;
      if (store != null) {
        write(null);
        await pending;
      }
      if (again && mounted && book == current)
        await edit(title, base: base, delta: delta);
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
                          Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 8,
                              children: [
                                for (final label in ['添加父母', '添加配偶', '添加子女'])
                                  OutlinedButton(
                                      onPressed: () => Navigator.pop(c, label),
                                      child: Text(label))
                              ]),
                          Wrap(alignment: WrapAlignment.center, children: [
                            for (final entry in {
                              '个人相册': Icons.photo_library_outlined,
                              '人生经历': Icons.timeline,
                              '人物行传': Icons.description_outlined
                            }.entries)
                              TextButton.icon(
                                  icon: Icon(entry.value, size: 18),
                                  label: Text(entry.key),
                                  onPressed: () => Navigator.pop(c, entry.key))
                          ]),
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
                          if (p.note.isNotEmpty ||
                              p.info.keys.any((k) =>
                                  labels.containsKey(k) || k.contains(' · ')))
                            const ListTile(title: Text('生平与资料', style: ink)),
                          for (final entry in {
                            ...labels,
                            for (final k
                                in p.info.keys.where((x) => x.contains(' · ')))
                              k: k.split(' · ').first,
                            'placeholder': '待考标记',
                            'order': '同辈顺序',
                            'note': '备注'
                          }.entries)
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
                          const ListTile(title: Text('亲属与关系', style: ink)),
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
                            '家庭档案',
                            book!.me == p ? '取消本人标记' : '设为本人',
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
    if (action == '个人相册' || action == '人生经历') {
      await task(() => culture(action, owner: p));
      return;
    }
    if (action == '人物行传') {
      await biography(p);
      return;
    }
    if (action == '家庭档案') {
      await special(p);
      return;
    }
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
        '解除「${book!.person(e.$1).name}」与「${book!.person(e.$2).name}」的${e.$3 == 0 ? "配偶关系？将同时清除双方这段婚姻的状态和说明。如需保留离异记录，请改用家庭档案。" : "亲子关系？"}双方人物档案均保留。',
      )) {
        await commit(() => book!.unlink(e));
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
    if (a == 'undo') {
      await task(rewind);
      return;
    }
    if (a == 'guide') {
      await task(guide);
      return;
    }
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
        final backupJson = widget.store == null
            ? lib.backup()
            : await widget.store!.exportBackup(lib);
        final path = await FilePicker.platform.saveFile(
          fileName: 'jiapu-${DateTime.now().millisecondsSinceEpoch}.json',
          bytes: Uint8List.fromList(utf8.encode(backupJson)),
        );
        if (path != null) toast('备份已导出');
      } else {
        final other = await pickBackup(context);
        if (other == null) return;
        if (other.books.isEmpty) throw const FormatException();
        if (await confirm(
            '导入 ${other.books.length} 本族谱？\n${other.preview()}\n会新增副本，保留手机上的原有族谱。')) {
          await commit(() {
            index = lib.books.length;
            lib.books.addAll(other.books);
            selected = null;
            tab = 0;
          });
        }
      }
    } on FormatException catch (e) {
      toast(e.message);
    } catch (e, st) {
      diagnostics.record('menu.$a', e, st);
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
              for (final k in [
                'native',
                'milk',
                'courtesy',
                'art',
                'alias',
                'branch',
                'word',
                'birth'
              ])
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
                        ? '传承'
                        : tab == 4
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
                if (checkpoint != null && index == lastBook)
                  PopupMenuItem(
                      value: 'undo', child: Text(redo ? '重做上次修改' : '撤销上次修改')),
                const PopupMenuItem(value: 'guide', child: Text('使用帮助')),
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
                dashboard: dashboard(b),
              )
            : b != null && tab == 3
                ? heritage(b)
                : b != null && tab == 4
                    ? toolsPage(b)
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
                                                      .where(
                                                          (v) => v.isNotEmpty)
                                                      .join(' · '),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                onTap: () => open(p),
                                                trailing: IconButton(
                                                  icon: const Icon(
                                                      Icons.my_location),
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
                      icon: Icon(Icons.auto_stories_outlined), label: '传承'),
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
