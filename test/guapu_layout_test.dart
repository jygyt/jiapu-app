import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/guapu.dart';

void main() {
  test('页眉提取源流回退、字辈诗自动分行与姓氏前缀推断', () {
    final b = Book('劉氏族譜')
      ..meta = {
        'offset': '3',
        'start': '1',
        'words': '嗣祥成庆永镇泽林焕培宽厚传家远惟德昭世昌',
        'archive:族谱序言': jsonEncode([
          {'title': '序言', 'text': '明永乐二年迁徙而来，定居观津村。'}
        ]),
      };
    final r = b.add('刘成礼', '');
    b.add('刘庆范', '', r, 1);
    b.add('刘庆元', '', r, 1);

    final layout = GuapuLayout(b);
    expect(layout.header.title, '劉氏族譜');
    expect(layout.header.origins, '明永乐二年迁徙而来，定居观津村。');
    expect(layout.header.poemHeading, '刘氏字辈：');
    expect(layout.header.poemLines, [
      '嗣祥成庆永  镇泽林焕培',
      '宽厚传家远  惟德昭世昌',
    ]);

    // Explicit origins overrides archive preface, explicit newlines preserved.
    b.meta['origins'] = '直填宗族源流正文';
    b.meta['words'] = '甲乙丙丁 戊己庚辛\n壬癸子丑';
    final layout2 = GuapuLayout(b);
    expect(layout2.header.origins, '直填宗族源流正文');
    expect(layout2.header.poemLines, ['甲乙丙丁 戊己庚辛', '壬癸子丑']);
  });

  test('竖排备注格式化自动转竖排括号并按上限截断', () {
    expect(formatVerticalNote('北京定居 后代不详'), '︵北京定居 后代不详︶');
    expect(formatVerticalNote('（北京定居 后代不详）'), '︵北京定居 后代不详︶');
    expect(formatVerticalNote('迁居（河北）'), '︵迁居︵河北︶︶');
    final longNote = '一二三四五六七八九十' * 5; // 50 chars
    final formatted = formatVerticalNote(longNote, maxChars: 36);
    expect(formatted.startsWith('︵'), true);
    expect(formatted.endsWith('…︶'), true);
    expect(formatted.length, 36 + 3); // ︵ + 36 + … + ︶
  });

  test('配偶去重、旁注开关与双方各有家长时的共同子女唯一挂载', () {
    final b = Book('谱');
    final founder = b.add('刘成礼', '')..info = {'gender': '男'};
    final founderWife = b.add('王氏', '', founder, 0)..info = {'gender': '女'};
    final son = b.add('刘庆元', '', founder, 1)..info = {'gender': '男'};
    b.connect(founderWife, son, 1);
    final sonWife = b.add('李氏', '', son, 0)..info = {'gender': '女'};
    final grand = b.add('刘永汉', '', son, 1)..info = {'gender': '男'};
    b.connect(sonWife, grand, 1);

    final noSpouse = GuapuLayout(b, options: const GuapuOptions(showSpouses: false));
    expect(noSpouse.roots.length, 1);
    expect(noSpouse.roots.single.person.id, founder.id);
    expect(noSpouse.allNodes.length, 3);
    expect(noSpouse.roots.single.spouseLabels, isEmpty);

    final withSpouse = GuapuLayout(b, options: const GuapuOptions(showSpouses: true));
    expect(withSpouse.allNodes.length, 3);
    expect(withSpouse.roots.single.spouseLabels, ['配王氏']);
    final sonNode = withSpouse.allNodes.firstWhere((n) => n.person.id == son.id);
    expect(sonNode.spouseLabels, ['配李氏']);
    expect(sonNode.slotWidth, greaterThan(noSpouse.allNodes.firstWhere((n) => n.person.id == son.id).slotWidth));

    // Both spouses have parents inside the same book and share a child: child appears once.
    final b2 = Book('联姻谱');
    final pA = b2.add('刘父', '')..info = {'gender': '男'};
    final pB = b2.add('王父', '')..info = {'gender': '男'};
    final husband = b2.add('刘甲', '', pA, 1)..info = {'gender': '男'};
    final wife = b2.add('王乙', '', pB, 1)..info = {'gender': '女'};
    b2.connect(husband, wife, 0);
    final sharedChild = b2.add('刘丙', '', husband, 1)..info = {'gender': '男'};
    b2.connect(wife, sharedChild, 1);

    final l2 = GuapuLayout(b2);
    expect(l2.allNodes.where((n) => n.person.id == husband.id).length, 1);
    expect(l2.allNodes.where((n) => n.person.id == wife.id).length, 1);
    expect(l2.allNodes.where((n) => n.person.id == sharedChild.id).length, 1);
  });

  test('2字名对齐3字名高度、长幼排序、右侧字辈标与叶/非叶备注行距', () {
    final b = Book('谱')
      ..meta = {'offset': '1', 'start': '1', 'words': '甲乙丙'};
    final r = b.add('刘甲', '');
    final c2 = b.add('刘乙二', '非叶备注', r, 1)..info = {'order': '2'};
    b.add('刘磊', '', r, 1)..info = {'order': '1'};
    b.add('欧阳修远', '北京定居 后代不详', r, 1)..info = {'order': '3'};
    b.add('刘丙', '', c2, 1);

    final layout = GuapuLayout(b);
    final row1Nodes = layout.allNodes.where((n) => n.row == 1).toList();
    expect(row1Nodes.map((n) => n.person.name).toList(), ['刘磊', '刘乙二', '欧阳修远']);

    final n2Char = row1Nodes[0]; // 刘磊
    final n3Char = row1Nodes[1]; // 刘乙二
    final n4Char = row1Nodes[2]; // 欧阳修远
    expect(n2Char.nameHeight, n3Char.nameHeight);
    expect(n4Char.nameHeight, greaterThan(n3Char.nameHeight));

    // Non-leaf note on 刘乙二 pushes row 1 bottom below 刘乙二's note bottom so crossbar won't overlap.
    final row1 = layout.rows[1];
    final row2 = layout.rows[2];
    expect(row1.bottom, greaterThanOrEqualTo(n3Char.bottom));
    expect(row2.top, greaterThan(n3Char.bottom));

    // Leaf note on 欧阳修远 extends downward without inflating row1.bottom to its full leaf bottom.
    expect(n4Char.bottom, greaterThan(row1.bottom));
    expect(layout.size.height, greaterThan(n4Char.bottom));

    expect(layout.rows.map((r) => r.label).toList(), ['(甲)', '(乙)', '(丙)']);
  });

  test('宽图单始祖穿插页眉无重叠，多始祖与单人退化树安全布局', () {
    // Wide single-root tree with origins & poem.
    final wide = Book('劉氏族譜')
      ..meta = {
        'offset': '3',
        'start': '1',
        'words': '嗣祥成庆永 镇泽林焕培\n宽厚传家远 惟德昭世昌',
        'origins': '刘氏宗族于明成帝永乐二年由山西洪洞县迁徙而来，数代分支至六大院分家，按字辈至我成字一代。',
      };
    final root = wide.add('刘成礼', '');
    for (int i = 0; i < 6; i++) {
      final child = wide.add('刘庆$i', '', root, 1);
      for (int j = 0; j < 4; j++) {
        wide.add('刘永$i$j', '', child, 1);
      }
    }
    final wideLayout = GuapuLayout(wide);
    final rootNode = wideLayout.roots.single;
    expect(wideLayout.header.originsRect, isNotNull);
    expect(wideLayout.header.poemRect, isNotNull);
    // Horizontal clearance between root and flanking header blocks.
    expect(
      wideLayout.header.originsRect!.right,
      lessThan(rootNode.x - rootNode.slotWidth / 2),
    );
    expect(
      rootNode.x + rootNode.slotWidth / 2,
      lessThan(wideLayout.header.poemRect!.left),
    );
    // Row 1 sits cleanly below headerBottom.
    expect(wideLayout.rows[1].top, greaterThan(wideLayout.header.headerBottom));

    // Multi-root tree drops row 0 cleanly below headerBottom.
    final multi = Book('双祖谱')
      ..meta = {'origins': '源流介绍一段文字', 'words': '甲乙丙丁'};
    multi.add('甲祖', '');
    multi.add('乙祖', '');
    final multiLayout = GuapuLayout(multi);
    expect(multiLayout.rows.first.top, greaterThanOrEqualTo(multiLayout.header.headerBottom));

    // Degenerate 1-person book without origins or words.
    final single = Book('单人谱');
    single.add('张三', '');
    final singleLayout = GuapuLayout(single);
    expect(singleLayout.allNodes.length, 1);
    expect(singleLayout.size.width, greaterThan(200));
    expect(singleLayout.size.height, greaterThan(150));
    expect(singleLayout.rows.single.label, '(第1世)');
  });

  test('隐私模式脱敏在世成员姓名并隐藏个人备注与配偶', () {
    final b = Book('谱');
    final dead = b.add('刘成礼', '始祖备注')..info = {'state': '已故'};
    final living = b.add('刘庆元', '现居北京', dead, 1)..info = {'state': '在世'};
    b.add('王氏', '', living, 0)..info = {'state': '在世'};

    final layout = GuapuLayout(
      b,
      options: const GuapuOptions(hide: true, showSpouses: true, showNotes: true),
    );
    final deadNode = layout.allNodes.firstWhere((n) => n.person.id == dead.id);
    final livingNode = layout.allNodes.firstWhere((n) => n.person.id == living.id);

    expect(deadNode.displayName, '刘成礼');
    expect(deadNode.displayNote, isNotEmpty);
    expect(livingNode.displayName, '隐私成员');
    expect(livingNode.displayNote, isEmpty);
    expect(livingNode.spouseLabels, isEmpty);
  });

  test('窄图单房支多段源流与20字字辈诗不发生行重叠或溢出页眉', () {
    final narrow = Book('劉氏族譜')
      ..meta = {
        'offset': '3',
        'start': '1',
        'words': '嗣祥成庆永 镇泽林焕培\n宽厚传家远 惟德昭世昌',
        'origins': '第一段：明永乐二年由山西洪洞县迁徙而来。\n第二段：历经明清数代，子孙繁衍甚盛，分支观津村。',
      };
    final r = narrow.add('刘庆范', '');
    narrow.add('刘永贵', '', r, 1);

    final layout = GuapuLayout(narrow);
    expect(layout.header.originsRect, isNotNull);
    expect(layout.header.poemRect, isNotNull);
    // Poem lines must not overlap each other and must fit inside poemRect.
    expect(layout.header.poemLineTops.length, 2);
    expect(
      layout.header.poemLineTops[1] - layout.header.poemLineTops[0],
      greaterThanOrEqualTo(layout.header.poemLineHeights[0]),
    );
    expect(
      layout.header.poemLineTops.last + layout.header.poemLineHeights.last,
      lessThanOrEqualTo(layout.header.poemRect!.bottom + 0.5),
    );
    // Origins and poem must not overlap horizontally if side-by-side, or vertically if stacked.
    final o = layout.header.originsRect!;
    final p = layout.header.poemRect!;
    final separatedHoriz = o.right <= p.left || p.right <= o.left;
    final separatedVert = o.bottom <= p.top || p.bottom <= o.top;
    expect(separatedHoriz || separatedVert, true);
    expect(layout.rows.first.top, greaterThanOrEqualTo(layout.header.headerBottom));
  });

  test('多配偶（3位）旁注时槽位与左邻兄弟保持安全间距无左溢', () {
    final b = Book('多配偶谱');
    final root = b.add('刘祖', '')..info = {'gender': '男'};
    final leftSib = b.add('刘大', '', root, 1)..info = {'gender': '男', 'order': '1'};
    final hub = b.add('刘二', '', root, 1)..info = {'gender': '男', 'order': '2'};
    b.add('王氏', '', hub, 0)..info = {'gender': '女'};
    b.add('李氏', '', hub, 0)..info = {'gender': '女'};
    b.add('张氏', '', hub, 0)..info = {'gender': '女'};

    final layout = GuapuLayout(b, options: const GuapuOptions(showSpouses: true));
    final leftNode = layout.allNodes.firstWhere((n) => n.person.id == leftSib.id);
    final hubNode = layout.allNodes.firstWhere((n) => n.person.id == hub.id);
    expect(hubNode.spouseLabels.length, 3);

    // Leftmost spouse glyph center is hubNode.x - 19 - 2 * spouseColWidth, minus half char (~7).
    final leftmostSpouseEdge =
        hubNode.x - 19.0 - 2 * GuapuLayout.spouseColWidth - GuapuLayout.spouseFontSize / 2;
    final leftSibRightEdge = leftNode.x + GuapuLayout.nameFontSize / 2;
    expect(leftmostSpouseEdge, greaterThan(leftSibRightEdge + 4.0));
    expect(leftmostSpouseEdge, greaterThanOrEqualTo(hubNode.x - hubNode.slotWidth / 2));
  });
}
