# 反编译细节

工具：androguard 4.x（DEX 级），对 `/product/app/Alarming_MFV_RedMagic/Alarming_MFV_RedMagic.apk`
（v16.0.000.000.2603041638）分析。

## 1. 崩溃方法

方法签名：

```
Lzte/com/cn/alarmclock/receiver/AlarmReceiver;->isZdmForeground(Landroid/content/Context;)Z
```

指令序列（节选，字符串常量与调用）：

```
const-string v3, "activity"
invoke-virtual  Context->getSystemService(String)Object
check-cast        ActivityManager
const/4 v4, 1                     # 默认返回值 true
invoke-virtual  ActivityManager->getRunningTasks(I)List
move-result-object v3
const/4 v0, 0
if-eqz v3, +02bh                  # 只判 null，跳转目标是方法末尾
invoke-interface List->get(I)Object   # ← 空列表时 IndexOutOfBounds
check-cast        ActivityManager$RunningTaskInfo
iget-object      RunningTaskInfo->topActivity ComponentName
if-eqz v3, +021h
invoke-virtual  ComponentName->getPackageName()String
const-string v2, "Aaron: topPackageName = "
const-string v1, "com.zte.zdm"
invoke-virtual  String->equalsIgnoreCase(String)Z
...
const-string v0, "Aaron: isZdmForeground = "
return v4
```

要点：`if-eqz` 只覆盖了 `tasks == null` 的情况，没有 `isEmpty()` 分支，
因此空列表直接落到 `List.get(0)`。

## 2. 调用上下文

`AlarmReceiver.startAlarmProcess(Context)` 中依次取：

```
isAllow(Context)                       # 是否允许响铃
isZdmForeground(Context)               # ← 崩溃点
KeyguardManager.inKeyguardRestrictedInputMode()
PowerManager.isScreenOn()
AlarmWearthActivity.isRunning()
ZTEFeatureUtils.isFoldDevice()
...
```

这些结果用于决定"用全屏 Activity 还是悬浮窗/通知"来展示闹钟。
`isZdmForeground` 返回 `false` 只是"ZDM 不在前台"的常态分支，不影响响铃本身。

## 3. 闹钟注册链路（监控模块实测）

```
calculateNextAlert -> hasNext=true id=1 at=<T>
enableAlert(id, at)
  setExactAndAllowWhileIdle(type=0 RTC_WAKEUP, at=T)      # ALARM_ALERT
  setExactAndAllowWhileIdle(type=0 RTC_WAKEUP, at=T-15m)  # ALARM_PRE_ALERT
  setAlarmClock(at=T)                                     # 状态栏 indicator
```

这解释了为什么"状态栏提示还在"：indicator 是独立注册的；
而真正负责响铃的是 `setExactAndAllowWhileIdle` 那条，崩在它的广播处理里。

## 4. 为什么前台就没事

`getRunningTasks` 在 Android 10+ 会按调用者可见性过滤任务。应用自身在前台/
最近任务里时，返回列表至少包含它自己；后台冷启动时列表为空。
厂商显然只在"应用有任务"的路径下测试过。

## 5. 建议的厂商修复

```java
List<RunningTaskInfo> tasks = am.getRunningTasks(1);
if (tasks != null && !tasks.isEmpty()) {
    RunningTaskInfo t = tasks.get(0);
    ...
}
```
