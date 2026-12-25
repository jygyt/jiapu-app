part of 'main.dart';

class UpdateBridge {
  final AppUpdater updater;
  final Future<DeviceAppInfo> Function() loadAppInfo;
  final Future<bool> Function() canInstallPackages;
  final Future<bool> Function() openInstallPermission;
  final Future<bool> Function(String path) installApk;
  final Future<void> Function()? onExportBackup;

  const UpdateBridge({
    required this.updater,
    required this.loadAppInfo,
    required this.canInstallPackages,
    required this.openInstallPermission,
    required this.installApk,
    this.onExportBackup,
  });

  factory UpdateBridge.production(UpdateConfig config, LocalStore store) =>
      UpdateBridge(
        updater: AppUpdater.forStore(config, store),
        loadAppInfo: () async {
          final raw =
              await device.invokeMethod<Map<Object?, Object?>>('appInfo');
          if (raw == null) {
            throw const UpdateException('读取应用信息失败');
          }
          return DeviceAppInfo.fromMap(raw);
        },
        canInstallPackages: () async =>
            await device.invokeMethod<bool>('canInstallPackages') == true,
        openInstallPermission: () async =>
            await device.invokeMethod<bool>('openInstallPermission') == true,
        installApk: (path) async =>
            await device.invokeMethod<bool>('installApk', path) == true,
      );
}

enum _UpdateDialogAction { ignore, later, update }

class _DownloadProgressState {
  int received;
  int total;
  bool cancelling = false;
  VoidCallback? _onChanged;

  _DownloadProgressState({required this.received, required this.total});

  void update(int received, int total) {
    this.received = received;
    this.total = total;
    _onChanged?.call();
  }

  void markCancelling() {
    if (cancelling) return;
    cancelling = true;
    _onChanged?.call();
  }
}

class _DownloadProgressDialog extends StatefulWidget {
  final String title;
  final _DownloadProgressState state;
  final String Function(int bytes) formatMb;
  final VoidCallback onCancel;
  final VoidCallback onReady;

  const _DownloadProgressDialog({
    required this.title,
    required this.state,
    required this.formatMb,
    required this.onCancel,
    required this.onReady,
  });

  @override
  State<_DownloadProgressDialog> createState() =>
      _DownloadProgressDialogState();
}

class _DownloadProgressDialogState extends State<_DownloadProgressDialog> {
  @override
  void initState() {
    super.initState();
    widget.state._onChanged = () {
      if (mounted) setState(() {});
    };
    widget.onReady();
  }

  @override
  void dispose() {
    widget.state._onChanged = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final received = widget.state.received;
    final total = widget.state.total;
    final knownTotal = total > 0;
    final ratio = knownTotal ? (received / total).clamp(0.0, 1.0) : null;
    final pct = ratio == null ? null : '${(ratio * 100).toStringAsFixed(0)}%';
    final isCancelling = widget.state.cancelling;

    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LinearProgressIndicator(
              value: ratio,
              color: pine,
              backgroundColor: const Color(0xffe1eae2),
            ),
            const SizedBox(height: 12),
            Text(
              knownTotal
                  ? '${widget.formatMb(received)} / ${widget.formatMb(total)}（$pct）'
                  : '已下载 ${widget.formatMb(received)}',
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: isCancelling
                ? null
                : () {
                    widget.state.markCancelling();
                    widget.onCancel();
                  },
            child: Text(isCancelling ? '正在取消...' : '取消'),
          ),
        ],
      ),
    );
  }
}

extension UpdateUi on _HomeState {
  bool get hasUpdater =>
      _updateBridge != null && _updateBridge!.updater.config.enabled;

