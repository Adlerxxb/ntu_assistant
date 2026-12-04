import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 一份登录会话（Cookie + 学年学期）
class SessionSnapshot {
  const SessionSnapshot({required this.cookie, this.xnm, this.xqm});

  final String cookie;
  final String? xnm;
  final String? xqm;
}

/// 会话持久化：Android/iOS 走 Keystore/Keychain，Web 端直接跳过
class SessionStore {
  /// 这里故意不写 `const FlutterSecureStorage()`：v9 的构造函数是 const 的，
  /// 但即使某个小版本不是，非 const 调用也能编译通过，少一个版本耦合点。
  SessionStore({FlutterSecureStorage? storage})
      : _storage = storage ?? FlutterSecureStorage();

  static const _kCookie = 'ntu.cookie';
  static const _kXnm = 'ntu.xnm';
  static const _kXqm = 'ntu.xqm';

  final FlutterSecureStorage _storage;

  Future<void> save(SessionSnapshot snapshot) async {
    if (kIsWeb) return;
    try {
      await _storage.write(key: _kCookie, value: snapshot.cookie);
      if (snapshot.xnm != null) {
        await _storage.write(key: _kXnm, value: snapshot.xnm);
      }
      if (snapshot.xqm != null) {
        await _storage.write(key: _kXqm, value: snapshot.xqm);
      }
    } catch (_) {
      // 存不进就算了，只是下次要重新登录
    }
  }

  Future<SessionSnapshot?> load() async {
    if (kIsWeb) return null;
    try {
      final cookie = await _storage.read(key: _kCookie);
      if (cookie == null || cookie.isEmpty) return null;
      return SessionSnapshot(
        cookie: cookie,
        xnm: await _storage.read(key: _kXnm),
        xqm: await _storage.read(key: _kXqm),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> clear() async {
    if (kIsWeb) return;
    try {
      await _storage.delete(key: _kCookie);
      await _storage.delete(key: _kXnm);
      await _storage.delete(key: _kXqm);
    } catch (_) {}
  }
}
