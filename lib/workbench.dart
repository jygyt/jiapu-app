part of 'main.dart';

extension Workbench on _HomeState {
  Future<void> task(Future<void> Function() action) async {
    try {
      await action();
    } on FormatException catch (e) {
      toast(e.message);
    } catch (e, st) {
      diagnostics.record('workbench.task', e, st);
      toast('操作未完成，请核对文件与可用空间');
    }
  }

  Future<void> publish() async {
    final b = book!;
    final mode = await options('导出中心', [
      '传统挂谱 PDF',
      '传统挂谱 PNG',
      '族谱长图 PNG',
      '世系册 PDF',
      '传统竖排 PDF',
      '成员表 Excel',
      '本谱备份 JSON',
    ]);
    if (mode == null) return;
    final isGuapu = mode.startsWith('传统挂谱');
    final backup = mode.endsWith('JSON');
    final format = backup
        ? 'json'
        : mode.endsWith('Excel')
            ? 'xlsx'
            : mode.endsWith('PDF')
                ? 'pdf'
                : 'png';
    String? paper;
    if (format == 'pdf' && !isGuapu) {
      paper = await options('印刷尺寸', ['A4', 'A3']);
      if (paper == null) return;
    }
    var data = b;
    String? branchScope;
    bool hide = true;
    bool showSpouses = false;
    if (!backup) {
      if (b.people.isEmpty) {
        toast('请先添加成员');
        return;
      }
      if (b.branches.isNotEmpty) {
        final branches = b.branches.toList();
        final scope =
            await options('导出范围', ['全部成员', for (final n in branches) '仅 $n']);
        if (scope == null) return;
        if (scope != '全部成员') {
          branchScope = scope.substring(2);
          data = cloneBook(b);
          final offset = b.offset;
          data.people.removeWhere((p) => p.info['branch'] != branchScope);
          if (data.people.isEmpty) {
            toast('该房支暂无成员');
            return;
          }
          data.meta['offset'] = '$offset';
          final ids = data.people.map((e) => e.id).toSet();
          data.links
              .removeWhere((e) => !ids.contains(e.$1) || !ids.contains(e.$2));
        }
      }
      if (isGuapu) {
        final spouseChoice =
            await options('图面配偶', ['不显示配偶（经典垂丝图）', '旁注配偶（小字竖排）']);
        if (spouseChoice == null) return;
        showSpouses = spouseChoice.startsWith('旁注');
        final privacy = await options('隐私与回导选项', [
          '包含个人资料（内嵌数据，亲友可导回编辑）',
          '隐藏在世及状态未知者资料（仅查看打印，不内嵌数据）',
        ]);
        if (privacy == null) return;
        hide = privacy.startsWith('隐藏');
      } else {
        final privacy = await options('隐私选项', ['隐藏在世及状态未知者资料', '包含个人资料']);
        if (privacy == null) return;
        hide = privacy.startsWith('隐藏');
      }
    }

    if (isGuapu) {
      final shareNote = hide
          ? '隐私版仅用于查看与打印，不内嵌可导入数据，以防泄露在世亲属信息。'
          : format == 'pdf'
              ? '文件内嵌完整族谱数据，微信可直接转发查看、打印，亲友保存后可导回 App 无损继续编辑。'
              : '文件内嵌完整族谱数据，亲友可导回 App 继续编辑。微信转发 PNG 时请选择「文件」或「原图」，避免普通图片压缩丢失数据。';
      if (!await confirm('将导出 ${data.people.length} 人的$mode。\n$shareNote')) {
        return;
      }

      Future<Uint8List> buildGuapuBytes({bool stripPhotos = false}) async {
        String? backupJson;
        if (!hide) {
          final payloadBook = prepareGuapuPayloadBook(
            data,
            branchScope: branchScope,
            stripPhotos: stripPhotos,
          );
          final singleLib = Library()..books.add(payloadBook);
          backupJson = widget.store == null
              ? singleLib.backup()
              : await widget.store!.exportBackup(singleLib);
        }
        final renderer = GuapuRenderer(
          data,
          options: GuapuOptions(hide: hide, showSpouses: showSpouses),
        );
        return format == 'pdf'
            ? renderer.renderPdf(backupJson: backupJson)
            : renderer.renderPng(backupJson: backupJson);
      }

      Uint8List? bytes;
      try {
        await working('正在生成传统挂谱', () async {
          bytes = await buildGuapuBytes();
        });
      } on GuapuPayloadTooLargeException {
        if (!mounted) return;
        final fallback = await confirm(
            '当前族谱包含较多照片，完整内嵌超出挂谱 64 MB 安全上限。\n'
            '是否改用「轻量可编辑模式」（保留全部文字、生卒、备注与亲属关系，不含照片与头像）导出？\n'
            '点击取消可改用「导出备份 / 加密备份」迁移完整相册。');
        if (!fallback) return;
        await working('正在生成轻量可编辑挂谱', () async {
          bytes = await buildGuapuBytes(stripPhotos: true);
        });
      }
      if (bytes == null) return;
      final path = await FilePicker.platform.saveFile(
          fileName:
              'jiapu-guapu-${DateTime.now().millisecondsSinceEpoch}.$format',
          bytes: bytes!);
      if (path != null) toast('已保存 $mode');
      return;
    }

    if (!await confirm(backup
        ? '导出本谱全部明文资料，含照片与回收站，请妥善保存。'
        : '将导出 ${data.people.length} 人。隐藏资料时长图不绘制非生亲连线。其他连线和传记仍可能包含个人信息。'))
      return;
    await working('正在生成文件', () async {
      final pub = Publication(data, hide: hide);
      final bytes = switch (format) {
        'json' => Uint8List.fromList(utf8.encode(widget.store == null
            ? (Library()..books.add(data)).backup()
            : await widget.store!
                .exportBackup(Library()..books.add(data)))),
        'xlsx' => pub.excel(),
        'png' => await pub.png(),
        _ => await pub.document(mode.startsWith('传统'), a3: paper == 'A3')
      };
      final path = await FilePicker.platform.saveFile(
          fileName: 'jiapu-${DateTime.now().millisecondsSinceEpoch}.$format',
          bytes: bytes);
      if (path != null) toast('已保存 $mode');
    });
  }

