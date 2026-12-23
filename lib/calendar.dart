import 'package:lunar/lunar.dart';
import 'book.dart';
import 'records.dart';
import 'dates.dart';

typedef Event = ({DateTime day, String title, String detail, Person? person});
List<Event> events(Book b, DateTime now, {bool history = false}) {
  final start = DateTime.utc(now.year, now.month, now.day);
  final list = <Event>[];
  final solar = <int, DateTime>{}, lunar = <int, DateTime>{};
  if (!history) {
    for (int i = 0; i <= 30; i++) {
      final d = start.add(Duration(days: i));
      solar[d.month * 100 + d.day] = d;
      if (d.year >= 1901 && d.year <= 2099) {
        final l = Solar.fromYmd(d.year, d.month, d.day).getLunar();
        lunar[l.getMonth() * 100 + l.getDay()] = d;
      }
    }
  }
  for (final p in b.people) {
    for (final birth in [true, false]) {
      final raw = p.info[birth ? 'birth' : 'death'] ?? '';
      final date = GeneDate.parse(raw);
      if (history) {
        if (date != null)
          list.add((
            day: date.first,
            title: '${p.name} · ${birth ? "出生" : "逝世"}',
            detail: raw,
            person: p
          ));
        continue;
      }
      if (p.info['state'] != (birth ? '在世' : '已故')) continue;
      final l = RegExp(r'^(\d{4})[-年](闰?)(\d{1,2})[-月](\d{1,2})日?$')
          .firstMatch(p.info[birth ? 'lunarBirth' : 'lunarDeath'] ?? '');
      DateTime? target;
      bool validLunar = false;
      if (l != null) {
        final month = int.parse(l[3]!) * (l[2] == '闰' ? -1 : 1),
            day = int.parse(l[4]!);
        try {
          final y = int.parse(l[1]!);
          if (y >= 1901 &&
              y <= 2099 &&
              month != 0 &&
              month.abs() <= 12 &&
              day >= 1 &&
              day <= 30) {
            final converted = Lunar.fromYmd(y, month, day).getSolar();
            validLunar = true;
            target = lunar[month * 100 + day];
            if (target != null &&
                target.isBefore(DateTime.utc(converted.getYear(),
                    converted.getMonth(), converted.getDay()))) target = null;
          }
        } catch (_) {
          target = null;
        }
      }
      final isLunar = target != null;
      if (!validLunar && date?.parts == 3)
        target = solar[date!.first.month * 100 + date.first.day];
      if (target == null || date != null && target.isBefore(date.first))
        continue;
      final days = target.difference(start).inDays;
      list.add((
        day: target,
        title: '${p.name} · ${birth ? "生日" : "忌日"}',
        detail:
            '${days == 0 ? "今天" : "$days 天后"} · ${target.month}月${target.day}日 · 按${isLunar ? "农历" : "公历"}',
        person: p
      ));
    }
  }
  if (history)
    for (final kind in ['大事记', '迁徙记', '祭祖记录']) {
      for (final e in records(b, 'archive:$kind')) {
        final d = GeneDate.parse(e['date'] ?? '');
        if (d != null)
          list.add((
            day: d.first,
            title: e['title'] ?? kind,
            detail: '${e["date"]} · $kind',
            person: null
          ));
      }
    }
  return list..sort((a, b) => a.day.compareTo(b.day));
}
