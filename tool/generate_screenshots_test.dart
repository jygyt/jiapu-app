import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/main.dart';
import 'package:jiapu/updater.dart';

UpdateBridge _screenshotBridge() {
  final prefs = <String, String>{
    'update.autoCheck': '0',
    'update.channel': 'stable',
  };
  return UpdateBridge(
    updater: AppUpdater(
      config: const UpdateConfig(
        baseUrl: 'http://222.30.195.143:8080',
        slug: 'jiapu',
        allowHttp: true,
      ),
      getPref: (k) async => prefs[k],
      setPref: (k, v) async {
        if (v == null) {
          prefs.remove(k);
        } else {
          prefs[k] = v;
        }
      },
    ),
    loadAppInfo: () async => const DeviceAppInfo(
      packageName: 'cn.jiapu.jiapu',
      versionName: '5.0.0',
      versionCode: 50,
      abis: ['arm64-v8a', 'armeabi-v7a'],
      cacheDir: '',
    ),
    canInstallPackages: () async => true,
    openInstallPermission: () async => true,
    installApk: (_) async => true,
  );
}

Future<void> _loadRealFonts() async {
  final deng = File(r'C:\Windows\Fonts\Deng.ttf');
  final dengBold = File(r'C:\Windows\Fonts\Dengb.ttf');
  final iconFile = File(
    r'C:\opt\flutter\bin\cache\artifacts\material_fonts\materialicons-regular.otf',
  );
  if (!deng.existsSync() || !iconFile.existsSync()) {
    throw StateError('Missing required fonts for screenshot generation');
  }
  final dengBytes = deng.readAsBytesSync();
  final dengBoldBytes = dengBold.existsSync() ? dengBold.readAsBytesSync() : null;
  for (final family in const ['Roboto', 'Segoe UI']) {
    final loader = FontLoader(family);
    loader.addFont(Future.value(ByteData.sublistView(dengBytes)));
    if (dengBoldBytes != null) {
      loader.addFont(Future.value(ByteData.sublistView(dengBoldBytes)));
    }
    await loader.load();
  }
  final serifLoader = FontLoader('serif');
  final kaiti = File(r'C:\Windows\Fonts\STKAITI.TTF');
  serifLoader.addFont(
    Future.value(
      ByteData.sublistView(
        kaiti.existsSync() ? kaiti.readAsBytesSync() : (dengBoldBytes ?? dengBytes),
      ),
    ),
  );
  await serifLoader.load();
  final iconLoader = FontLoader('MaterialIcons');
  iconLoader.addFont(Future.value(ByteData.sublistView(iconFile.readAsBytesSync())));
  await iconLoader.load();
}

Library _sampleLibrary() {
  final now = DateTime.now();
  final soon = now.add(const Duration(days: 5));
  final soonBirth =
      '1980-${soon.month.toString().padLeft(2, '0')}-${soon.day.toString().padLeft(2, '0')}';

  final b = Book('陈氏家谱')
    ..meta = {
      'offset': '11',
      'start': '11',
      'words': '启 明 宇 新 德 泽 长',
      'hall': '德星堂',
      'origin': '湖南长沙',
      'motto': '耕读传家，敦亲睦族',
      'edition': '第五次续修',
      'compiled': '2026年冬',
      'editors': '陈明、陈亮',
      'branch:大房': jsonEncode({
        'name': '大房',
        'founder': '陈启明',
        'region': '长沙望城',
        'description': '清末迁居望城，世代耕读'
      }),
      'branch:二房': jsonEncode({
        'name': '二房',
        'founder': '陈启文',
        'region': '湘潭',
        'description': '民国初年迁居湘潭经商'
      }),
      'archive:大事记': jsonEncode([
        {
          'title': '重修宗祠落成',
          'date': '2018-10-01',
          'source': '族谱卷三',
          'text': '全族合力翻修老屋宗祠，立碑纪事。'
        }
      ]),
    };

  final grandpa = b.add('陈启明', '十一世长房祖')
    ..info = {
      'gender': '男',
      'state': '已故',
      'branch': '大房',
      'word': '启',
      'birth': '1950-04-12',
      'lunarBirth': '1950-02-26',
      'death': '2020-09-18',
      'lunarDeath': '2020-08-02',
      'native': '湖南长沙',
      'bio': '早年从教三十余载，热心修谱。',
    };
  final grandma = b.add('王兰', '', grandpa, 0)
    ..info = {
      'gender': '女',
      'state': '在世',
      'branch': '大房',
      'birth': '1952-07-08',
      'lunarBirth': '1952-闰05-17',
      'native': '湖南湘潭',
    };

  final me = b.add('陈明', '现任族谱整理人', grandpa, 1)
    ..info = {
      'gender': '男',
      'state': '在世',
      'branch': '大房',
      'word': '明',
      'rank': '长子',
      'birth': soonBirth,
      'native': '湖南长沙',
      'home': '长沙岳麓区',
    };
  b.connect(grandma, me, 1);
  b.setSelf(me);

  final wife = b.add('李芳', '', me, 0)
    ..info = {
      'gender': '女',
      'state': '在世',
      'branch': '大房',
      'birth': '1982-05-16',
      'lunarBirth': '1982-04-23',
      'native': '湖南株洲',
    };

  final brother = b.add('陈亮', '', grandpa, 1)
    ..info = {
      'gender': '男',
      'state': '在世',
      'branch': '二房',
      'word': '明',
      'rank': '次子',
      'birth': '1983-11-03',
      'lunarBirth': '1983-09-29',
      'native': '湖南长沙',
    };
  b.connect(grandma, brother, 1);

  final son = b.add('陈宇', '', me, 1)
    ..info = {
      'gender': '男',
      'state': '在世',
      'branch': '大房',
      'word': '宇',
      'rank': '长子',
      'birth': '2008-06-18',
      'lunarBirth': '2008-05-15',
      'native': '湖南长沙',
    };
  b.connect(wife, son, 1);

  final daughter = b.add('陈欣', '', me, 1)
    ..info = {
      'gender': '女',
      'state': '在世',
      'branch': '大房',
      'word': '宇',
      'rank': '次女',
      'birth': '2012-03-25',
      'lunarBirth': '2012-03-04',
      'native': '湖南长沙',
    };
  b.connect(wife, daughter, 1);

  return Library()..books.add(b);
}

