# RedMagic 时钟闹钟不响 Bug：根因分析与修复

> RedMagicOS 11（Android 16）自带时钟应用 `zte.com.cn.alarmclock` 在特定条件下
> **闹钟到点必崩、完全不响**。本文给出完整触发条件、字节码级根因、系统侧证据链，
> 以及一个可用的 Xposed 修复模块。

## TL;DR

| 项 | 内容 |
|---|---|
| 现象 | 闹钟到点不响、无界面、无声音；闹钟开关仍在、状态栏"下一个闹钟"提示仍在 |
| 触发条件 | 时钟应用**进程处于后台冷启动状态下**收到 `ALARM_ALERT` 广播 |
| 根因 | `AlarmReceiver.isZdmForeground()` 对 `getRunningTasks(1)` 的返回值只判 `!= null`，空列表时 `get(0)` 抛 `IndexOutOfBoundsException`，进程在播放铃声前崩溃 |
| 影响 | 每次闹钟到点必崩（`dumpsys activity exit-info` 里可查到连续一个多月的记录） |
| 修复 | Hook `isZdmForeground` 直接返回 `false`（跳过该检查）；厂商侧只需补一行 `isEmpty()` 判断 |

## 一、受影响的设备与环境

| 项 | 值 |
|---|---|
| 机型 | NX799J（RedMagic 11 Air） |
| 系统 | RedMagicOS 11.0.15MR1 / Android 16（SDK 36） |
| 内核 | 6.6.92-android15-8 |
| 时钟应用 | `zte.com.cn.alarmclock` v16.0.000.000.2603041638（`/product/app/Alarming_MFV_RedMagic`） |
| 该应用运行身份 | uid 1000（system），`curProcState=0`（PERSISTENT） |

> 其他 RedMagic / nubia 机型若同样使用这套 `Alarming_MFV_RedMagic` 时钟应用，
> 很可能同样受影响；判断方法见"验证方法"一节。

## 二、症状

1. 晚上设置好闹钟，锁屏放着，第二天闹钟**不响**（无铃声、无全屏闹钟界面）。
2. 闹钟开关仍显示为开启，闹钟条目仍然存在。
3. 状态栏 / 锁屏的"下一个闹钟 07:55"提示**不会消失**，过了触发时间仍挂着。
4. **如果把时钟应用打开并留在前台再锁屏，第二天就能正常响。**
5. 手动打开一次时钟应用，之后一段时间内的闹钟也能正常响。

第 4、5 条是最关键的线索：**能否正常响，取决于应用进程启动瞬间有没有"任务"**。

## 三、触发条件（精确）

闹钟广播到达时，系统会为时钟应用拉起进程，然后：

1. `AlarmReceiver.onReceive()` 收到 `zte.com.cn.alarmclock.ALARM_ALERT`；
2. 它把后续处理 post 到自己的 `HandlerThread`；
3. `startAlarmProcess()` 里调用 `isZdmForeground(context)`，用来和
   `isAllow()`、锁屏状态、亮屏状态、`isFoldDevice()` 一起决定"怎么展示闹钟"；
4. `isZdmForeground()` 调用 `ActivityManager.getRunningTasks(1)`，返回**空列表**；
5. `list.get(0)` → `IndexOutOfBoundsException` → HandlerThread 未捕获 → 进程被杀。

关键点：**只有"空列表"才会崩**。如果应用此前被打开过、在最近任务里留有任务，
`getRunningTasks(1)` 非空，就不会崩——这正是"留前台就能响"的原因。

而在"长时间没打开过应用 + 夜间深度休眠 + 闹钟广播冷启动进程"的场景下，
进程自身没有任何任务，`getRunningTasks` 返回空列表，于是必崩。

## 四、根因（反编译）

`zte.com.cn.alarmclock.receiver.AlarmReceiver#isZdmForeground(Context)` 的实际逻辑：

