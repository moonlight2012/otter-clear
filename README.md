# otter clear

水懒空间清理是一款面向 macOS 的磁盘缓存清理工具。它会先统计占用，再按缓存类别和子目录展示大小，删除前检查应用占用、文件状态和权限，并在处理时显示真实路径与进度。

## 功能

- 查看应用缓存、Chrome 缓存、npm / npx、uv 和下载目录安装包的占用比例
- 逐级展开缓存目录，单独选择文件或子目录
- 删除前检查应用是否运行、文件是否变化、权限是否足够
- 删除过程显示真实路径、文件级进度和百分比
- 菜单栏提供快速扫描、显示主界面和退出
- 使用提供的水獭图片作为应用图标和菜单栏图标

## 构建

需要 Apple Silicon Mac、macOS 14 或更高版本以及 Xcode Command Line Tools。

```sh
./scripts/build-app.sh
open .build/水懒空间清理.app
```

第一次扫描下载目录时，macOS 可能会请求访问「下载」文件夹。允许一次即可覆盖该目录及其子目录。

## 测试

```sh
xcrun swiftc -parse-as-library \
  -module-cache-path .build/module-cache \
  Sources/OtterClear/Cleaner.swift Tests/CleanerChecks.swift \
  -o .build/cleaner-checks
.build/cleaner-checks
```

## 许可证

MIT License
