# 取证记录（命令与输出）

所有命令均在受影响设备（NX799J / RedMagicOS 11.0.15MR1 / Android 16）上执行。
敏感信息（序列号、账号、路径）已移除。

## 1. 闹钟是否注册正常

```bash
adb shell dumpsys alarm | grep -B1 -A6 'zte.com.cn.alarmclock'
```

```
RTC_WAKEUP #59: Alarm{... type 0 origWhen 1794872400000 whenElapsed 319112493 zte.com.cn.alarmclock}
  tag=*walarm*:zte.com.cn.alarmclock.ALARM_PRE_ALERT
  type=RTC_WAKEUP origWhen=2026-11-17 07:40:00.000 window=0 exactAllowReason=policy_permission
RTC_WAKEUP #60: Alarm{... type 0 origWhen 1794873300000 whenElapsed 320012493 zte.com.cn.alarmclock}
  tag=*walarm*:zte.com.cn.alarmclock.ALARM_ALERT
  type=RTC_WAKEUP origWhen=2026-11-17 07:55:00.000 window=0 exactAllowReason=policy_permission
RTC_WAKEUP #61: Alarm{...}
  tag=*walarm*:indicator
  Alarm clock:
    triggerTime=2026-11-17 07:55:00.000
```

结论：三条闹钟全部按 RTC_WAKEUP 精确注册（`window=0`），说明触发时间由系统保证。

## 2. 权限与省电策略（排除常见怀疑）

```bash
adb shell dumpsys package zte.com.cn.alarmclock | grep SCHEDULE_EXACT_ALARM
adb shell cmd appops get zte.com.cn.alarmclock SCHEDULE_EXACT_ALARM
adb shell am get-standby-bucket zte.com.cn.alarmclock
adb shell dumpsys deviceidle whitelist | grep alarmclock
```

```
android.permission.SCHEDULE_EXACT_ALARM: granted=true
No operations.  Default mode: default
5                     # STANDBY_BUCKET_EXEMPTED
user,zte.com.cn.alarmclock,1000
```

进程状态：

```bash
adb shell dumpsys activity processes | grep -A5 'ProcessRecord.*zte.com.cn.alarmclock'
```

```
curProcState=0  setProcState=0   # PROCESS_STATE_PERSISTENT，未被冻结
```

## 3. 每次闹钟都崩溃

```bash
adb shell dumpsys activity exit-info zte.com.cn.alarmclock
```

```
package: zte.com.cn.alarmclock
    ApplicationExitInfo #0:
      timestamp=2026-11-17 07:55:01.261 pid=7543  reason=4 (APP CRASH(EXCEPTION))
    #1: 2026-11-12 07:55:00.044  reason=4
    #2: 2026-11-09 07:55:00.048  reason=4
    #3: 2026-10-28 07:55:00.058  reason=4
    #4: 2026-10-20 07:55:00.072  reason=4
    #5: 2026-10-18 07:55:00.069  reason=4
    #6: 2026-10-15 07:55:01.303  reason=4
    #7: 2026-10-12 07:55:01.712  reason=4
    #8: 2026-10-09 07:55:00.151  reason=4
```

九次崩溃的时间全部落在闹钟触发点（07:55:0x），间隔横跨一个多月。

## 4. 崩溃栈

```bash
adb shell dumpsys dropbox --print | grep -A25 'system_app_crash' | grep -B3 -A20 alarmclock
```

```
2026-11-17 07:55:01 system_app_crash (text, 1541 bytes)
Process: zte.com.cn.alarmclock
PID: 7543
Foreground: No
Process-Runtime: 5894094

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

## 5. 行为侧证据：成功后闹钟被正常消费

修复生效后，同一个应用在同一条件下：

```bash
adb shell dumpsys usagestats | grep zte.com.cn.alarmclock
```

```
13:10:01 ACTIVITY_RESUMED ... AlarmWearthActivity
13:15:01 ACTIVITY_RESUMED ... AlarmWearthActivity
13:15:21 ACTIVITY_RESUMED ... AlarmClockActivity
```

而 `exit-info` 中没有 13:05 的崩溃记录 —— 闹钟正常响铃并被 snooze。

## 6. 对照实验：为什么"留前台"就不崩

| 场景 | `getRunningTasks(1)` | 结果 |
|---|---|---|
| 应用刚被使用过（最近任务里有它） | 非空 | 正常响铃 |
| 应用长时间未使用，闹钟广播冷启动进程 | 空列表 | `get(0)` 越界，进程崩溃 |
| 重启后开机自启的常驻进程（无任务） | 空列表 | 同上 |

## 7. 复现要点

1. 打开时钟应用设一个 3~5 分钟后的闹钟；
2. **完全退出应用**（不要留在最近任务），或 `am force-stop`；
3. 锁屏等待；
4. 到点后观察：无铃声、无界面；随后
   `dumpsys activity exit-info zte.com.cn.alarmclock` 出现新的 `reason=4`。
