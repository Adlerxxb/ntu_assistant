/// 通用外链页：Android/iOS 用内嵌 WebView，Web 端退化为「显示可复制链接」。
///
/// 条件导出和登录页的 WebView 同一套路：
/// `school_web_page_stub.dart if (dart.library.io) school_web_page_io.dart`
/// 两边导出的是**同名同签名**的 [SchoolWebPage]，调用方只 import 本文件即可。
export 'school_web_page_stub.dart' if (dart.library.io) 'school_web_page_io.dart';
