part of 'main.dart';

extension Reader on _HomeState {
  Future<void> ged() async {
    final op = await options(
        'GEDCOM 基础交换', ['导入副本', '导出（隐藏在世和未知成员姓名与生卒）', '导出（包含个人资料）']);
    if (op == null) return;
    if (!await confirm(
        '仅交换姓名、性别、公历生卒及基础家庭关系，可能丢失婚姻状态、特殊亲属、照片和其他资料。关系结构仍可见。家庭中的两位家长按配偶处理。请保留原始文件。'))
      return;
    if (op == '导入副本') {
      final f = await FilePicker.platform.pickFiles(withData: true);
      if (f == null) return;
      final b = importGed(utf8.decode(f.files.single.bytes!));
      if (await confirm(
          '新增 ${b.people.length} 人，${b.links.length} 条关系。导入后请核对世代和亲属。'))
        await appendBook(b);
    } else {
      if (book!.people.isEmpty) {
        toast('请先录入成员');
        return;
      }
      final bytes = utf8.encode(exportGed(book!, op.contains('隐藏')));
      final path = await FilePicker.platform.saveFile(
          fileName: 'jiapu-${DateTime.now().millisecondsSinceEpoch}.ged',
          bytes: Uint8List.fromList(bytes));
      if (path != null) toast('已保存 GEDCOM');
    }
  }

  Future<void> readBook() async {
    final b = book!;
    var focus = b.me ?? selected ?? b.people.first;
    await Navigator.push<void>(
        context,
        MaterialPageRoute(
            builder: (c) => StatefulBuilder(
                builder: (c, refresh) => Scaffold(
                    appBar: AppBar(title: const Text('只读浏览'), actions: [
                      IconButton(
                          tooltip: '查找成员',
                          icon: const Icon(Icons.search),
                          onPressed: () async {
                            final p = await choose('查找成员', b.people);
                            if (p != null && c.mounted)
                              refresh(() => focus = p);
                          })
                    ]),
                    body: Tree(b, focus, (p) async {
                      final jump = await showModalBottomSheet<bool>(
                          context: c,
                          showDragHandle: true,
                          useSafeArea: true,
                          builder: (m) => SafeArea(
                                  child: ListView(
                                      padding: const EdgeInsets.all(20),
                                      children: [
                                    PersonHeader(p, b),
                                    FilledButton.icon(
                                        onPressed: () => Navigator.pop(m, true),
                                        icon: const Icon(
                                            Icons.center_focus_strong),
                                        label: const Text('定位到此人')),
                                    for (final e in labels.entries)
                                      if ((p.info[e.key] ?? '').isNotEmpty)
                                        ListTile(
                                            title: Text(e.value),
                                            subtitle: Text(p.info[e.key]!,
                                                style: const TextStyle(
                                                    fontSize: 19,
                                                    height: 1.6,
                                                    color: pine))),
                                    if (p.note.isNotEmpty) Text(p.note)
                                  ])));
                      if (jump == true && c.mounted) refresh(() => focus = p);
                    })))));
  }

  Future<void> calendarPage(bool history) async {
    final b = book!;
    final rows = events(b, DateTime.now(), history: history);
    final ages = <String, int>{};
    for (final p in b.people.where((p) => p.info['state'] == '在世')) {
      final n =
          int.tryParse((p.info['birth'] ?? '').split(RegExp(r'[-年/.]')).first);
      final age = n == null ? null : DateTime.now().year - n;
      final group = age == null || age < 0
          ? '待补充'
          : age < 18
              ? '未满18岁'
              : age < 60
                  ? '18至59岁'
                  : '60岁及以上';
      ages[group] = (ages[group] ?? 0) + 1;
    }
    final picked = await Navigator.push<Person>(
        context,
        MaterialPageRoute(
            builder: (c) => Scaffold(
                appBar: AppBar(title: Text(history ? '家族时间轴' : '近期纪念日')),
                body: ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: rows.length + 1,
                    itemBuilder: (_, i) {
                      if (i == 0)
                        return panel(
                            history ? '共 ${rows.length} 条' : '今天及未来 30 天', [
                          Text(history
                              ? '收录可识别公历日期的生卒、大事记、迁徙和祭祖记录。'
                              : '在世成员生日和已故成员忌日。优先使用数字农历年月日，闰月仅在对应闰月提醒。'),
                          if (!history && ages.isNotEmpty)
                            Text(
                                '在世成员 · 按出生年份估算\n${ages.entries.map((e) => "${e.key} ${e.value} 人").join("　")}'),
                          if (rows.isEmpty) const Text('暂无符合条件的记录')
                        ]);
                      final e = rows[i - 1];
                      return ListTile(
                          leading: Icon(
                              history ? Icons.history : Icons.event_outlined,
                              color: pine),
                          title: Text(e.title),
                          subtitle: Text(e.detail),
                          onTap: e.person == null
                              ? null
                              : () => Navigator.pop(c, e.person));
                    }))));
    if (picked != null && mounted) await open(picked);
  }
}
