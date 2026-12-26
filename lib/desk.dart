part of 'main.dart';

const device = MethodChannel('jiapu/device');

List<int> reminderTimes(Library library, DateTime now) {
  final days = <int>{};
  for (final b in library.books) {
    for (final e in events(b, now)) {
      final d = DateTime(e.day.year, e.day.month, e.day.day, 9);
      if (d.isAfter(now)) days.add(d.millisecondsSinceEpoch);
    }
  }
  return days.toList()..sort();
}

Future<bool> refreshReminders(Library library) async {
  if (!Platform.isAndroid) return false;
  try {
    if (await device.invokeMethod<bool>('notifications') != true) return false;
    return await device.invokeMethod<bool>(
            'schedule', reminderTimes(library, DateTime.now())) ==
        true;
  } catch (e, st) {
    diagnostics.record('reminders.refresh', e, st);
    return false;
  }
}

extension Desk on _HomeState {
  Future<void> notifications() async {
    final on = await device.invokeMethod<bool>('notifications') == true;
    final op = await options('纪念日通知 · ${on ? "已开启" : "未开启"}',
        [if (on) '关闭提醒', on ? '刷新提醒' : '开启提醒']);
    if (op == null) return;
    if (op == '关闭提醒') {
      await device.invokeMethod<bool>('enable', false);
      toast('已关闭提醒');
      return;
    }
    if (!await confirm(
        '为全部族谱安排未来 30 天的本地提醒，上午 9 点左右通知，不显示姓名。打开应用或保存时更新，系统节电设置可能延迟提醒。'))
      return;
    if (await device.invokeMethod<bool>('enable', true) != true) {
      toast('未获得通知权限');
      return;
    }
    toast(await refreshReminders(lib) ? '已更新提醒，请确保系统允许通知' : '安排失败，请检查系统设置');
  }

  Widget dashboard(Book b) {
    if (b.people.isEmpty) return const SizedBox.shrink();
    final stats = FamilyStats(b, DateTime.now());
    final upcoming = events(b, DateTime.now()).firstOrNull;
    return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: panel('修谱工作台', [
          ListTile(
              leading: const Icon(Icons.bar_chart),
              title: const Text('家族统计'),
              subtitle: Text('基础资料齐全 ${stats.complete} / ${stats.count} 人'),
              trailing: Text('${stats.percent}%', style: ink),
              onTap: () => statistics(stats)),
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: LinearProgressIndicator(
                  value: stats.complete / stats.count,
                  color: pine,
                  backgroundColor: const Color(0xffe1eae2))),
          ListTile(
              leading: const Icon(Icons.fact_check_outlined),
              title: const Text('待补资料与异常关系'),
              subtitle: const Text('按问题分类，逐项核对成员'),
              trailing: const Icon(Icons.chevron_right),
              onTap: worklist),
          ListTile(
              leading: const Icon(Icons.event_outlined),
              title: const Text('近期纪念日'),
              subtitle: Text(upcoming == null
                  ? '未来 30 天暂无记录'
                  : '${upcoming.title} · ${upcoming.detail}'),
              onTap: () => task(() => calendarPage(false))),
          ListTile(
              leading: const Icon(Icons.manage_history),
              title: const Text('最近修改'),
              onTap: () => task(showLog))
        ]));
  }

  Future<void> worklist() async {
    final b = book!;
    final offset = b.offset;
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
                                                    '${p.name} · 第 ${p.level + offset} 世'),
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
