part of 'main.dart';

extension Guide on _HomeState {
  Future<void> photoReport() async {
    final store = widget.store;
    if (store == null || busy) return;
    final media = MediaFiles('${store.db.path}.media');
    late PhotoReport report;
    await working('检查本机照片和历史快照', () async {
      report = await media.inspect(store.photoSources(checkpoint));
    });
    if (!mounted) return;
    final canClean = report.intact && report.unused.isNotEmpty;
    final clean = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
                title: const Text('照片存储检查'),
                scrollable: true,
                content: Text(
                    '${report.summary}\n\n${report.intact ? "检查已覆盖当前族谱、回收站、历史和撤销记录。" : "请保留原始文件并核对外部备份，暂不清理。"}'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text('关闭')),
                  if (canClean)
                    TextButton(
                        onPressed: () => Navigator.pop(c, true),
                        child: const Text('清理未引用文件'))
                ]));
    if (clean != true ||
        !await confirm(
            '将永久删除 ${report.unused.length} 个未引用的旧照片文件，无法撤销。请先确认已备份。')) return;
    await working('再次核对引用', () async {
      final n =
          await media.clean(store.photoSources(checkpoint), report.unused);
      toast('已清理 $n 个文件');
    });
  }

  Future<void> edition() async {
    final b = book!;
    const fields = {
      'edition': '修谱届次',
      'compiled': '修谱年月或历史纪年',
      'editors': '主修、编修与校对',
      'founder': '始祖',
      'settler': '迁始祖或开基祖',
      'origins': '宗族源流',
      'changes': '本次续谱说明'
    };
    final data = await form('修谱与宗族资料', fields,
        initial: {for (final k in fields.keys) k: b.meta[k] ?? ''},
        multi: {'origins', 'changes'},
        help: '始祖姓名按原文记录，不会改变世代或谱图。完整版 PDF 封面会显示届次、修谱年月及修谱人员。');
    if (data != null) await commit(() => b.meta.addAll(data));
  }

  Future<void> biography(Person p) async {
    final key = '行传:${p.id}';
    final b = book!;
    final v = await form('人物行传', {'body': '行传正文 *'},
        initial: {'body': b.meta[key] ?? narrative(b, p)},
        multi: {'body'},
        help: '首次按现有记录生成。请核对并编辑，保存后独立保留，不会覆盖生平。完整版 PDF 会收录此稿。');
    if (v != null) await commit(() => b.meta[key] = v['body']!);
  }

  Future<void> statistics(FamilyStats s) async {
    final years = s.lifetimes;
    await Navigator.push<void>(
        context,
        MaterialPageRoute(
            builder: (c) => Scaffold(
                appBar: AppBar(title: const Text('家族统计')),
                body: ListView(padding: const EdgeInsets.all(16), children: [
                  panel('统计口径', [
                    Text(
                        '共 ${s.count} 人，其中 ${s.complete} 人已填写性别、生存状态、出生资料并有关联记录。仅统计当前族谱，不含回收站。'),
                    Text('年龄和寿命仅统计公历日期完整的成员。出生年代按已填公历年份统计。'),
                    if (years.isNotEmpty)
                      Text(
                          '${years.length} 人平均享年 ${(years.reduce((a, b) => a + b) / years.length).toStringAsFixed(1)} 岁\n最高享年 ${years.reduce((a, b) => a > b ? a : b)} 岁 · ${s.longest.map((p) => p.name).join("、")}')
                  ]),
                  for (final group in s.groups.entries)
                    panel(group.key, [
                      for (final item in group.value.entries)
                        ListTile(
                            title: Text(item.key),
                            trailing: Text('${item.value} 人'),
                            subtitle: LinearProgressIndicator(
                                value: item.value / s.count,
                                color: pine,
                                backgroundColor: const Color(0xffedf1ea)))
                    ])
                ]))));
  }

  Future<void> guide() async {
    final raw = await rootBundle.loadString('功能与使用说明.md');
    final imagePattern = RegExp(r'^!\[([^\]]*)\]\(([^)]+)\)$');
    final sections = raw.replaceAll('\r', '').split('\n## ').skip(1).map((s) {
      final lines = s.split('\n');
      final items = <({String text, String? asset})>[];
      for (var line in lines.skip(1)) {
        final trimmed = line.trim();
        final img = imagePattern.firstMatch(trimmed);
        if (img != null) {
          items.add((text: img[1]!.trim(), asset: img[2]!.trim()));
          continue;
        }
        line = trimmed.replaceAll('**', '').replaceAll('`', '');
        if (line.isEmpty ||
            line.startsWith('| ---') ||
            line == 'text' ||
            line.startsWith('```')) {
          continue;
        }
        if (line.startsWith('|')) {
          line = line
              .split('|')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .join(' · ');
        }
        items.add((text: line, asset: null));
      }
      return (lines.first.trim(), items);
    }).toList();
    var query = '';
    if (!mounted) return;
    await Navigator.push<void>(
        context,
        MaterialPageRoute(
            builder: (c) => StatefulBuilder(builder: (pageCtx, refresh) {
                  final results = sections
                      .where((e) =>
                          e.$1.toLowerCase().contains(query) ||
                          e.$2.any((item) =>
                              item.text.toLowerCase().contains(query)))
                      .toList();
                  if (query.isNotEmpty) {
                    results.sort((a, b) =>
                        (b.$1.toLowerCase().contains(query) ? 1 : 0) -
                        (a.$1.toLowerCase().contains(query) ? 1 : 0));
                  }
                  return Scaffold(
                      appBar: AppBar(title: const Text('使用帮助')),
                      body: SafeArea(
                          child: Column(children: [
                        Padding(
                            padding: const EdgeInsets.all(16),
                            child: TextField(
                                decoration: const InputDecoration(
                                    prefixIcon: Icon(Icons.search),
                                    hintText: '搜索备份、字辈、农历、更新等'),
                                onChanged: (s) => refresh(
                                    () => query = s.trim().toLowerCase()))),
                        Expanded(
                            child: results.isEmpty
                                ? const Center(child: Text('没有找到相关说明'))
                                : ListView(children: [
                                    for (final (title, items) in results)
                                      ExpansionTile(
                                          key: ValueKey((title, query)),
                                          initiallyExpanded: query.isNotEmpty,
                                          title: Text(title, style: ink),
                                          childrenPadding:
                                              const EdgeInsets.fromLTRB(
                                                  20, 0, 20, 16),
                                          expandedCrossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            for (final item in items)
                                              if (title
                                                      .toLowerCase()
                                                      .contains(query) ||
                                                  item.text
                                                      .toLowerCase()
                                                      .contains(query))
                                                if (item.asset != null)
                                                  Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                            top: 12),
                                                    child: InkWell(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              12),
                                                      onTap: () =>
                                                          Navigator.push<void>(
                                                        pageCtx,
                                                        MaterialPageRoute(
                                                          builder: (_) =>
                                                              Scaffold(
                                                            backgroundColor:
                                                                Colors.black,
                                                            appBar: AppBar(
                                                              title: Text(item
                                                                      .text
                                                                      .isEmpty
                                                                  ? '界面截图'
                                                                  : item.text),
                                                            ),
                                                            body: Center(
                                                              child:
                                                                  InteractiveViewer(
                                                                maxScale: 5,
                                                                child: Image.asset(
                                                                    item.asset!),
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                      child: Container(
                                                        padding:
                                                            const EdgeInsets
                                                                .all(10),
                                                        decoration:
                                                            BoxDecoration(
                                                          color: Colors.white,
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(12),
                                                          border: Border.all(
                                                            color: const Color(
                                                                0xffd5e0d9),
                                                          ),
                                                        ),
                                                        child: Column(
                                                          children: [
                                                            ClipRRect(
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                          8),
                                                              child:
                                                                  Image.asset(
                                                                item.asset!,
                                                                height: 300,
                                                                fit: BoxFit
                                                                    .contain,
                                                              ),
                                                            ),
                                                            if (item.text
                                                                .isNotEmpty)
                                                              Padding(
                                                                padding:
                                                                    const EdgeInsets
                                                                        .only(
                                                                        top: 8),
                                                                child: Text(
                                                                  '${item.text}（点击放大）',
                                                                  textAlign:
                                                                      TextAlign
                                                                          .center,
                                                                  style:
                                                                      const TextStyle(
                                                                    fontSize:
                                                                        12,
                                                                    color: pine,
                                                                  ),
                                                                ),
                                                              ),
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                  )
                                                else
                                                  Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                              top: 10),
                                                      child: SelectableText(
                                                          item.text
                                                              .replaceFirst(
                                                                  '### ', ''),
                                                          style: TextStyle(
                                                              height: 1.6,
                                                              color: item.text
                                                                      .startsWith(
                                                                          '###')
                                                                  ? pine
                                                                  : null,
                                                              fontWeight: item
                                                                      .text
                                                                      .startsWith(
                                                                          '###')
                                                                  ? FontWeight
                                                                      .bold
                                                                  : null)))
                                          ])
                                  ]))
                      ])));
                })));
  }
}