```java
boolean isZdmForeground(Context ctx) {
    ActivityManager am = (ActivityManager) ctx.getSystemService("activity");
    boolean r = true;
    List<RunningTaskInfo> tasks = am.getRunningTasks(1);
    if (tasks != null) {                    // ← 只判了 null
        RunningTaskInfo t = tasks.get(0);   // ← 列表为空时在这里抛异常
        ComponentName top = t.topActivity;
        if (top != null) {
            String pkg = top.getPackageName();
            Log.d("Aaron: topPackageName = " + pkg);
            r = pkg.equalsIgnoreCase("com.zte.zdm");
        }
    }
    Log.d("Aaron: isZdmForeground = " + r);
    return r;
}
```

对应崩溃栈（系统 dropbox `system_app_crash`，2026-11-17 07:55:01）：

```
java.lang.IndexOutOfBoundsException: Index 0 out of bounds for length 0
    at java.util.ArrayList.get(ArrayList.java:434)
    at zte.com.cn.alarmclock.receiver.AlarmReceiver.isZdmForeground(AlarmReceiver.java:571)
    at zte.com.cn.alarmclock.receiver.AlarmReceiver.startAlarmProcess(AlarmReceiver.java:316)
    at zte.com.cn.alarmclock.receiver.AlarmReceiver.lambda$onReceive$1$zte-com-cn-alarmclock-receiver-AlarmReceiver(AlarmReceiver.java:221)
    at zte.com.cn.alarmclock.receiver.AlarmReceiver$$ExternalSyntheticLambda2.run(D8$$SyntheticClass:0)
    at android.os.Handler.handleCallback(Handler.java:995)
    at android.os.Handler.dispatchMessage(Handler.java:103)
    at android.os.Looper.loopOnce(Looper.java:282)
    at android.os.Looper.loop(Looper.java:397)
    at android.os.HandlerThread.run(HandlerThread.java:85)
```

> `getRunningTasks` 在 Android 10+ 对普通调用者会做任务可见性过滤；在该机型上，
> 后台冷启动的 uid 1000 进程拿到的就是空列表。厂商代码显然只在"有任务"的场景下测过。

## 五、系统侧证据链

### 1. 进程每次都在闹钟点崩溃

```
$ adb shell dumpsys activity exit-info zte.com.cn.alarmclock

timestamp=2026-11-17 07:55:01.261 pid=7543  reason=4 (APP CRASH(EXCEPTION))
timestamp=2026-11-12 07:55:00.044 pid=13785 reason=4
timestamp=2026-11-09 07:55:00.048 pid=8689  reason=4
timestamp=2026-10-28 07:55:00.058 pid=27689 reason=4
timestamp=2026-10-20 07:55:00.072 pid=8724  reason=4
timestamp=2026-10-18 07:55:00.069 pid=6375  reason=4
timestamp=2026-10-15 07:55:01.303 pid=7151  reason=4
timestamp=2026-10-12 07:55:01.712 pid=28480 reason=4
timestamp=2026-10-09 07:55:00.151 pid=7758  reason=4
```

**连续一个多月，每次都是整点 07:55:0x 崩溃**，与闹钟时间完全对应。

### 2. 闹钟本身是正常注册的（排除权限/Doze/待机限制）

```
$ adb shell dumpsys alarm | grep -A4 zte.com.cn.alarmclock
RTC_WAKEUP #59: tag=*walarm*:zte.com.cn.alarmclock.ALARM_PRE_ALERT
  type=RTC_WAKEUP origWhen=2026-11-17 07:40:00.000 window=0 exactAllowReason=policy_permission
RTC_WAKEUP #60: tag=*walarm*:zte.com.cn.alarmclock.ALARM_ALERT
  type=RTC_WAKEUP origWhen=2026-11-17 07:55:00.000 window=0 exactAllowReason=policy_permission
RTC_WAKEUP #61: tag=*walarm*:indicator
  Alarm clock: triggerTime=2026-11-17 07:55:00.000
```

- `SCHEDULE_EXACT_ALARM`：`granted=true`
- 应用在省电白名单：`user,zte.com.cn.alarmclock,1000`
- 待机组：`EXEMPTED`
- 进程：`curProcState=0`（PERSISTENT），未被冻结

也就是说：**闹钟准时触发、广播准时到达、进程被准时拉起，然后应用自己崩了。**

