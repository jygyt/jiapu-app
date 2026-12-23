import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/calendar.dart';
import 'package:jiapu/ged.dart';
import 'package:jiapu/kin.dart';
import 'package:jiapu/records.dart';
import 'package:jiapu/publish.dart';

void main() {
  test('异谱合并映射非生亲与婚姻冲突字段', () {
    final p = Person('甲', 0), q = Person('甲', 0), child = Person('乙', 1);
    p.info['marriage:id'] = '离异';
    q.info['marriage:id'] = '已婚';
    q.info['继亲 子女 · ${child.id}'] = '乙';
    child.info['继亲 · ${q.id}'] = '甲';
    final plan = MergePlan(
        Book('一')..people.add(p), Book('二')..people.addAll([q, child]),
        local: p, remote: q);
    expect(plan.conflictFields[plan.conflicts.single], (q.id, 'marriage:id'));
    final b = plan.build({}, []);
    expect(Kin(b).edge(b.people.last, b.people.first), '继父母');
  });

  test('旧备份和带校验的备份，拒绝被修改的记录', () {
    final l = Library()..books.add(Book('陈家')..people.add(Person('明', 0)));
    for (final s in [l.encode(), l.backup()]) {
      expect(Library.parse(s).preview(), contains('陈家'));
    }
    expect(() => Library.parse(l.backup().replaceFirst('明', '林')),
        throwsFormatException);
  });
  test('非生亲可查询但不计入生亲，移入回收站后不可达', () {
    final a = Person('林', 0), b = Person('秋', 1);
    final book = Book('测试')..people.addAll([a, b]);
    b.info['收养 · ${a.id}'] = '林';
    a.info['收养 子女 · ${b.id}'] = '秋';
    final k = Kin(book);
    expect(k.label(k.path(b, a)), '养父母');
    expect(k.up[b], isNull);
    book.remove(a);
    expect(Kin(book).path(b, a), isEmpty);
    book.restore(a);
    expect(Kin(book).edge(a, b), '收养子女');
  });
  test('离异双方和后代', () {
    final a = Person('林', 0), b = Person('秋', 0), c = Person('平', 1);
    final book = Book('测试')
      ..people.addAll([a, b, c])
      ..connect(a, b, 0)
      ..connect(b, c, 1);
    a.info['marriage:${b.id}'] = '离异';
    final k = Kin(book);
    expect(k.label(k.path(a, c)), contains('前配偶'));
  });
  test('跨年生日、农历正月和时间轴', () {
    final p = Person('林', 0)..info = {'state': '在世', 'birth': '1988-01-01'};
    final b = Book('测试')..people.add(p);
    expect(
        events(b, DateTime(2024, 12, 29)).single.day, DateTime.utc(2025, 1, 1));
    p.info['lunarBirth'] = '1988-01-01';
    expect(
        events(b, DateTime(2025, 1, 20)).single.day, DateTime.utc(2025, 1, 29));
    expect(events(b, DateTime(2025), history: true).single.day.year, 1988);
  });
  test('GEDCOM 家庭往返、日期精度与脱敏', () {
    final a = Person('林', 0),
        b = Person('秋', 0),
        c = Person('平', 1)..info = {'birth': '1981-03'};
    final book = Book('测试')
      ..people.addAll([a, b, c])
      ..connect(a, b, 0)
      ..connect(b, c, 1)
      ..connect(a, c, 1);
    final result = importGed(exportGed(book, false));
    expect(result.links.length, 3);
    expect(result.people.last.info['birth'], '1981-03');
    expect(exportGed(book, true), isNot(contains('平')));
    expect(
        () => importGed(
            '0 HEAD\n0 @I@ INDI\n0 @F@ FAM\n1 HUSB @I@\n1 CHIL @I@\n0 TRLR'),
        throwsFormatException);
  });
  testWidgets('印刷尺寸与封面目录', (tester) async {
    await tester.runAsync(() async {
      final b = Book('测试')..people.add(Person('陈', 0));
      for (final vertical in [true, false]) {
        final bytes = await Publication(b).document(vertical, a3: vertical);
        expect(String.fromCharCodes(bytes.take(4)), '%PDF');
      }
    });
  });
}
