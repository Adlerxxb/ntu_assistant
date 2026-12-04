import 'dart:async';

import 'package:flutter/material.dart';

/// 日期变化通知器。
///
/// App 挂在后台跨天再打开时，Flutter 不会自动重建页面，页面里所有
/// `DateTime.now()` 仍停留在上次 build 的时刻（表现为「今天」高亮、第几周、
/// 空教室默认节次都还是昨天的）。
///
/// 这里统一监听两件事并通知界面重算：
/// 1. App 从后台回到前台（[didChangeAppLifecycleState]）；
/// 2. 前台跨过零点（定时器）。
class DayTicker extends ChangeNotifier with WidgetsBindingObserver {
  DayTicker._();

  static final DayTicker instance = DayTicker._();

  DateTime _today = _dateOnly(DateTime.now());
  Timer? _midnightTimer;
  bool _started = false;

  /// 当前日期（只有年月日），监听方可用来判断是不是真的跨天了。
  DateTime get today => _today;

  /// 在 `main()` 里 `runApp` 之后调用一次。
  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _scheduleMidnightCheck();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkDate();
      _scheduleMidnightCheck();
    }
  }

  /// 把定时器对到「下一个零点 + 1 秒」，避免刚好零点时误差。
  void _scheduleMidnightCheck() {
    _midnightTimer?.cancel();
    final now = DateTime.now();
    final nextMidnight = DateTime(now.year, now.month, now.day + 1, 0, 0, 1);
    _midnightTimer = Timer(nextMidnight.difference(now), () {
      _checkDate();
      _scheduleMidnightCheck();
    });
  }

  void _checkDate() {
    final current = _dateOnly(DateTime.now());
    if (current == _today) return;
    _today = current;
    notifyListeners();
  }

  static DateTime _dateOnly(DateTime time) =>
      DateTime(time.year, time.month, time.day);
}
