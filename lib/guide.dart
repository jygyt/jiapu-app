part of 'main.dart';

extension Guide on _HomeState {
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
    final sections = raw.replaceAll('\r', '').split('\n## ').skip(1).map((s) {
      final lines = s.split('\n');
      final paragraphs = <String>[];
      for (var line in lines.skip(1)) {
        line = line.trim().replaceAll('**', '').replaceAll('`', '');
        if (line.isEmpty || line.startsWith('| ---') || line == 'text')
          continue;
        if (line.startsWith('|'))
          line = line
              .split('|')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .join(' · ');
        paragraphs.add(line);
      }
      return (lines.first, paragraphs);
    }).toList();
    var query = '';
    if (!mounted) return;
    await Navigator.push<void>(
        context,
        MaterialPageRoute(
            builder: (c) => StatefulBuilder(builder: (_, refresh) {
                  final results = sections
                      .where((e) =>
                          e.$1.contains(query) ||
                          e.$2.any((s) => s.toLowerCase().contains(query)))
                      .toList();
                  if (query.isNotEmpty)
                    results.sort((a, b) =>
                        (b.$1.contains(query) ? 1 : 0) -
                        (a.$1.contains(query) ? 1 : 0));
                  return Scaffold(
                      appBar: AppBar(title: const Text('使用帮助')),
                      body: SafeArea(
                          child: Column(children: [
                        Padding(
                            padding: const EdgeInsets.all(16),
                            child: TextField(
                                decoration: const InputDecoration(
                                    prefixIcon: Icon(Icons.search),
                                    hintText: '搜索备份、字辈、打印等'),
                                onChanged: (s) => refresh(
                                    () => query = s.trim().toLowerCase()))),
                        Expanded(
                            child: results.isEmpty
                                ? const Center(child: Text('没有找到相关说明'))
                                : ListView(children: [
                                    for (final (title, lines) in results)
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
                                            for (final line in lines)
                                              if (title.contains(query) ||
                                                  line
                                                      .toLowerCase()
                                                      .contains(query))
                                                Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                            top: 10),
                                                    child: SelectableText(
                                                        line.replaceFirst(
                                                            '### ', ''),
                                                        style: TextStyle(
                                                            height: 1.6,
                                                            color:
                                                                line.startsWith(
                                                                        '###')
                                                                    ? pine
                                                                    : null,
                                                            fontWeight:
                                                                line.startsWith(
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