  Future<void> working(String title, Future<void> Function() run) async {
    final nav = Navigator.of(context);
    final route = DialogRoute<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => PopScope(
            canPop: false,
            child: AlertDialog(
                content: Row(children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 20),
              Expanded(child: Text(title))
            ]))));
    nav.push(route);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await run();
    } finally {
      if (route.isActive) nav.removeRoute(route);
    }
  }

  Future<void> showDiagnostics() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => const DiagnosticLogPage()),
    );
  }

  Future<void> showLog() async {
    final logs = await widget.store?.logs() ?? [];
    if (!mounted) return;
    await Navigator.push<void>(
        context,
        MaterialPageRoute(
            builder: (_) => Scaffold(
                appBar: AppBar(title: const Text('操作日志 · 最近 100 条')),
                body: logs.isEmpty
                    ? const Center(child: Text('暂无修改记录'))
                    : ListView(children: [
                        for (final row in logs)
                          ListTile(
                              title: Text(row['summary'] as String),
                              subtitle: Text(
                                  DateTime.fromMillisecondsSinceEpoch(
                                          row['stamp'] as int)
                                      .toString()
                                      .split('.')
                                      .first))
                      ]))));
  }

  Future<void> revisions() async {
    final store = widget.store;
    if (store == null) return;
    final stamps = await store.history();
    if (stamps.isEmpty) {
      toast('暂无历史版本，修改前会自动保留最近 8 次记录');
      return;
    }
    final names = [
      for (final (i, s) in stamps.indexed)
        '${i + 1} · ${DateTime.fromMicrosecondsSinceEpoch(s).toString().split(".").first}'
    ];
    final pick = await options('本机历史 · 选择修改前的版本', names);
    if (pick == null) return;
    final snap = await store.snapshot(
      stamps[names.indexOf(pick)],
      lazyMedia: true,
    );
    if (!await confirm(
        '快照读取成功。恢复时只会新增副本。\n${snap.preview()}\n\n当前资料\n${lib.preview()}'))
      return;
    final books = [
      for (final (i, b) in snap.books.indexed)
        '${i + 1} · ${b.title}（${b.people.length} 人）'
    ];
    if (books.isEmpty) return;
    final choice = await options('选择恢复为副本的族谱', books);
    if (choice == null) return;
    final b = snap.books[books.indexOf(choice)];
    b.title += '（恢复）';
    await appendBook(b);
  }

  Future<void> appendBook(Book b) async {
    await commit(() {
      index = lib.books.length;
      lib.books.add(b);
      selected = null;
      tab = 0;
    });
  }

  Future<void> merge() async {
    final target = book!;
    final source = await pickBackup(context);
    if (source == null) return;
    final names = [
      for (final (i, b) in source.books.indexed)
        '${i + 1} · ${b.title}（${b.people.length} 人）'
    ];
    if (names.isEmpty) throw const FormatException('备份中没有族谱');
    final choice = await options('选择来源族谱', names);
    if (choice == null) return;
    final other = source.books[names.indexOf(choice)];
    final mode = await options('对齐方式', ['按相同人物编号合并', '手动指定一位共同成员']);
    if (mode == null) return;
    Person? local, remote;
    if (mode.startsWith('手动')) {
      local = await choose('当前谱中的共同成员', target.people);
      if (local == null) return;
      remote = await choose('来源谱中对应的同一人', other.people);
      if (remote == null) return;
    } else {
      final remoteIds = {for (final p in other.people) p.id: p};
      local =
          target.people.where((p) => remoteIds.containsKey(p.id)).firstOrNull;
      remote = remoteIds[local?.id];
      if (local == null &&
          target.people.isNotEmpty &&
          !await confirm('没有相同人物编号，将按世代追加独立分支。重名者不会自动合并。')) return;
    }
    final plan = MergePlan(target, other, local: local, remote: remote);
    if (plan.blocked.isNotEmpty) {
      await confirm('暂不能合并，请先解决以下问题\n${plan.blocked.take(8).join("\n")}');
      return;
    }
    final selectedKeys = <String>{};
    if (!mounted) return;
    final accept = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
            builder: (c) => StatefulBuilder(
                builder: (c, update) => Scaffold(
                    appBar: AppBar(title: const Text('核对合并'), actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('预览'))
                    ]),
                    body:
                        ListView(padding: const EdgeInsets.all(16), children: [
                      Text(
                          '新增 ${plan.fresh.length} 人 · 匹配 ${plan.matches.length} 人 · ${plan.conflicts.length} 处差异',
                          style: ink),
                      const Text(
                          '仅合并人物、头像和亲属关系。保留本谱文化资料、房支配置和本人标记。空白字段自动补充，勾选下列字段才会改用来源值。原谱保留。'),
                      for (final x in plan.fresh)
                        ListTile(
                            leading: const Icon(Icons.person_add_alt),
                            title: Text(x.name),
                            subtitle: Text(
                                target.people.any((p) => p.name == x.name)
                                    ? '存在同名成员，请确认是否同一人'
                                    : '新增')),
                      for (final key in plan.conflicts)
                        Builder(builder: (_) {
                          final (id, k) = plan.conflictFields[key]!;
                          final a = plan.matches[id]!, b = plan.incoming[id]!;
                          return CheckboxListTile(
                              value: selectedKeys.contains(key),
                              title: Text('${a.name} · ${labels[k] ?? const {
                                    "name": "姓名",
                                    "note": "备注",
                                    "avatar": "头像",
                                    "gender": "性别",
                                    "state": "状态"
                                  }[k] ?? k}'),
                              subtitle: k == 'avatar'
                                  ? Row(children: [
                                      portrait(a.name, a.info[k]),
                                      const Icon(Icons.arrow_right),
                                      portrait(b.name, b.info[k])
                                    ])
                                  : Text(
                                      '本地：${MergePlan.value(a, k)}\n来源：${MergePlan.value(b, k)}'),
                              onChanged: (v) => update(() {
                                    if (v == true) {
                                      selectedKeys.add(key);
                                    } else {
                                      selectedKeys.remove(key);
                                    }
                                  }));
                        })
                    ])))));
    if (accept != true) return;
    final skipped = <String>[];
    final copy = plan.build(selectedKeys, skipped)..title += '（合并）';
    if (!await confirm(
        '合并副本共 ${copy.people.length} 人、${copy.links.length} 条关系。跳过 ${skipped.length} 条冲突关系。\n${skipped.take(6).join("\n")}\n确认新增副本？'))
      return;
    await appendBook(copy);
  }

  Future<Uint8List?> photoBytes(int limit) async {
    final result = await FilePicker.platform
        .pickFiles(type: FileType.image, withData: true);
    if (result == null) return null;
    final buffer =
        await ui.ImmutableBuffer.fromUint8List(result.files.single.bytes!);
    final desc = await ui.ImageDescriptor.encoded(buffer);
    final w = desc.width, h = desc.height;
    final codec = await desc.instantiateCodec(
        targetWidth: w >= h && w > limit ? limit : null,
        targetHeight: h > w && h > limit ? limit : null);
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    frame.image.dispose();
    codec.dispose();
    desc.dispose();
    buffer.dispose();
    return data?.buffer.asUint8List();
  }

  Future<void> scan() async {
    final bytes = await photoBytes(2500);
    if (bytes == null) return;
    String? text;
    await working('正在本机识别中文', () async {
      text = await const MethodChannel('jiapu/ocr')
          .invokeMethod<String>('recognize', bytes);
    });
    if ((text ?? '').trim().isEmpty) {
      toast('未识别出文字，请裁剪清晰的单页后重试');
      return;
    }
    final action = await options('核对识别结果', ['整理为成员名单', '保存为历史文献']);
    if (action == null) return;
    if (action.startsWith('整理')) {
      await batchPeople(scan: prepareScan(text!));
    } else {
      await culture('历史文献', seed: text);
    }
  }

  Future<void> culture(String kind, {String? seed, Person? owner}) async {
    final b = book!;
    final key = owner == null ? 'archive:$kind' : 'archive:$kind:${owner.id}';
    final items = records(b, key);
    final album = kind == '家族相册' || kind == '个人相册';
    if (kind == '大事记' || kind == '人生经历')
      items.sort((a, b) => (a['date'] ?? '').compareTo(b['date'] ?? ''));
    int? i;
    if (seed == null) {
      i = await Navigator.push<int>(
          context,
          MaterialPageRoute(
              builder: (c) => Scaffold(
                  appBar: AppBar(
                      title:
                          Text(owner == null ? kind : '${owner.name} · $kind'),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(c, -1),
                            child: const Text('新增'))
                      ]),
                  body: items.isEmpty
                      ? Center(child: Text('点击右上角新增$kind'))
                      : ListView.builder(
                          padding: const EdgeInsets.all(12),
                          itemCount: items.length,
                          itemBuilder: (_, j) {
                            final x = items[j];
                            return Card(
                                color: Colors.white,
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (x['image'] != null)
                                        Builder(builder: (imgCtx) {
                                          final provider = mediaImageProvider(
                                            x['image'],
                                            media: MediaScope.maybeOf(imgCtx),
                                          );
                                          if (provider == null) {
                                            return const SizedBox.shrink();
                                          }
                                          return InkWell(
                                              onTap: () => Navigator.push(
                                                  c,
                                                  MaterialPageRoute(
                                                      builder: (m) => Scaffold(
                                                          backgroundColor:
                                                              Colors.black,
                                                          appBar: AppBar(
                                                              title: Text(
                                                                  x['title']!)),
                                                          body: Center(
                                                              child: InteractiveViewer(
                                                                  maxScale: 6,
                                                                  child: Image(
                                                                      image:
                                                                          provider,
                                                                      errorBuilder: (_, __, ___) =>
                                                                          const Icon(
                                                                            Icons.broken_image_outlined,
                                                                            color: Colors.white54,
                                                                            size: 48,
                                                                          ))))))),
                                              child: Image(
                                                image: ResizeImage.resizeIfNeeded(
                                                    null, 500, provider),
                                                height: 200,
                                                fit: BoxFit.contain,
                                                errorBuilder: (_, __, ___) =>
                                                    const SizedBox(
                                                  height: 120,
                                                  child: Center(
                                                      child: Icon(Icons
                                                          .broken_image_outlined)),
                                                ),
                                              ));
                                        }),
                                      if ((x['location'] ?? '').isNotEmpty)
                                        ListTile(
                                            title: Text(x['location']!),
                                            trailing: Platform.isAndroid
                                                ? const Icon(Icons.map_outlined)
                                                : null,
                                            onTap: !Platform.isAndroid
                                                ? null
                                                : () async {
                                                    if (await confirm(
                                                            '将坐标 ${x["location"]} 传给手机地图应用？') &&
                                                        await device.invokeMethod<
                                                                    bool>(
                                                                'geo',
                                                                x[
                                                                    'location']) !=
                                                            true)
                                                      toast('未找到可用的地图应用');
                                                  }),
                                      ListTile(
                                          title: Text(x['title']!, style: ink),
                                          subtitle: Text([
                                            x['date'],
                                            x['source'],
                                            x['progress'],
                                            x['subjects']
                                          ]
                                              .whereType<String>()
                                              .where((v) => v.isNotEmpty)
                                              .join(' · ')),
                                          trailing:
                                              const Icon(Icons.edit_outlined),
                                          onTap: () => Navigator.pop(c, j)),
                                      Padding(
                                          padding: const EdgeInsets.all(16),
                                          child:
                                              SelectableText(x['text'] ?? ''))
                                    ]));
                          }))));
      if (i == null) return;
    }
    final j = i ?? -1;
    final init =
        j < 0 ? <String, String>{if (seed != null) 'text': seed} : items[j];
    if (j >= 0) {
      final op = await options(
          init['title']!, ['编辑', if (album || kind == '墓葬档案') '更换照片', '删除']);
      if (op == null) return;
      if (op == '删除') {
        if (await confirm('删除这条记录？')) {
          items.removeAt(j);
          await commit(() => b.meta[key] = jsonEncode(items));
        }
        return;
      }
      if (op == '更换照片') {
        final bytes = await photoBytes(1400);
        if (bytes == null) return;
        init['image'] = base64Encode(bytes);
      }
    }
    if (kind == '墓葬档案' && init['image'] == null && await confirm('要附上墓碑照片吗？')) {
      final bytes = await photoBytes(1400);
      if (bytes == null) return;
      init['image'] = base64Encode(bytes);
    }
    if (album && init['image'] == null) {
      final bytes = await photoBytes(1400);
      if (bytes == null) return;
      init['image'] = base64Encode(bytes);
    }
    final entry = await form(
        kind,
        {
          'title': '标题 *',
          'date': '日期或年代',
          'source': '出处、地点或人物',
          if (kind == '资料待考箱') 'progress': '核对进度或后续线索',
          if (album) 'subjects': '照片人物（按从左到右顺序）',
          if (kind == '墓葬档案') 'location': '纬度,经度（如 30.25,120.16）',
          'text': '正文及说明'
        },
        initial: init,
        multi: {'text'},
        validate: (v) =>
            validCoordinates(v['location'] ?? '') ? null : '请填写有效纬度和经度，用英文逗号分隔',
        help: seed == null ? null : '文字来自本机识别，请对照原件校正。');
    if (entry == null) return;
    if (j < 0) {
      items.add(entry);
    } else {
      items[j] = entry;
    }
    await commit(() => b.meta[key] = jsonEncode(items));
  }
}
