# Android 生产发布与真机验收清单

本清单用于首次正式签名 release 包及后续版本上线前核对。

## 1. 签名与发布凭据（一次性配置，勿提交仓库）

- [ ] 使用 `keytool` 生成正式签名密钥 `android/app/jiapu-release.jks`，并离线备份密钥文件与密码。
- [ ] 复制 `android/key.properties.example` 为 `android/key.properties` 并填写真实凭据（或设置 `JIAPU_KEYSTORE_*` 环境变量）。
- [ ] 复制 `.env.publish.example` 为 `.env.publish`，配置 HTTPS 的 `JIAPU_UPDATE_BASE_URL` 与 `JIAPU_PUBLISH_TOKEN`。

## 2. 自动化门禁与正式构建

- [ ] `flutter analyze --no-fatal-infos`：0 error、0 warning。
- [ ] `flutter test --no-pub`：全部单元与组件测试通过。
- [ ] 视发布节奏递增 `pubspec.yaml` 中的 `version`（`versionName+versionCode`）。
- [ ] 执行 `.\build-android.ps1` 构建正式 release 包（已启用 R8 代码混淆与资源裁剪，配置位于 `android/app/proguard-rules.pro`），核对输出的 APK 大小与 SHA-256。

## 3. 真机实测验收（至少一台 Android 13–15 真机）

- [ ] **首次安装 / 旧调试包迁移**：旧 debug 包导出 `.jiapu` 或 `.json` 备份 → 卸载旧包 → 安装正式 release 包 → 导入备份并核对人数、关系、头像、相册完整无缺。
- [ ] **生卒日期联动**：在人物档案点选阳历出生/逝世日期，确认自动写入数字农历并能在「近期纪念日」正常识别；手填不完整年份（如 `1956`）不覆盖已有农历。
- [ ] **大相册懒加载与导出**：录入多张头像与相册照片 → 杀进程冷启动 → 滑动成员页、族谱图和相册无明显卡顿 → 导出 `.json` 与 `.jiapu` 加密备份并在另一台设备/清空重装后完整还原。
- [ ] **BiometricPrompt 应用锁**：在「更多 → 应用锁」开启并验证指纹/面容/锁屏密码；切后台再返回确认触发锁屏遮罩且无法截屏。
- [ ] **R8 混淆下原生插件回归**：验证「老谱识别」中文 OCR、本地 SQLite 读写与修谱历史快照、`file_picker` 导入导出、纪念日通知开关均正常工作。
- [ ] **应用内自动更新全链路**：先发 `beta` 通道验证检查更新、断点续传、SHA-256 校验、授权安装与原地覆盖升级后数据不丢失，再发布 `stable` 通道。
- [ ] **诊断日志检查**：打开「更多 → 运行诊断日志」，确认无异常报错堆积。
