class GeneDate {
  final DateTime first, last;
  final int parts;
  GeneDate(this.first, this.last, this.parts);
  static GeneDate? parse(String s) {
    final m = RegExp(
      r'^(\d{1,4})(?:[-年/.](\d{1,2})(?:[-月/.](\d{1,2})日?|月)?|年)?$',
    ).firstMatch(s);
    if (m == null) return null;
    final y = int.parse(m[1]!),
        mo = int.parse(m[2] ?? '1'),
        d = int.parse(m[3] ?? '1');
    final start = DateTime.utc(y, mo, d);
    if (y < 1 || start.year != y || start.month != mo || start.day != d)
      return null;
    return GeneDate(
      start,
      m[3] != null
          ? start
          : m[2] != null
              ? DateTime.utc(y, mo + 1, 0)
              : DateTime.utc(y, 12, 31),
      m[3] != null
          ? 3
          : m[2] != null
              ? 2
              : 1,
    );
  }
}

String age(Map<String, String> f, DateTime now) {
  final born = GeneDate.parse(f['birth'] ?? '');
  final dead = f['state'] == '已故';
  final end = dead ? GeneDate.parse(f['death'] ?? '') : null;
  if (born == null || (dead && end == null) || (!dead && f['state'] != '在世'))
    return '';
  final t = end?.first ?? now, b = born.first;
  final exact = born.parts == 3 && (!dead || end!.parts == 3);
  final n = t.year -
      b.year -
      (exact && (t.month < b.month || t.month == b.month && t.day < b.day)
          ? 1
          : 0);
  return n < 0 ? '' : '${dead ? "享年" : "现年"}${exact ? "" : "约"}$n岁';
}

String? checkDates(Map<String, String> f) {
  final today = DateTime.now();
  for (final k in ['birth', 'death']) {
    final s = f[k] ?? '';
    if (s.isEmpty) continue;
    final d = GeneDate.parse(s);
    final label = k == 'birth' ? '出生' : '逝世';
    if (d == null) return '$label日期无效，请填写公历年、年月或年月日';
    if (d.first.isAfter(DateTime.utc(today.year, today.month, today.day)))
      return '$label日期不能晚于今天';
  }
  final b = GeneDate.parse(f['birth'] ?? ''),
      d = GeneDate.parse(f['death'] ?? '');
  return b != null && d != null && d.last.isBefore(b.first)
      ? '逝世日期不能早于出生日期'
      : null;
}
