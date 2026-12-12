# Cleaner

iOS 26 / 27 的中文清理工具：缓存清理为主，界面简洁。免越狱。

当前版本：1.0.0（build 100），最低 iOS 26.0，arm64。

## 功能

- **缓存清理**：按应用看缓存和临时文件大小，选中一键清理，按钮直接显示要清多少 MB
- **应用管理**：看每个应用的数据大小，备份 / 恢复 / 清空数据
- **文件浏览**：备份恢复、Plist 编辑、十六进制查看

清理会删选中应用的 `Library/Caches` 和 `tmp`，不保留备份，操作前先关掉目标应用。

## 安装

用 AltStore / SideStore 等侧载工具签名安装。签名时必须保留 **App Group** 权限，拿不到 App Group 就用不了。

## 构建

```bash
./build.sh
```

macOS + Xcode，生成 `Cleaner.ipa`（ad-hoc 签名）。也可以用 GitHub Actions 构建，产物是 `Cleaner-ipa` artifact。

## 来源

基于 [kolbicz/WQFiles](https://github.com/kolbicz/WQFiles) v0.7，沙盒技术来自 [worse_query](https://github.com/forcequitOS/worse_query)，容器枚举来自 [KAMUI](https://github.com/murk-sus/kamui-escape)。

GPL-3.0-or-later，见 `LICENSE`。
