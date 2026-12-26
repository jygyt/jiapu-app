import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/calendar.dart';
import 'package:jiapu/dates.dart';
import 'package:jiapu/main.dart';
import 'package:jiapu/profile.dart';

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

  String fieldText(WidgetTester t, String key) => t
      .widget<EditableText>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(EditableText),
        ),
      )
      .controller
      .text;

  Future<Map<String, String>?> openEditor(
    WidgetTester t, {
    Person? person,
    Future<void> Function()? interact,
  }) async {
    Map<String, String>? result;
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: const [Locale('zh')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await Navigator.push<Map<String, String>>(
                context,
                MaterialPageRoute(
                  builder: (_) => ProfileEditor('编辑资料', person),
                ),
              );
            },
            child: const Text('打开'),
          ),
        ),
      ),
    );
    await t.tap(find.text('打开'));
    await t.pumpAndSettle();
    if (interact != null) {
      await interact();
    }
    return result;
  }

  test('公历转数字农历支持闰月并忽略不完整或超范围日期', () {
    expect(solarToLunar('2024-02-10'), '2024-01-01');
    expect(solarToLunar('2024年2月10日'), '2024-01-01');
    expect(solarToLunar('2023-03-22'), '2023-闰02-01');
    expect(lunarHint(solarToLunar('2023-03-22')!), '对应公历 2023-03-22');
    expect(solarToLunar('1956'), isNull);
    expect(solarToLunar('1956-08'), isNull);
    expect(solarToLunar('1900-12-31'), isNull);
    expect(solarToLunar('1900-02-29'), isNull);
    expect(solarToLunar(''), isNull);
  });

  testWidgets('选择阳历出生日期后自动写入数字农历并触发纪念日识别', (t) async {
    final p = Person('陈明', 0)
      ..info = {'state': '在世', 'birth': '2023-03-01'};
    final result = await openEditor(
      t,
      person: p,
      interact: () async {
        final picker = find.byKey(const ValueKey('birthPicker'));
        await t.ensureVisible(picker);
        await t.pumpAndSettle();
        await t.tap(picker);
        await t.pumpAndSettle();
        await t.tap(find.text('22'));
        await t.tap(find.text('确定'));
        await t.pumpAndSettle();
        expect(fieldText(t, 'birth'), '2023-03-22');
        expect(fieldText(t, 'lunarBirth'), '2023-闰02-01');
        expect(find.text('对应公历 2023-03-22'), findsOneWidget);
        await t.tap(find.text('保存'));
        await t.pumpAndSettle();
      },
    );
    expect(result?['birth'], '2023-03-22');
    expect(result?['lunarBirth'], '2023-闰02-01');

    final b = Book('谱');
    b.add('陈明', '')..info = {'state': '在世', ...result!};
    final list = events(b, DateTime(2023, 3, 20));
    expect(list.single.day, DateTime.utc(2023, 3, 22));
    expect(list.single.detail, contains('按农历'));
  });

  testWidgets('手填完整阳历同步农历，不完整日期与初始值不覆盖已有农历', (t) async {
    final p = Person('陈明', 0)
      ..info = {
        'state': '在世',
        'birth': '2024-02-10',
        'lunarBirth': '2024-01-01 寅时',
      };
    final result = await openEditor(
      t,
      person: p,
      interact: () async {
        expect(fieldText(t, 'lunarBirth'), '2024-01-01 寅时');
        final birthField = find.byKey(const ValueKey('birth'));
        await t.ensureVisible(birthField);
        await t.pumpAndSettle();
        await t.enterText(birthField, '1956-08');
        await t.pumpAndSettle();
        expect(fieldText(t, 'lunarBirth'), '2024-01-01 寅时');

        await t.enterText(birthField, '2024-02-10');
        await t.pumpAndSettle();
        expect(fieldText(t, 'lunarBirth'), '2024-01-01');

        final lunarField = find.byKey(const ValueKey('lunarBirth'));
        await t.ensureVisible(lunarField);
        await t.pumpAndSettle();
        await t.enterText(lunarField, '2024-01-01 辰时');
        await t.pumpAndSettle();

        await t.tap(find.text('保存'));
        await t.pumpAndSettle();
      },
    );
    expect(result?['birth'], '2024-02-10');
    expect(result?['lunarBirth'], '2024-01-01 辰时');
  });

  testWidgets('已故成员选择和填写阳历逝世日期自动写入农历逝世', (t) async {
    final p = Person('陈明', 0)
      ..info = {
        'state': '已故',
        'birth': '1950-01-01',
        'death': '2024-02-01',
      };
    final result = await openEditor(
      t,
      person: p,
      interact: () async {
        final picker = find.byKey(const ValueKey('deathPicker'));
        await t.ensureVisible(picker);
        await t.pumpAndSettle();
        await t.tap(picker);
        await t.pumpAndSettle();
        await t.tap(find.text('10'));
        await t.tap(find.text('确定'));
        await t.pumpAndSettle();
        expect(fieldText(t, 'death'), '2024-02-10');
        expect(fieldText(t, 'lunarDeath'), '2024-01-01');

        final deathField = find.byKey(const ValueKey('death'));
        await t.ensureVisible(deathField);
        await t.pumpAndSettle();
        await t.enterText(deathField, '2023-03-22');
        await t.pumpAndSettle();
        expect(fieldText(t, 'lunarDeath'), '2023-闰02-01');

        await t.tap(find.text('保存'));
        await t.pumpAndSettle();
      },
    );
    expect(result?['death'], '2023-03-22');
    expect(result?['lunarDeath'], '2023-闰02-01');
  });

  testWidgets('早于 1901 年的旧公历点击日期选择器安全打开', (t) async {
    final p = Person('先祖', 0)..info = {'birth': '1880-05-01'};
    await openEditor(
      t,
      person: p,
      interact: () async {
        final picker = find.byKey(const ValueKey('birthPicker'));
        await t.ensureVisible(picker);
        await t.pumpAndSettle();
        await t.tap(picker);
        await t.pumpAndSettle();
        expect(find.byType(DatePickerDialog), findsOneWidget);
        await t.tap(find.text('取消'));
        await t.pumpAndSettle();
      },
    );
    expect(t.takeException(), isNull);
  });
}
