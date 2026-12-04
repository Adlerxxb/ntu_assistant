import '../../data/course.dart';

/// 南通大学教务系统「上课周次」（zcd）解析器。
///
/// 课表接口返回的 zcd 是字符串，实测格式见 `docs/api/ntu.md` §2.3：
/// `7-14周`、`第18周`、`6周,15周`、`3-4周`、`1-16周(单)` 等。
/// 这里统一解析成按位表示的周次集合（bit0 = 第 1 周），可直接塞进
/// [CourseBlock.weekMask]；空教室接口要的正是这种位掩码（文档 §3）。
///
/// 容错约定（教务系统的数据不保证干净）：
/// * 空串 / 纯空白 / 乱码 / 非法片段 → 跳过或返回空 pattern，**永不抛异常**；
/// * 数字越界 → clamp 到 `1..totalWeeks`；
/// * 分隔符：`,` `，` `、`；区间符：`-` `—` `–` `~` `～` `－` `至` `到`；
/// * 全角数字、全角空格、全角括号都能识别；
/// * 没有「周」字也能解析（如 `1-8`）。
///
/// 单双周：教务系统把 `(单)` / `（双）` 写在某一段后面，含义是“这一段区间内的
/// 奇数/偶数周”，所以解析时先展开区间、再按奇偶过滤。[parity] 由最终掩码反推
/// （全奇数 → odd，全偶数 → even，否则 every），与文档 §2.3 的判定办法一致。
class WeekPattern {
  const WeekPattern(this.mask, {this.totalWeeks = 19});

  /// 周次位掩码：bit0 = 第 1 周 … bit18 = 第 19 周（默认一学期 19 周）。
  final int mask;

  /// 学期总周数（通大默认 19）。[contains] / [weeks] / [count] 只看前 totalWeeks 位。
  final int totalWeeks;

  /// 位运算上限：Dart Web 端的位运算只有 32 位，再多没有意义。
  static const int _maxWeeks = 32;

  /// 第 [week] 周对应的位：`1 << (week - 1)`。
  ///
  /// 非法周次（< 1 或 > 32）返回 0，调用方可以安全地用它拼掩码。
  static int maskOfWeek(int week) {
    if (week < 1 || week > _maxWeeks) return 0;
    return 1 << (week - 1);
  }

  /// 当前 [totalWeeks] 范围内的全 1 掩码（totalWeeks ≥ 32 时按 32 位算）。
  static int _fullMask(int totalWeeks) {
    if (totalWeeks <= 0) return 0;
    if (totalWeeks >= _maxWeeks) return 0xFFFFFFFF;
    return (1 << totalWeeks) - 1;
  }

  /// [totalWeeks] 里可用的最大位号（配合位循环用）。
  int get _weekLimit {
    if (totalWeeks < 0) return 0;
    if (totalWeeks > _maxWeeks) return _maxWeeks;
    return totalWeeks;
  }

  /// 去掉超出 [totalWeeks] 的位之后的真实掩码。
  int get _activeMask => mask & _fullMask(totalWeeks);

  /// 第 [week] 周是否上课（超出 `1..totalWeeks` 一律 false）。
  bool contains(int week) {
    if (week < 1 || week > _weekLimit) return false;
    return (_activeMask & maskOfWeek(week)) != 0;
  }

  /// 是否是空 pattern（一周都没有）。
  bool get isEmpty => _activeMask == 0;

  /// 一共上几周。
  int get count {
    var n = 0;
    final m = _activeMask;
    for (var i = 0; i < _weekLimit; i++) {
      if ((m & (1 << i)) != 0) n++;
    }
    return n;
  }

  /// 升序周次列表，例如 `[7, 8, ..., 14]`。
  List<int> get weeks {
    final result = <int>[];
    final m = _activeMask;
    for (var i = 0; i < _weekLimit; i++) {
      if ((m & (1 << i)) != 0) result.add(i + 1);
    }
    return result;
  }

  /// 单双周判定：全奇数 → [WeekParity.odd]，全偶数 → [WeekParity.even]，
  /// 奇偶混合或空 pattern → [WeekParity.every]。
  WeekParity get parity {
    if (isEmpty) return WeekParity.every;
    var odd = 0;
    var even = 0;
    for (final w in weeks) {
      if (w.isOdd) {
        odd++;
      } else {
        even++;
      }
    }
    if (odd > 0 && even == 0) return WeekParity.odd;
    if (even > 0 && odd == 0) return WeekParity.even;
    return WeekParity.every;
  }

  /// 给人看的周次文本，例如 `第7-14周`、`第6、15周`、`第1-15周（单）`。
  ///
  /// 连续的周压成区间，多段之间用 `、` 连接；单双周模式按步长 2 压成
  /// 「首-尾」并追加（单）/（双）；只有一周时不追加单双周标记
  /// （`第18周` 比 `第18周（双）` 自然）。空 pattern 返回空串。
  String toDisplay() {
    final ws = weeks;
    if (ws.isEmpty) return '';
    final step = parity == WeekParity.every ? 1 : 2;
    final body = _formatRanges(ws, step);
    final suffix = (parity != WeekParity.every && ws.length > 1)
        ? (parity == WeekParity.odd ? '（单）' : '（双）')
        : '';
    return '第$body周$suffix';
  }

