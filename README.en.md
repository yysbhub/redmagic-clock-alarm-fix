# RedMagic Clock App: Alarms Never Ring (Root Cause & Fix)

**Summary** — On RedMagicOS 11 (Android 16) the stock clock app
`zte.com.cn.alarmclock` crashes every time an alarm fires while its process is
cold-started in the background. The alarm never rings, but the toggle and the
status-bar "next alarm" entry stay in place.

**Root cause** — `AlarmReceiver.isZdmForeground()` calls
`ActivityManager.getRunningTasks(1)` and then `list.get(0)` without checking
`isEmpty()`. In a background cold-started process the list is empty, so it
throws `IndexOutOfBoundsException` and the process dies before playing the
alarm.

**Proof** — `dumpsys activity exit-info zte.com.cn.alarmclock` shows
`reason=4 (APP CRASH)` at exactly :55:0x on nine different days
(2026-10-09 … 2026-11-17), all matching the alarm time.

**Fix** — hook `isZdmForeground` and return `false` (the normal "ZDM not in
foreground" path). Vendors can fix it with `!tasks.isEmpty()`.

See [README.md](README.md) for the full Chinese write-up, evidence and build
instructions.

## Module at a glance

```java
XposedHelpers.findAndHookMethod(
    "zte.com.cn.alarmclock.receiver.AlarmReceiver",
    lp.classLoader, "isZdmForeground", Context.class,
    new XC_MethodHook() {
        @Override protected void beforeHookedMethod(MethodHookParam param) {
            param.setResult(Boolean.FALSE);
        }
    });
```

Scope: `zte.com.cn.alarmclock` only. No logs, no file I/O, no background work.

## Layout

- `docs/evidence.md` — commands and captured output
- `docs/reverse-engineering.md` — decompiled logic
- `module/` — fix-only Xposed module (MIT)

Not affiliated with ZTE / nubia / RedMagic.
