// 条件导出：Web 端用 stub（不支持 WebView 桥接），
// 其它平台（`dart.library.io` 为 true：Android / iOS / 桌面）用真正的 Headless WebView 实现。
//
// 用法：`import 'bridge_transport.dart';` 后直接用 `NtuBridgeTransport(...)`，
// 两个实现的构造签名、字段完全一致，调用方不需要写任何平台判断。
export 'bridge_transport_stub.dart' if (dart.library.io) 'bridge_transport_io.dart';
