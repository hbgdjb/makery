import 'package:flutter_foreground_task/flutter_foreground_task.dart';

class DshForeground {
  static bool _initialized = false;

  static Future<void> start(String detail) async {
    try {
      if (!_initialized) {
        FlutterForegroundTask.init(
          androidNotificationOptions: AndroidNotificationOptions(
            channelId: 'dsh_mobile_connection',
            channelName: '远程连接',
            channelDescription: '保持与电脑 Agent 的长连接',
            onlyAlertOnce: true,
          ),
          iosNotificationOptions: const IOSNotificationOptions(
            showNotification: false,
            playSound: false,
          ),
          foregroundTaskOptions: ForegroundTaskOptions(
            eventAction: ForegroundTaskEventAction.repeat(30000),
            autoRunOnBoot: false,
            autoRunOnMyPackageReplaced: true,
            allowWakeLock: true,
            allowWifiLock: true,
          ),
        );
        _initialized = true;
      }
      final permission = await FlutterForegroundTask.checkNotificationPermission();
      if (permission != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.updateService(
          notificationTitle: '远程连接',
          notificationText: detail,
        );
        return;
      }
      await FlutterForegroundTask.startService(
        serviceId: 256,
        notificationTitle: '远程连接',
        notificationText: detail,
        callback: dshForegroundCallback,
      );
    } catch (_) {
      // The foreground service is best-effort; the connection still works
      // while the app is visible.
    }
  }

  static Future<void> stop() async {
    try {
      await FlutterForegroundTask.stopService();
    } catch (_) {
      // ignore
    }
  }
}

@pragma('vm:entry-point')
void dshForegroundCallback() {
  FlutterForegroundTask.setTaskHandler(DshTaskHandler());
}

class DshTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  @override
  void onReceiveData(Object data) {}

  @override
  void onNotificationButtonPressed(String id) {}

  @override
  void onNotificationPressed() {
    FlutterForegroundTask.launchApp();
  }

  @override
  void onNotificationDismissed() {}
}