### 3. 常驻监控模块记录到的行为（可选复现手段）

自建 Xposed 监控模块（本仓库前身，已停用）记录到：崩溃前一晚
`CLOCK_CALC hasNext=true at=07:55` 正常；崩溃当天清晨设备深度挂起期间
无任何 `setAlarmClock` 变化，08:16 醒来时 `getNextAlarmClock()` 已为 `null`
（说明闹钟被系统消费），但应用侧没有任何 `onReceive` 记录——因为进程启动即崩。

## 六、修复

### 方案 A：Xposed 模块（本仓库 `module/`）

在时钟应用进程内 hook 掉那个有 bug 的方法，直接返回 `false`：

```java
XposedHelpers.findAndHookMethod(
    "zte.com.cn.alarmclock.receiver.AlarmReceiver",
    lp.classLoader, "isZdmForeground", Context.class,
    new XC_MethodHook() {
        @Override protected void beforeHookedMethod(MethodHookParam param) {
            param.setResult(Boolean.FALSE);   // 跳过原方法
        }
    });
```

`false` 表示"ZDM 不在前台"，是绝大多数用户的常态分支，不影响闹钟功能。

### 方案 B：厂商侧修复（一行）

```java
if (tasks != null && !tasks.isEmpty()) {
```

### 方案 C：无 root 的规避

- 睡前打开时钟应用并留在最近任务（不要清理）；
- 或改用第三方闹钟（Alarmy / Sleep as Android 等，使用 `setAlarmClock` + 前台服务）。

## 七、验证方法

修复后，验证"冷进程 + 未打开应用"场景：

```bash
# 1. 让时钟进程重启（下次广播会冷启动）
adb shell su -c 'am force-stop zte.com.cn.alarmclock'

# 2. 设一个几分钟后的闹钟，锁屏放着，不要打开应用
# 3. 看是否正常响铃

# 4. 事后确认没有再新增崩溃记录
adb shell dumpsys activity exit-info zte.com.cn.alarmclock | grep -E 'timestamp|reason'
```

**判据**：`exit-info` 里不再出现新的 `reason=4 (APP CRASH)`，且
`dumpsys usagestats` 能看到闹钟时刻的 `AlarmWearthActivity / AlarmClockActivity`。

本仓库的实测结果：修复前 2026-11-17 07:55 崩溃；修复后同一天 13:05 的闹钟
在"重启后冷进程、期间未打开应用"的条件下正常响铃，`exit-info` 无新增崩溃。

## 八、局限与提醒

- 该修复依赖方法名 `isZdmForeground` 不变。系统更新后若闹钟再次不响，
  先查 `exit-info` 是否重新出现 `reason=4`。
- 修改的是**时钟应用进程内的行为**，不影响闹钟数据的读写。
- 本项目与 ZTE / nubia / RedMagic 无关，仅为社区分析记录。

## 九、仓库结构

```
.
├── README.md                 # 本文
├── README.en.md              # English summary
├── docs/
│   ├── evidence.md           # 完整取证命令与输出
│   └── reverse-engineering.md# 反编译细节
├── module/                   # Xposed 修复模块（纯修复，无日志）
│   ├── AndroidManifest.xml
│   ├── assets/xposed_init
│   ├── src/main/java/dev/oldfive/alarmwatch/AlarmWatch.java
│   ├── src/stub/             # 编译期 Xposed API 桩
│   └── build.sh
└── LICENSE
```

## 十、构建模块

需要：JDK 17+、Android SDK（platform android-34、build-tools 35.x）。

```bash
export ANDROID_SDK_ROOT=/path/to/Android/Sdk
cd module
./build.sh          # 产出 build/AlarmFix-2.0.apk
```

安装后在 LSPosed 中启用，作用域只勾 `zte.com.cn.alarmclock`，
然后 `am force-stop zte.com.cn.alarmclock` 或软重启。

> 构建注意：build-tools **34.0.0 的 d8 会对该模块的匿名内部类报内部错误**
> （`NullPointerException: Cannot invoke "String.length()"`），请用 35.x。

## License

MIT
