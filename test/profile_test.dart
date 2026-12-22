import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/dates.dart';
import 'package:jiapu/main.dart';
import 'package:flutter/material.dart';

void main() {
  test('长记录分段保留生僻字', () {
    final s = '甲' * 131071 + '𠮷' + '乙' * 150000;
    final parts = <String>[];
    for (int i = 0; i < s.length;) {
      final j = chunkEnd(s, i);
      parts.add(s.substring(i, j));
      i = j;
    }
    expect(parts.first.length, 131071);
    expect(parts.join(), s);
  });
  test('公历校验与年龄', () {
    expect(checkDates({'birth': '1900-02-29'}), isNotNull);
    expect(checkDates({'birth': '2000年2月29日'}), isNull);
    expect(checkDates({'birth': '1956-08', 'death': '1956-07'}), isNotNull);
    expect(
      age({'birth': '1956-08', 'state': '已故', 'death': '2010'}, DateTime.now()),
      '享年约54岁',
    );
    expect(
      age({'birth': '1956-08-16', 'state': '在世'}, DateTime(2020, 8, 15)),
      '现年63岁',
    );
  });
  testWidgets('旧档案编辑后保留备注和独立资料', (t) async {
    final lib = Library.parse(
      '{"version":1,"books":[{"title":"家谱","people":[{"id":"a","name":"陈明","level":0,"note":"原文"}],"links":[]}]}',
    );
    String saved = '';
    await t.pumpWidget(
      App(lib, (s) async {
        saved = s;
      }),
    );
    await t.pumpAndSettle();
    Future<void> tap(String s) async {
      final x = find.text(s).last;
      await t.ensureVisible(x);
      await t.pumpAndSettle();
      await t.tap(x);
      await t.pumpAndSettle();
    }

    await tap('族谱');
    await tap('陈明');
    await tap('编辑资料');
    await tap('已故');
    for (final e in {
      'birth': '1921',
      'death': '2000-08',
      'bio': '教书',
      'native': '长沙',
    }.entries) {
      final x = find.byKey(ValueKey(e.key));
      await t.ensureVisible(x);
      await t.pumpAndSettle();
      await t.enterText(x, e.value);
      await t.pumpAndSettle();
    }
    await tap('保存');
    final p = Library.parse(saved).books.single.people.single;
    expect(p.note, '原文');
    expect(p.info['bio'], '教书');
    expect(p.info['native'], '长沙');
    expect(p.info['death'], '2000-08');
  });
}
