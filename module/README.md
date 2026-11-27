# AlarmFix — 纯修复模块

只做一件事：在时钟应用进程里 hook 掉会崩溃的 `isZdmForeground`。

## 依赖

- LSPosed（或任何支持 legacy Xposed API 的实现）
- 已 root 的设备（KernelSU / APatch / Magisk 均可）
- 只为构建需要：JDK 17+、Android SDK（platform android-34、build-tools **35.x**）

## 构建

```bash
export ANDROID_SDK_ROOT=/path/to/Android/Sdk
./build.sh
```

产物：`build/AlarmFix-2.0.apk`（使用脚本内自动生成的调试签名）。

Windows 上请在 Git Bash 中运行，并把 `ANDROID_SDK_ROOT` 设为 Windows 风格路径
（例如 `C:/Android/Sdk`），否则 `d8.bat` / `apksigner.bat` 无法解析 SDK 位置。

> build-tools **34.0.0 的 d8 会在这个模块的匿名内部类上报内部错误**
> （`NullPointerException: Cannot invoke "String.length()"`），请使用 35.x。

## 安装

```bash
adb install -r build/AlarmFix-2.0.apk
```

然后在 LSPosed 中：

1. 启用 **AlarmFix**；
2. 作用域只勾 **`zte.com.cn.alarmclock`**（不需要 `system`）；
3. 让时钟进程重启以注入：
   `adb shell su -c 'am force-stop zte.com.cn.alarmclock'`，或软重启。

## 验证

```bash
# 注入后 LSPosed 日志里应出现：
# AlarmFix: isZdmForeground patched in zte.com.cn.alarmclock

# 设一个几分钟后的闹钟，锁屏等待；响铃后确认没有新的崩溃记录：
adb shell dumpsys activity exit-info zte.com.cn.alarmclock | grep -E 'timestamp|reason'
```

## 卸载

```bash
adb uninstall dev.oldfive.alarmwatch
```

## 说明

- 模块不写文件、不起线程、不改闹钟数据，只替换一个返回 `boolean` 的检查方法。
- 若系统更新后时钟应用改了方法名，hook 会静默失败（LSPosed 日志会打印
  `patch failed`），此时闹钟问题可能复发。
