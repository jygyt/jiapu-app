part of 'main.dart';

extension ToolsPage on _HomeState {
  Widget panel(String title, List<Widget> children) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Material(
          borderRadius: BorderRadius.circular(18),
          color: Colors.white,
          clipBehavior: Clip.antiAlias,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(title, style: ink)),
            for (final x in children)
              if (x is Text)
                Padding(padding: const EdgeInsets.all(16), child: x)
              else
                x,
            const SizedBox(height: 6)
          ])));
  Widget heritage(Book b) =>
      ListView(padding: const EdgeInsets.all(16), children: [
        panel('家族文化', [
          if (Platform.isAndroid)
            ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: const Text('纪念日通知'),
                onTap: () => task(notifications)),
          ListTile(
              leading: const Icon(Icons.event_outlined),
              title: const Text('近期纪念日'),
              subtitle: const Text('生日、忌日与年龄分布'),
              onTap: () => task(() => calendarPage(false))),
          ListTile(
              leading: const Icon(Icons.timeline),
              title: const Text('家族时间轴'),
              onTap: () => task(() => calendarPage(true))),
          for (final kind in [
            '大事记',
            '家族相册',
            '宗祠',
            '历史文献',
            '族谱序言',
            '迁徙记',
            '墓葬档案',
            '祭祖记录',
            '资料待考箱'
          ])
            ListTile(
                leading: Icon(kind == '家族相册'
                    ? Icons.photo_library_outlined
                    : Icons.auto_stories_outlined),
                title: Text(kind),
                onTap: () => task(() => culture(kind))),
          if (b.people.isNotEmpty)
            ListTile(
                leading: const Icon(Icons.chrome_reader_mode_outlined),
                title: const Text('只读浏览'),
                subtitle: const Text('查看谱图和人物，返回后可编辑'),
                onTap: readBook),
          SwitchListTile(
              title: const Text('大字模式'),
              value: b.meta['large'] == '1',
              onChanged: (v) => commit(() {
                    b.meta['large'] = v ? '1' : '0';
                  })),
        ]),
      ]);
  Widget toolsPage(Book b) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ListTile(
            leading: const Icon(Icons.hub_outlined),
            title: const Text('亲属关系'),
            subtitle: const Text('两人称谓、共同祖先与直系亲属'),
            onTap: () => relations(),
          ),
          panel('修谱工具', [
            ListTile(
                leading: const Icon(Icons.groups_outlined),
                title: const Text('家庭与批量录入'),
                onTap: () => batchPeople()),
            ListTile(
                leading: const Icon(Icons.account_tree_outlined),
                title: const Text('房支管理'),
                onTap: branches),
            ListTile(
                leading: const Icon(Icons.fact_check_outlined),
                title: const Text('族谱检查'),
                onTap: audit),
            ListTile(
                leading: const Icon(Icons.document_scanner_outlined),
                title: const Text('老谱识别'),
                subtitle: const Text('离线识别中文图片，核对后再录入'),
                onTap: () => task(scan)),
            if (b.people.isNotEmpty)
              ListTile(
                  leading: const Icon(Icons.family_restroom),
                  title: const Text('分支与近亲图'),
                  subtitle: const Text('祖先、后代、夫妻与子女、同房支'),
                  onTap: closeFamily),
            ListTile(
                leading: const Icon(Icons.person_search),
                title: const Text('同谱人物去重'),
                onTap: () => task(duplicates)),
            ListTile(
                leading: const Icon(Icons.link),
                title: const Text('待处理关系'),
                onTap: () => task(pending)),
          ]),
          panel('备份与协作', [
            if (Platform.isAndroid)
              ListTile(
                  leading: const Icon(Icons.phonelink_lock),
                  title: const Text('应用锁'),
                  subtitle: const Text('手机锁屏验证与截屏保护'),
                  onTap: () => task(security)),
            ListTile(
                leading: const Icon(Icons.swap_horiz),
                title: const Text('GEDCOM 交换'),
                subtitle: const Text('导入副本或导出 .ged 文件'),
                onTap: () => task(ged)),
            ListTile(
                leading: const Icon(Icons.verified_user_outlined),
                title: const Text('检查备份文件'),
                subtitle: const Text('仅读取，不导入'),
                onTap: () => task(() async {
                      final source = await pickBackup(context);
                      if (source != null && mounted)
                        await showDialog<void>(
                            context: context,
                            builder: (c) => AlertDialog(
                                    title: const Text('备份可读取'),
                                    scrollable: true,
                                    content: Text(
                                        '${source.preview()}\n\n旧版普通备份仅检查结构。'),
                                    actions: [
                                      TextButton(
                                          onPressed: () => Navigator.pop(c),
                                          child: const Text('关闭'))
                                    ]));
                    })),
            ListTile(
                leading: const Icon(Icons.receipt_long),
                title: const Text('操作日志'),
                onTap: () => task(showLog)),
            ListTile(
                leading: const Icon(Icons.bug_report_outlined),
                title: const Text('运行诊断日志'),
                subtitle: const Text('查看或导出本机异常记录，不含族谱正文'),
                onTap: () => task(showDiagnostics)),
            ListTile(
                leading: const Icon(Icons.lock_outline),
                title: const Text('加密备份'),
                subtitle: const Text('使用「导入备份」打开 .jiapu 文件'),
                onTap: () => task(encrypted)),
            ListTile(
                leading: const Icon(Icons.account_tree),
                title: const Text('传统挂谱导入'),
                subtitle: const Text('从本应用导出的挂谱 PNG / PDF 还原族谱'),
                onTap: () => task(guapuImport)),
            ListTile(
                leading: const Icon(Icons.table_chart_outlined),
                title: const Text('Excel 导入'),
                onTap: () => task(excelImport)),
            ListTile(
                leading: const Icon(Icons.merge),
                title: const Text('合并与增量导入'),
                onTap: () => task(merge)),
            ListTile(
                leading: const Icon(Icons.print_outlined),
                title: const Text('导出中心'),
                subtitle: const Text('传统挂谱、高清长图、PDF、Excel 与单谱备份'),
                onTap: () => task(publish)),
            ListTile(
                leading: const Icon(Icons.history),
                title: const Text('修谱历史'),
                subtitle: const Text('保留最近 8 次及最近 7 个修改日的修改前快照'),
                onTap: () => task(revisions)),
            ListTile(
                leading: const Icon(Icons.photo_size_select_actual_outlined),
                title: const Text('照片存储检查'),
                subtitle: const Text('校验文件并查看未引用照片'),
                onTap: () => task(photoReport)),
          ]),
          panel('族谱管理', [
            ListTile(
                leading: const Icon(Icons.history_edu),
                title: const Text('修谱与宗族资料'),
                subtitle: const Text('届次、修谱人、始祖和迁徙源流'),
                onTap: edition),
            ListTile(
                leading: const Icon(Icons.help_outline),
                title: const Text('使用帮助'),
                onTap: () => task(guide)),
            ListTile(
              leading: const Icon(Icons.edit_note),
              title: const Text('族谱资料'),
              subtitle: const Text('名称、堂号、祖籍、字辈与家训'),
              onTap: settings,
            ),
            for (final (i, x) in lib.books.indexed)
              ListTile(
                leading: Icon(
                  i == index ? Icons.check_circle : Icons.menu_book_outlined,
                  color: pine,
                ),
                title: Text(x.title),
                subtitle: Text('${x.people.length} 人'),
                onTap: () => menu('#$i'),
              ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('新建族谱'),
              onTap: () => menu('新建族谱'),
            ),
          ]),
          panel('数据管理', [
            for (final e in {
              '回收站': Icons.restore_from_trash_outlined,
              '导出备份': Icons.file_upload_outlined,
              '导入备份': Icons.file_download_outlined,
            }.entries)
              ListTile(
                leading: Icon(e.value),
                title: Text(e.key),
                trailing: e.key == '回收站' ? Text('${b.trash.length} 人') : null,
                onTap: () => menu(e.key),
              ),
            const Text(
              '普通 JSON 备份为明文。加密备份请在备份与协作中创建，两者均可从这里导入。',
              style: TextStyle(color: Colors.black54, height: 1.6),
            ),
          ]),
          if (hasUpdater) updatePanel(),
        ],
      );
}