  void _setupUpdater() {
    if (widget.updateBridge != null) {
      _updateBridge = widget.updateBridge;
    } else if (Platform.isAndroid && widget.store != null) {
      final config = UpdateConfig.fromEnvironment();
      if (config.enabled) {
        _updateBridge = UpdateBridge.production(config, widget.store!);
      }
    }
    if (_updateBridge != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) initUpdater();
      });
    }
  }

  String _channelLabel(String channel) =>
      channel == 'beta' ? '体验版（Beta）' : '正式版';

  String _formatMb(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  Future<DeviceAppInfo?> _ensureAppInfo() async {
    if (_cachedAppInfo != null) return _cachedAppInfo;
    final bridge = _updateBridge;
    if (bridge == null) return null;
    try {
      final info = await bridge.loadAppInfo();
      if (mounted) {
        _updateState(() => _cachedAppInfo = info);
      } else {
        _cachedAppInfo = info;
      }
      return info;
    } catch (_) {
      return null;
    }
  }

  Future<void> initUpdater() async {
    final bridge = _updateBridge;
    if (bridge == null) return;
    var autoCheck = _updateAutoCheck;
    var channel = _updateChannel;
    DeviceAppInfo? info = _cachedAppInfo;
    try {
      autoCheck = await bridge.updater.autoCheckEnabled();
    } catch (_) {}
    try {
      channel = await bridge.updater.channel();
    } catch (_) {}
    try {
      info = await bridge.loadAppInfo();
    } catch (_) {}
    if (!mounted) return;
    _updateState(() {
      _updateAutoCheck = autoCheck;
      _updateChannel = channel;
      _cachedAppInfo = info;
    });
    await startupUpdateCheck();
  }

  Future<void> startupUpdateCheck() async {
    final bridge = _updateBridge;
    if (bridge == null ||
        !bridge.updater.config.enabled ||
        _checkingUpdate ||
        _downloadingUpdate) {
      return;
    }
    bool autoCheck;
    try {
      autoCheck = await bridge.updater.autoCheckEnabled();
    } catch (_) {
      return;
    }
    if (!autoCheck || !mounted || _checkingUpdate || _downloadingUpdate) {
      return;
    }
    final appInfo = await _ensureAppInfo();
    if (appInfo == null || !mounted || _checkingUpdate || _downloadingUpdate) {
      return;
    }
    _checkingUpdate = true;
    UpdateCheckOutcome outcome;
    try {
      outcome = await bridge.updater.check(app: appInfo, manual: false);
    } catch (_) {
      return;
    } finally {
      _checkingUpdate = false;
    }
    if (mounted && outcome.shouldPrompt) {
      await _showUpdateDialog(outcome.info, fromStartup: true);
    }
  }

  Future<void> checkForUpdate({bool manual = true}) async {
    final bridge = _updateBridge;
    if (bridge == null) return;
    if (_downloadingUpdate) {
      if (manual && mounted) toast('正在下载更新，请稍候');
      return;
    }
    if (_checkingUpdate) return;
    if (!bridge.updater.config.enabled) {
      if (manual && mounted) toast('未配置更新服务');
      return;
    }
    _checkingUpdate = true;
    final messenger = ScaffoldMessenger.of(context);
    if (manual) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(const SnackBar(content: Text('正在检查更新...')));
    }
    UpdateReleaseInfo? pendingUpdate;
    try {
      final appInfo = await _ensureAppInfo();
      if (appInfo == null) {
        if (manual && mounted) {
          messenger.hideCurrentSnackBar();
          toast('检查更新失败：无法获取应用信息');
        }
        return;
      }
      final outcome = await bridge.updater.check(app: appInfo, manual: manual);
      if (!mounted) return;
      if (manual) messenger.hideCurrentSnackBar();
      if (!outcome.info.hasUpdate) {
        if (manual) toast('当前已是最新版本 (${appInfo.versionName})');
        return;
      }
      pendingUpdate = outcome.info;
    } on UpdateException catch (e) {
      if (manual && mounted) {
        messenger.hideCurrentSnackBar();
        toast('检查更新失败：${e.message}');
      }
    } catch (_) {
      if (manual && mounted) {
        messenger.hideCurrentSnackBar();
        toast('检查更新失败：网络异常，请稍后重试');
      }
    } finally {
      _checkingUpdate = false;
    }
    if (pendingUpdate != null && mounted) {
      await _showUpdateDialog(pendingUpdate, fromStartup: !manual);
    }
  }

  Future<void> _showUpdateDialog(
    UpdateReleaseInfo info, {
    required bool fromStartup,
  }) async {
    final bridge = _updateBridge;
    if (bridge == null || !mounted) return;
    if (!info.forceUpdate && fromStartup) {
      try {
        await bridge.updater.markPrompted(DateTime.now());
      } catch (_) {}
    }
    if (!mounted) return;

    final title = StringBuffer('发现新版本');
    if (info.latestVersion != null && info.latestVersion!.isNotEmpty) {
      title.write(' ${info.latestVersion}');
    }
    if (info.channel == 'beta') {
      title.write('（测试版）');
    }
    if (info.forceUpdate) {
      title.write(' · 必须更新');
    }
    final sizeText =
        info.fileSize > 0 ? _formatMb(info.fileSize) : '大小未知';
    final changelog =
        info.changelog.trim().isEmpty ? '例行优化与问题修复' : info.changelog;

    final action = await showDialog<_UpdateDialogAction>(
      context: context,
      barrierDismissible: !info.forceUpdate,
      builder: (c) => PopScope(
        canPop: !info.forceUpdate,
        child: AlertDialog(
          title: Text(title.toString()),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '版本 ${info.latestVersion ?? '-'} (#${info.versionCode ?? 0}) · $sizeText',
                    style: const TextStyle(
                      color: pine,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 180),
                    child: SingleChildScrollView(
                      child: Text(
                        changelog,
                        style: const TextStyle(height: 1.5),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xfff4efe1),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xffdfd3b3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '升级为覆盖安装，请勿卸载旧版，建议先导出一次备份。',
                          style: TextStyle(fontSize: 13, height: 1.5),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          icon: const Icon(
                            Icons.file_upload_outlined,
                            size: 18,
                          ),
                          label: const Text('先导出备份'),
                          onPressed: () async {
                            if (bridge.onExportBackup != null) {
                              await bridge.onExportBackup!();
                            } else {
                              await menu('导出备份');
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            if (!info.forceUpdate)
              TextButton(
                onPressed: () => Navigator.pop(c, _UpdateDialogAction.ignore),
                child: const Text('忽略此版本'),
              ),
            if (!info.forceUpdate)
              TextButton(
                onPressed: () => Navigator.pop(c, _UpdateDialogAction.later),
                child: const Text('稍后再说'),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(c, _UpdateDialogAction.update),
              child: const Text('立即更新'),
            ),
          ],
        ),
      ),
    );

    if (action == _UpdateDialogAction.ignore && info.versionCode != null) {
      try {
        await bridge.updater.ignoreVersion(info.versionCode!);
      } catch (_) {}
      return;
    }
    if (action == _UpdateDialogAction.update && mounted) {
      await _downloadAndInstall(info);
    }
  }

  Future<void> _downloadAndInstall(UpdateReleaseInfo info) async {
    final bridge = _updateBridge;
    if (bridge == null || _downloadingUpdate || !mounted) return;
    final appInfo = await _ensureAppInfo();
    if (appInfo == null || !mounted) {
      if (mounted) toast('无法获取缓存目录，下载已取消');
      if (info.forceUpdate && mounted) {
        await _showUpdateDialog(info, fromStartup: false);
      }
      return;
    }

    _downloadingUpdate = true;
    final cancelToken = CancelToken();
    final progressState = _DownloadProgressState(
      received: 0,
      total: info.fileSize > 0 ? info.fileSize : 0,
    );
    final dialogReady = Completer<void>();
    BuildContext? dialogContext;
    var dialogClosed = false;

    final dialogFuture = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) {
        dialogContext = c;
        return _DownloadProgressDialog(
          title: '正在下载 ${info.latestVersion ?? '新版本'}',
          state: progressState,
          formatMb: _formatMb,
          onCancel: cancelToken.cancel,
          onReady: () {
            if (!dialogReady.isCompleted) dialogReady.complete();
          },
        );
      },
    );
    dialogFuture.whenComplete(() {
      dialogClosed = true;
      if (!dialogReady.isCompleted) dialogReady.complete();
    });

    File? apkFile;
    String? errorMessage;
    var cancelled = false;

    try {
      await dialogReady.future;
      if (dialogClosed) {
        cancelled = true;
      } else {
        apkFile = await bridge.updater.downloadAndVerify(
          info: info,
          cacheDir: Directory(appInfo.cacheDir),
          cancel: cancelToken,
          onProgress: (received, total) {
            if (!dialogClosed) {
              progressState.update(received, total);
            }
          },
        );
      }
    } on UpdateCancelled {
      cancelled = true;
    } on UpdateException catch (e) {
      errorMessage = e.message;
    } catch (_) {
      errorMessage = '网络或存储异常，请稍后重试';
    } finally {
      if (!dialogClosed && dialogContext != null && dialogContext!.mounted) {
        Navigator.of(dialogContext!).pop();
        await dialogFuture;
      }
      _downloadingUpdate = false;
    }

    if (!mounted) return;
    if (cancelled) {
      toast('已取消下载');
      if (info.forceUpdate) {
        await _showUpdateDialog(info, fromStartup: false);
      }
      return;
    }
    if (errorMessage != null || apkFile == null) {
      toast('下载或校验失败：${errorMessage ?? '未知错误'}');
      if (info.forceUpdate) {
        await _showUpdateDialog(info, fromStartup: false);
      }
      return;
    }

    await _triggerInstall(apkFile, info);
  }

  Future<void> _triggerInstall(File apkFile, UpdateReleaseInfo info) async {
    final bridge = _updateBridge;
    if (bridge == null || !mounted) return;

    bool allowed;
    try {
      allowed = await bridge.canInstallPackages();
    } catch (_) {
      if (mounted) toast('检查安装权限失败');
      if (info.forceUpdate && mounted) {
        await _showUpdateDialog(info, fromStartup: false);
      }
      return;
    }
    if (!mounted) return;

    if (!allowed) {
      final readyToInstall = await showDialog<bool>(
        context: context,
        barrierDismissible: !info.forceUpdate,
        builder: (c) {
          var checking = false;
          return StatefulBuilder(
            builder: (c, setDialogState) => PopScope(
              canPop: !info.forceUpdate,
              child: AlertDialog(
                title: const Text('需要安装应用权限'),
                content: const Text(
                  '请在系统设置中为「家谱」开启「允许安装未知应用」权限，返回后点击「继续安装」。安装包已校验完成，不会重复下载。',
                  style: TextStyle(height: 1.5),
                ),
                actions: [
                  if (!info.forceUpdate)
                    TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('取消'),
                    ),
                  TextButton(
                    onPressed: checking
                        ? null
                        : () async {
                            try {
                              final opened =
                                  await bridge.openInstallPermission();
                              if (!opened && mounted) {
                                toast('无法打开系统设置，请手动前往设置开启权限');
                              }
                            } catch (_) {
                              if (mounted) {
                                toast('无法打开系统设置，请手动前往设置开启权限');
                              }
                            }
                          },
                    child: const Text('前往设置'),
                  ),
                  FilledButton(
                    onPressed: checking
                        ? null
                        : () async {
                            setDialogState(() => checking = true);
                            var granted = false;
                            try {
                              granted = await bridge.canInstallPackages();
                            } catch (_) {}
                            if (c.mounted) {
                              setDialogState(() => checking = false);
                            }
                            if (granted) {
                              if (c.mounted) Navigator.pop(c, true);
                            } else if (mounted) {
                              ScaffoldMessenger.of(context)
                                  .hideCurrentSnackBar();
                              toast('尚未开启安装未知应用权限，请前往设置开启');
                            }
                          },
                    child: const Text('继续安装'),
                  ),
                ],
              ),
            ),
          );
        },
      );
      if (readyToInstall != true || !mounted) {
        if (info.forceUpdate && mounted) {
          await _showUpdateDialog(info, fromStartup: false);
        }
        return;
      }
    }

    var started = false;
    try {
      started = await bridge.installApk(apkFile.path);
    } catch (_) {
      started = false;
    }
    if (!mounted) return;
    if (!started) {
      toast('无法启动系统安装程序，请检查系统权限');
    }
    if (info.forceUpdate) {
      await _showUpdateDialog(info, fromStartup: false);
    }
  }

  Future<void> toggleAutoUpdate(bool on) async {
    final bridge = _updateBridge;
    if (bridge == null) return;
    try {
      await bridge.updater.setAutoCheckEnabled(on);
      if (!mounted) return;
      _updateState(() => _updateAutoCheck = on);
    } catch (_) {
      if (mounted) toast('保存更新设置失败');
    }
  }

  Future<void> switchUpdateChannel() async {
    final bridge = _updateBridge;
    if (bridge == null) return;
    final picked = await options('更新通道', ['正式版 (stable)', '体验版 (beta)']);
    if (picked == null || !mounted) return;
    final next = picked.startsWith('体验版') ? 'beta' : 'stable';
    if (next == _updateChannel) {
      toast('当前已是${_channelLabel(next)}');
      return;
    }
    if (next == 'beta') {
      final confirmed = await confirm(
        '体验版可能包含未完成的功能或已知问题，升级前建议先导出备份。确定切换到体验版吗？',
      );
      if (!confirmed || !mounted) return;
    }
    try {
      await bridge.updater.setChannel(next);
    } catch (_) {
      if (mounted) toast('切换更新通道失败');
      return;
    }
    if (!mounted) return;
    _updateState(() => _updateChannel = next);
    if (await confirm('已切换到${_channelLabel(next)}，是否立即检查更新？')) {
      if (mounted) await checkForUpdate(manual: true);
    }
  }

  Widget updatePanel() {
    final appInfo = _cachedAppInfo;
    final channelText = _channelLabel(_updateChannel);
    final versionSubtitle = appInfo == null
        ? '当前通道：$channelText'
        : '当前版本 ${appInfo.versionName} (#${appInfo.versionCode}) · $channelText';
    return panel('应用更新', [
      ListTile(
        leading: const Icon(Icons.system_update_outlined),
        title: const Text('检查更新'),
        subtitle: Text(versionSubtitle),
        onTap: () => checkForUpdate(manual: true),
      ),
      SwitchListTile(
        title: const Text('启动时自动检查更新'),
        value: _updateAutoCheck,
        onChanged: toggleAutoUpdate,
      ),
      ListTile(
        leading: const Icon(Icons.tune),
        title: const Text('更新通道'),
        subtitle: Text(channelText),
        trailing: const Icon(Icons.chevron_right),
        onTap: switchUpdateChannel,
      ),
    ]);
  }
}
