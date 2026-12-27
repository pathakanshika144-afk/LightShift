# 从源码构建轻切

**简体中文** · [English](BUILD.en.md)

普通使用者可以直接[下载 Mac 通用版](https://github.com/pathakanshika144-afk/LightShift/releases/latest/download/LightShift-macOS.zip)。以下步骤供希望检查源码或自行编译的用户使用。

## 编译

需要 macOS、Swift 6 工具链和含 macOS 14 或更新版本 API 的 SDK。项目使用系统框架，不需要第三方 Swift 包。

在仓库目录中执行以下命令。构建脚本默认输出到当前用户的「应用程序」文件夹，目标已经存在时会停止，避免覆盖旧版。

```sh
/bin/zsh ./构建.sh
open "$HOME/Applications/轻切.app"
```

也可以指定新的输出路径，构建一个用于核验的副本。

```sh
/bin/zsh ./构建.sh "$PWD/build/轻切.app"
```

脚本从 SVG 生成应用图标，分别编译 arm64 和 x86_64，合并后启用沙盒与强化运行时，使用临时签名并检查两套架构。它只清理本次构建创建的中间文件。临时签名不等同于 Developer ID 签名或 Apple 公证。

## 检查副本

在没有输入密码或按住修饰键时执行以下命令。自检会构造内存事件和欢迎窗口对象，不会向前台投递按键或滚轮事件。

```sh
app="$PWD/build/轻切.app"
codesign --verify --all-architectures --deep --strict --verbose=2 "$app"
lipo -archs "$app/Contents/MacOS/LightShift"
"$app/Contents/MacOS/LightShift" --self-test
"$app/Contents/MacOS/LightShift" --status
```

自检覆盖 Shift 单按、快捷键的松开顺序和间隔、滚动曲线、事件过滤以及首次使用提示。命令行状态只报告登录项与功能偏好。请通过正在运行的 ⇧ 菜单确认实际权限。

## 验证下载包

从同一条 [GitHub Release](https://github.com/pathakanshika144-afk/LightShift/releases/latest) 下载 ZIP 和对应的 `.sha256` 文件。在两个文件所在的目录中执行以下命令。

```sh
shasum -a 256 -c LightShift-macOS.zip.sha256
```

校验结果应为 `OK`。校验可以确认文件与发布时提供的摘要一致。请同时核对仓库和发布来源。
