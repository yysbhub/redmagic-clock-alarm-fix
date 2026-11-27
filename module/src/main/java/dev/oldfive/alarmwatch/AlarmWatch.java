package dev.oldfive.alarmwatch;

import android.content.Context;

import de.robv.android.xposed.IXposedHookLoadPackage;
import de.robv.android.xposed.XC_MethodHook;
import de.robv.android.xposed.XposedBridge;
import de.robv.android.xposed.XposedHelpers;
import de.robv.android.xposed.callbacks.XC_LoadPackage.LoadPackageParam;

/**
 * Fix for the RedMagicOS 11 clock app alarm crash.
 *
 * <p>{@code AlarmReceiver.isZdmForeground()} calls
 * {@code ActivityManager.getRunningTasks(1).get(0)} without checking
 * {@code isEmpty()}. When the clock process is cold-started in the background for
 * the ALARM_ALERT broadcast, the list is empty -> IndexOutOfBoundsException ->
 * the process dies before the alarm can ring.
 *
 * <p>Returning {@code false} ("ZDM not in foreground") is the normal path for
 * regular users and only affects how the alarm UI is presented.
 */
public class AlarmWatch implements IXposedHookLoadPackage {

    private static final String CLOCK_PKG = "zte.com.cn.alarmclock";
    private static final String RECEIVER_CLS = "zte.com.cn.alarmclock.receiver.AlarmReceiver";

    @Override
    public void handleLoadPackage(LoadPackageParam lp) {
        if (!CLOCK_PKG.equals(lp.packageName)) {
            return;
        }
        try {
            XposedHelpers.findAndHookMethod(RECEIVER_CLS, lp.classLoader, "isZdmForeground",
                    Context.class, new XC_MethodHook() {
                        @Override
                        protected void beforeHookedMethod(MethodHookParam param) {
                            param.setResult(Boolean.FALSE);
                        }
                    });
            XposedBridge.log("AlarmFix: isZdmForeground patched in " + CLOCK_PKG);
        } catch (Throwable t) {
            XposedBridge.log("AlarmFix: patch failed: " + t);
        }
    }
}
