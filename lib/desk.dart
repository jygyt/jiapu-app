part of 'main.dart';

const device = MethodChannel('jiapu/device');

extension Desk on _HomeState {
  Widget dashboard(Book b) {
    if (b.people.isEmpty) return const SizedBox.shrink();
    return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: panel('修谱工作台', [
          ListTile(
              leading: const Icon(Icons.fact_check_outlined),
              title: const Text('待补资料与异常关系'),
              subtitle: const Text('按问题分类，逐项核对成员'),
              trailing: const Icon(Icons.chevron_right),
              onTap: worklist),
          ListTile(
              leading: const Icon(Icons.event_outlined),
              title: const Text('近期纪念日'),
              subtitle: const Text('查看未来 30 天的生日与忌日'),
              onTap: () => task(() => calendarPage(false))),
          ListTile(
              leading: const Icon(Icons.manage_history),
              title: const Text('最近修改'),
              onTap: () => task(showLog))
        ]));
  }

  Future<void> worklist() async {
    final b = book!;
    final groups = <String, List<(Person, String)>>{};
    void add(String key, Person p, String issue) =>
        (groups[key] ??= []).add((p, issue));
    for (final (p, s) in issues(b)) {
      add(
          s.contains('出生日期待补充')
              ? '出生日期'
              : s.startsWith('同名')
                  ? '同名核对'
                  : s.contains('没有亲属')
                      ? '未关联成员'
                      : '关系及资料异常',
          p,
          s);
    }
    final linked = {
      for (final e in b.links)
        if (e.$3 == 1) e.$2
    };
    final first = b.earliest;
    for (final p in b.people) {
      if (p.level > first && !linked.contains(p.id)) add('家长待补', p, '未关联生亲家长');
      if (p.info['state'] == '已故' && (p.info['grave'] ?? '').isEmpty)
        add('安葬地', p, '安葬地未填写');
      if (p.info['trust'] == '待考' || p.info['placeholder'] == '1')
        add('资料待考', p, '核对资料来源');
    }
    if (groups.isEmpty) {
      toast('暂无待核对项目');
      return;
    }
    final chosen = await Navigator.push<Person>(
        context,
        MaterialPageRoute(
            builder: (c) => Scaffold(
                appBar: AppBar(title: const Text('修谱工作台')),
                body: ListView(children: [
                  for (final e in groups.entries)
                    ListTile(
                        title: Text(e.key),
                        trailing: Text('${e.value.length} 项  ›', style: ink),
                        onTap: () async {
                          final result = await Navigator.push<Person>(
                              c,
                              MaterialPageRoute(
                                  builder: (m) => Scaffold(
                                      appBar: AppBar(title: Text(e.key)),
                                      body: ListView.builder(
                                          itemCount: e.value.length,
                                          itemBuilder: (_, i) {
                                            final (p, s) = e.value[i];
                                            return ListTile(
                                                title: Text(
                                                    '${p.name} · 第 ${p.level + b.offset} 世'),
                                                subtitle: Text(s),
                                                onTap: () =>
                                                    Navigator.pop(m, p));
                                          }))));
                          if (result != null && c.mounted)
                            Navigator.pop(c, result);
                        })
                ]))));
    if (chosen != null && mounted) await open(chosen);
  }

  Future<void> security() async {
    final enabled = await device.invokeMethod<bool>('locked') ?? false;
    if (!await confirm(enabled
        ? '关闭应用锁？之后可直接打开家谱。'
        : '启用应用锁后，打开应用或从后台返回需要验证手机锁屏凭据，同时限制截屏。请保留手机锁屏密码。此功能不会加密数据库。')) return;
    final ok = await device.invokeMethod<bool>('toggle');
    toast(ok == true ? (enabled ? '应用锁已关闭' : '应用锁已开启') : '未完成验证，设置未更改');
  }
}
