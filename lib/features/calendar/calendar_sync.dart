/// 系统日历同步（Web 端不支持，走 stub）
export 'calendar_sync_stub.dart' if (dart.library.io) 'calendar_sync_io.dart';
