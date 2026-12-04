// Web 端占位实现（`dart.library.io` 为 false 时被条件导出选中）。
//
// 浏览器里没有 `flutter_inappwebview` 的原生 Headless WebView，也没有学校 WebView
// 里的登录 Cookie，所以这里只保证「能编译、能构造、调用时不崩整个页面」：
// 真正发请求时抛 UnsupportedError。
//
// 注意：字段和构造签名必须与 `bridge_transport_io.dart` 完全一致，
// 这样 `course_repository.dart` 不用写平台判断也能编译通过。
// 实际调用方（CourseRepository）在 `kIsWeb` 时根本不会构造它，只走 HTTP。

import 'ntu_transport.dart';

/// Web 端的「假」桥接传输层：一发请求就 [UnsupportedError]。
class NtuBridgeTransport implements NtuTransport {
  NtuBridgeTransport({required this.startUrl, this.cookie = ''});

  /// 桥接起始页（与 io 版同义；Web 端不使用，保留字段只为签名一致）。
  final String startUrl;

  /// 与 io 版保持签名一致（Web 端不使用）。
  final String cookie;

  @override
  Future<NtuHttpResult> post(
    String path, {
    Map<String, String> query = const <String, String>{},
    Map<String, String> form = const <String, String>{},
  }) async {
    throw UnsupportedError('Web 端不支持 WebView 桥接');
  }

  @override
  Future<void> close() async {
    // 没有需要释放的原生资源。
  }
}