void main() {
  testWidgets('生成系统高清截图', (t) async {
    await _loadRealFonts();
    final outDir = Directory('assets/screenshots');
    outDir.createSync(recursive: true);

    t.view.physicalSize = const Size(780, 1688);
    t.view.devicePixelRatio = 2.0;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    final boundaryKey = GlobalKey();
    final lib = _sampleLibrary();

    Future<void> snap(String fileName) async {
      await t.pumpAndSettle();
      await t.runAsync(() async {
        final boundary = boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1.5);
        final byteData =
            await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        await File('${outDir.path}/$fileName')
            .writeAsBytes(byteData!.buffer.asUint8List(), flush: true);
      });
    }

    await t.pumpWidget(
      RepaintBoundary(
        key: boundaryKey,
        child: App(
          lib,
          (s) async {},
          updateBridge: _screenshotBridge(),
        ),
      ),
    );
    await t.pumpAndSettle();

    // 1. 首页总览
    await snap('01-home.png');

    // 2. 世系族谱图（全图居中展示三代）
    await t.tap(find.text('族谱').last);
    await t.pumpAndSettle();
    if (find.byTooltip('全图').evaluate().isNotEmpty) {
      await t.tap(find.byTooltip('全图'));
      await t.pumpAndSettle();
    }
    await snap('02-tree.png');

    // 3. 成员检索与列表
    await t.tap(find.text('成员').last);
    await t.pumpAndSettle();
    await snap('03-members.png');

    // 4. 人物编辑（阳历选择与自动写农历）
    await t.tap(find.text('陈明').first);
    await t.pumpAndSettle();
    final editBtn = find.text('编辑资料').last;
    await t.ensureVisible(editBtn);
    await t.pumpAndSettle();
    await t.tap(editBtn);
    await t.pumpAndSettle();

    final birthField = find.byKey(const ValueKey('birth'));
    await t.scrollUntilVisible(
      birthField,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    await t.enterText(birthField, '2023-03-22');
    await t.pumpAndSettle();
    final lunarField = find.byKey(const ValueKey('lunarBirth'));
    await t.ensureVisible(lunarField);
    await t.pumpAndSettle();
    await t.drag(find.byType(SingleChildScrollView).first, const Offset(0, 120));
    await t.pumpAndSettle();
    await snap('04-profile-birth.png');

    // Exit editor discarding edit
    await t.tap(find.byType(BackButton).last);
    await t.pumpAndSettle();
    if (find.text('放弃修改').evaluate().isNotEmpty) {
      await t.tap(find.text('放弃修改'));
      await t.pumpAndSettle();
    }
    // Close person detail page / bottom sheet if still open
    while (find.byType(BackButton).evaluate().isNotEmpty) {
      await t.tap(find.byType(BackButton).last);
      await t.pumpAndSettle();
    }
    if (find.byIcon(Icons.hub_outlined).evaluate().isEmpty) {
      await t.tapAt(const Offset(10, 10));
      await t.pumpAndSettle();
    }

    // 5. 亲属关系查询
    await t.tap(find.byIcon(Icons.hub_outlined).first);
    await t.pumpAndSettle();
    await snap('05-relations.png');
    await t.tap(find.byType(BackButton).last);
    await t.pumpAndSettle();

    // 6. 传承与纪念日
    await t.tap(find.text('传承').last);
    await t.pumpAndSettle();
    await snap('06-heritage.png');

    // 7. 更多工具与备份协作
    await t.tap(find.text('更多').last);
    await t.pumpAndSettle();
    await snap('07-tools.png');

    // 8. 更多页底部：应用更新与数据管理
    final updateTile = find.text('应用更新');
    await t.scrollUntilVisible(
      updateTile,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    await snap('08-update.png');
  });
}