  /// 把升序周次按等差 [step] 压成 `7-14` / `6、15` 这样的片段（不含「第」「周」）。
  static String _formatRanges(List<int> ws, int step) {
    final parts = <String>[];
    var start = ws.first;
    var end = ws.first;
    for (var i = 1; i < ws.length; i++) {
      final w = ws[i];
      if (w - end == step) {
        end = w;
      } else {
        parts.add(start == end ? '$start' : '$start-$end');
        start = w;
        end = w;
      }
    }
    parts.add(start == end ? '$start' : '$start-$end');
    return parts.join('、');
  }

  /// 解析教务系统返回的 zcd 字符串；非法片段跳过，绝不抛异常
  /// （空串 / 无任何有效数字 → 空 pattern）。
  ///
  /// 注意：`raw` 声明为非空 [String]，空安全下调用方拿到 null 时应先 `?? ''`。
  static WeekPattern parse(String raw, {int totalWeeks = 19}) {
    // 总周数非法时没有任何可表示的周次
    if (totalWeeks < 1) return WeekPattern(0, totalWeeks: totalWeeks);
    final limit = totalWeeks > _maxWeeks ? _maxWeeks : totalWeeks;

    final text = _normalize(raw);
    if (text.isEmpty) return WeekPattern(0, totalWeeks: totalWeeks);

    var result = 0;
    // 按逗号分段：单双周标记的作用域就是它所在的那一段（兼容整串只有一个标记的常见情况）
    for (final fragment in text.split(',')) {
      final weekParity = _detectParity(fragment);
      for (final match in _tokenRe.allMatches(fragment)) {
        final token = match.group(0)!.replaceAll(RegExp(r'\s+'), '');
        final pieces = token.split('-');
        final startRaw = int.tryParse(pieces[0]);
        if (startRaw == null) continue; // 理论上不会发生；防御性跳过
        final endRaw = pieces.length > 1 ? int.tryParse(pieces[1]) : null;
        var start = startRaw;
        var end = endRaw ?? startRaw;
        if (start > end) {
          // 倒序区间（如 `14-7`）按升序处理，别整段丢掉
          final tmp = start;
          start = end;
          end = tmp;
        }
        start = _clampWeek(start, limit);
        end = _clampWeek(end, limit);
        for (var w = start; w <= end; w++) {
          if (weekParity == WeekParity.odd && w.isEven) continue;
          if (weekParity == WeekParity.even && w.isOdd) continue;
          result |= maskOfWeek(w);
        }
      }
    }
    return WeekPattern(result, totalWeeks: totalWeeks);
  }

  // ---------------------------------------------------------------------------
  // 解析内部工具
  // ---------------------------------------------------------------------------

  /// 数字或数字区间，如 `7`、`7-14`；各种区间符在 [_normalize] 里已统一成 `-`。
  static final RegExp _tokenRe = RegExp(r'\d+(?:\s*-\s*\d+)?');

  /// 把越界周次夹到 `1..limit`。
  static int _clampWeek(int week, int limit) {
    if (week < 1) return 1;
    if (week > limit) return limit;
    return week;
  }

  /// 从一段文本里识别单双周标记。
  ///
  /// 「单双周」表示每周都上，必须先于单个标记判断。
  static WeekParity _detectParity(String text) {
    final hasOdd = text.contains('单');
    final hasEven = text.contains('双');
    if (hasOdd && hasEven) return WeekParity.every; // 单双周 = 每周
    if (hasOdd) return WeekParity.odd;
    if (hasEven) return WeekParity.even;
    return WeekParity.every;
  }

  /// 把全角字符 / 各种写法统一成 ASCII，方便按 `,` 和 `-` 切分。
  static String _normalize(String raw) {
    final buf = StringBuffer();
    for (final code in raw.runes) {
      if (code == 0x7B2C || code == 0x5468) {
        continue; // 「第」「周」是计量词，直接丢掉，避免「第1周至第8周」被拆成两段
      } else if (code == 0x3000 || code == 0x00A0 || code == 0x2007 || code == 0x202F) {
        buf.write(' '); // 全角空格 / 不换行空格
      } else if (code == 0xFF0C || code == 0x3001) {
        buf.write(','); // ，、
      } else if (code == 0x2D || // - （本来就是半角，统一走同一分支）
          code == 0x7E || // ~
          code == 0xFF0D || // －
          code == 0x2014 || // —
          code == 0x2013 || // –
          code == 0x2212 || // −
          code == 0xFF5E || // ～
          code == 0x301C || // 〜
          code == 0x81F3 || // 至
          code == 0x5230) {
        // 到
        buf.write('-');
      } else if (code >= 0xFF10 && code <= 0xFF19) {
        buf.writeCharCode(code - 0xFF10 + 0x30); // 全角数字 → 半角
      } else if (code == 0xFF08) {
        buf.write('(');
      } else if (code == 0xFF09) {
        buf.write(')');
      } else {
        buf.writeCharCode(code);
      }
    }
    return buf.toString().trim();
  }

  @override
  String toString() => 'WeekPattern(mask: $mask, totalWeeks: $totalWeeks)';
}
