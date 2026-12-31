import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/guapu.dart';
import 'package:jiapu/guapu_codec.dart';
import 'package:jiapu/records.dart';

Future<void> _loadTraditionalChineseFont() async {
  final candidates = [
    r'C:\Windows\Fonts\STKAITI.TTF',
    r'C:\Windows\Fonts\simkai.ttf',
    r'C:\Windows\Fonts\STSONG.TTF',
    r'C:\Windows\Fonts\Deng.ttf',
  ];
  File? picked;
  for (final path in candidates) {
    final f = File(path);
    if (f.existsSync()) {
      picked = f;
      break;
    }
  }
  if (picked == null) return;
  final bytes = picked.readAsBytesSync();
  for (final family in const ['serif', 'Roboto', 'Segoe UI']) {
    final loader = FontLoader(family);
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }
}

Book buildLiushiZupuBook() {
  final book = Book('劉氏族譜')
    ..meta = {
      'offset': '3',
      'start': '1',
      'words': '嗣祥成庆永 镇泽林焕培\n宽厚传家远 惟德昭世昌',
      'origins':
          '刘氏宗族于明成帝永乐二年由山西洪洞县迁徙而来，刘公讳发祥携三子来到观津村定居，历经明清数代，子孙繁衍甚盛，数代分支至六大院分家，按字辈至我成字一代。',
    };

  var seq = 0;
  Person addNode(
    String name, {
    Person? parent,
    String note = '',
  }) {
    seq++;
    final p = parent == null
        ? book.add(name, note)
        : book.add(name, note, parent, 1);
    p.info['order'] = '$seq';
    final word = book.wordFor(p.level);
    if (word.isNotEmpty) {
      p.info['word'] = word;
    }
    return p;
  }

  // 第3世 (成)
  final root = addNode('刘成礼');

  // 1. 刘庆范支
  final qingFan = addNode('刘庆范', parent: root);
  final yongGui = addNode('刘永贵', parent: qingFan);
  final baoXing = addNode('刘宝行', parent: yongGui);
  final bingKun = addNode('刘丙坤', parent: baoXing);
  final guoQiang = addNode('刘国强', parent: bingKun);
  addNode('刘懿锋', parent: guoQiang);

  // 2. 刘庆元支
  final qingYuan = addNode('刘庆元', parent: root);

  // 2a. 刘永汉支
  final yongHan = addNode('刘永汉', parent: qingYuan);
  final zhenYing = addNode('刘振迎', parent: yongHan);
  addNode('刘全合', parent: zhenYing);
  addNode('刘新合', parent: zhenYing);

  final zhenZhong = addNode('刘振忠', parent: yongHan);
  final dongHe = addNode('刘冬合', parent: zhenZhong);
  addNode('刘文通', parent: dongHe);
  final yiHe = addNode('刘义合', parent: zhenZhong);
  final shengTong = addNode('刘胜通', parent: yiHe);
  addNode('刘名喆', parent: shengTong);
  addNode('刘胜亮', parent: yiHe);

  final zhenChang = addNode('刘振昌', parent: yongHan);
  final chunHe = addNode('刘春合', parent: zhenChang);
  addNode('刘建安', parent: chunHe);
  addNode('刘笑安', parent: chunHe);
  final shuangHe = addNode('刘双合', parent: zhenChang);
  final jiaAn = addNode('刘家安', parent: shuangHe);
  addNode('刘恒邑', parent: jiaAn);

  final zhenShu = addNode('刘振书', parent: yongHan);
  final zhiHe = addNode('刘志合', parent: zhenShu);
  addNode('刘方晓', parent: zhiHe);
  final junHe = addNode('刘俊合', parent: zhenShu);
  final fangHui = addNode('刘方辉', parent: junHe);
  addNode('刘思源', parent: fangHui);
  addNode('刘方亮', parent: junHe);

  // 2b. 刘永淮支
  final yongHuai = addNode('刘永淮', parent: qingYuan);
  final baoZhi = addNode('刘宝植', parent: yongHuai);
  final zeKui = addNode('刘泽奎', parent: baoZhi);
  addNode('刘恩呈', parent: zeKui);
  final zeJun = addNode('刘泽俊', parent: baoZhi);
  final qiuCheng = addNode('刘秋呈', parent: zeJun);
  addNode('刘乐攸', parent: qiuCheng);

  final baoZhen1 = addNode('刘宝桢', parent: yongHuai);
  final zeLu = addNode('刘泽禄', parent: baoZhen1);
  final linLong = addNode('刘林龙', parent: zeLu);
  addNode('刘兆轩', parent: linLong);
  final linLin = addNode('刘林林', parent: zeLu);
  addNode('刘兆远', parent: linLin);

  final baoShu = addNode('刘宝树', parent: yongHuai);
  final zeZhou = addNode('刘泽周', parent: baoShu);
  final linBao = addNode('刘林豹', parent: zeZhou);
  addNode('刘佳佑', parent: linBao);
  addNode('刘佳航', parent: linBao);
  final zeLiang = addNode('刘泽良', parent: baoShu);
  addNode('刘宇杰', parent: zeLiang);
  final zeWen = addNode('刘泽温', parent: baoShu);
  final linHu = addNode('刘林虎', parent: zeWen);
  addNode('刘函铄', parent: linHu);

  // 2c. 刘永海支
  final yongHai = addNode('刘永海', parent: qingYuan);
  final baoLin = addNode('刘宝林', parent: yongHai);
  final bingJun = addNode('刘丙军', parent: baoLin);
  addNode('刘站辉', parent: bingJun);
  final bingShen = addNode('刘丙申', parent: baoLin);
  final genWang = addNode('刘根旺', parent: bingShen);
  addNode('刘元真', parent: genWang);

  // 3. 刘庆永支
  final qingYong = addNode('刘庆永', parent: root);
  final dongZhi = addNode('刘冬志', parent: qingYong);
  addNode('刘宝青', parent: dongZhi);
  final baoZhen2 = addNode('刘宝珍', parent: dongZhi);
  final zeXin = addNode('刘泽信', parent: baoZhen2);
  final linSheng = addNode('刘林胜', parent: zeXin);
  addNode('刘富城', parent: linSheng);
  addNode('刘林雪', parent: zeXin);
  final bingXin = addNode('刘丙新', parent: baoZhen2);
  final linXu = addNode('刘林旭', parent: bingXin);
  final shiXiang = addNode('刘世祥', parent: linXu);
  addNode('刘安烁', parent: shiXiang);

  // 4. 刘庆湃支
  final qingPai = addNode('刘庆湃', parent: root);
  addNode('刘永华', parent: qingPai);

  // 5. 刘庆康支
  final qingKang = addNode('刘庆康', parent: root);
  final yongZhi = addNode('刘永智', parent: qingKang);
  final baoLan = addNode('刘宝兰', parent: yongZhi);
  final bingSheng = addNode('刘丙生', parent: baoLan);
  final yuanYuan = addNode('刘元元', parent: bingSheng);
  addNode('刘已涵', parent: yuanYuan);
  final dongDong = addNode('刘东东', parent: bingSheng);
  addNode('刘峪渲', parent: dongDong);

  final bingQuan = addNode('刘丙全', parent: baoLan);
  addNode('刘林平', parent: bingQuan);
  addNode('刘林建', parent: bingQuan);

  final bingPu = addNode('刘丙普', parent: baoLan);
  final lei = addNode('刘磊', parent: bingPu);
  addNode('刘森', parent: lei);
  addNode('刘淼', parent: lei);

  final bingChen = addNode('刘丙辰', parent: baoLan);
  final linQiang = addNode('刘林强', parent: bingChen);
  addNode('刘瑞', parent: linQiang);
  final linYi = addNode('刘林义', parent: bingChen);
  addNode('刘季凯', parent: linYi);
  final jiBin = addNode('刘季彬', parent: linYi);
  addNode('刘沐恒', parent: jiBin);

  addNode('刘永江', parent: qingKang);
  addNode('刘茂林', parent: qingKang);
  final tongShan = addNode('刘桐山', parent: qingKang);
  final baoYing = addNode('刘宝迎', parent: tongShan);
  addNode('刘丙旭', parent: baoYing, note: '北京定居 后代不详');

  return book;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('生成并校验「劉氏族譜」104 人挂谱 PNG、PDF 与 JSON 可导入文件', () async {
    await _loadTraditionalChineseFont();

    final book = buildLiushiZupuBook();
    expect(book.people.length, 104);
    expect(book.links.length, 103);

    final sanitized = prepareGuapuPayloadBook(book);
    final backupJson = (Library()..books.add(sanitized)).backup();
    final renderer = GuapuRenderer(
      book,
      options: const GuapuOptions(hide: false, showSpouses: false),
    );

    final pngBytes = await renderer.renderPng(backupJson: backupJson);
    final pdfBytes = await renderer.renderPdf(backupJson: backupJson);

    final samplesDir = Directory('samples')..createSync(recursive: true);
    File('${samplesDir.path}/liushi-zupu.json')
        .writeAsStringSync(backupJson, encoding: utf8);
    File('${samplesDir.path}/liushi-zupu-guapu.png').writeAsBytesSync(pngBytes);
    File('${samplesDir.path}/liushi-zupu-guapu.pdf').writeAsBytesSync(pdfBytes);

    // Verify lossless round-trip across JSON, PNG, and PDF.
    final fromJson = Library.parse(backupJson).books.single;
    final fromPng = GuapuCodec.decode(pngBytes).library.books.single;
    final fromPdf = GuapuCodec.decode(pdfBytes).library.books.single;

    for (final restored in [fromJson, fromPng, fromPdf]) {
      expect(restored.title, '劉氏族譜');
      expect(restored.people.length, 104);
      expect(restored.links.length, 103);
      expect(restored.offset, 3);
      expect(restored.meta['start'], '1');
      expect(restored.meta['origins'], book.meta['origins']);
      expect(restored.meta['words'], book.meta['words']);
      expect(
        restored.people.firstWhere((p) => p.name == '刘丙旭').note,
        '北京定居 后代不详',
      );
      final structuralIssues = issues(restored)
          .where((e) => !e.$2.contains('出生日期待补充'))
          .toList();
      expect(structuralIssues, isEmpty);
    }
  });
}
