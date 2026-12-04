/// 「学习」Tab（成绩 / 考试查询）的 JSON → 模型映射层。
///
/// 成绩、考试接口目前实测返回空的 `items[]`，字段名还没有最终确认，所以这里
/// 统一按「候选键列表」取值：命中第一个非空值，全都取不到就给空串。
///
/// 约束：**任何输入都不抛异常**。数字 / 布尔 / null 一律转成字符串，结构再脏也
/// 只影响这一条字段——一条脏数据不能让整页成绩或考试崩掉。上层 `NtuApi` 只在
/// 「整个响应不是 JSON 对象 / `items` 不是数组」时抛 `NtuProtocolException`。
library;

// ---------------------------------------------------------------------------
// 成绩字段候选键（字段名未确认，按优先级从前往后试）
// ---------------------------------------------------------------------------

/// 课程名
const List<String> _kCourseNameKeys = ['kcmc', 'kcmc_name', 'courseName', 'kc'];

/// 课程号
const List<String> _kCourseNoKeys = ['kch', 'kch_id', 'courseNo'];

/// 学分（保留原始字符串，如 `"3.0"`）
const List<String> _kCreditKeys = ['xf', 'credit', 'xfString'];

/// 成绩（可能是数字 / 等级 / 「优秀」，一律保留原文）
const List<String> _kScoreKeys = ['cj', 'zpcj', 'score', 'cjString', 'bfzcj'];

/// 绩点
const List<String> _kGpaKeys = ['jd', 'gpa', 'gradePoint'];

/// 考核方式 / 考试性质
const List<String> _kGradeExamTypeKeys = ['khfsmc', 'ksxz', 'kcxzmc', 'examType'];

/// 学期描述（如「2026-2027学年第一学期」）
const List<String> _kTermKeys = ['xqmc', 'xnmc', 'xnxqmc', 'term'];

/// 「学分标记等杂项」的接口字段名没有文档，按正方常见的课程标记 / 成绩备注字段兜底；
/// 全取不到就是空串。
const List<String> _kCreditMarkKeys = ['kcbj', 'cjbz', 'creditMark'];

// ---------------------------------------------------------------------------
// 考试字段候选键（字段名未确认，按优先级从前往后试）
// ---------------------------------------------------------------------------

/// 考试日期（`kssj` 偶尔会带完整时间，交给 [_dateOnly] 归一）
const List<String> _kExamDateKeys = ['ksrq', 'kssj', 'examDate', 'date'];

/// 考试开始时间：先试「开始」语义的键，再把共用的 `kssj` 系列放后面。
const List<String> _kExamStartKeys = [
  'kssjmc',
  'qssj',
  'kssj',
  'startTime',
  'jssjmc',
  'jssj',
  'endTime',
];

/// 考试结束时间：先试「结束」语义的键。
///
/// 文档给的是开始 / 结束共用的一组候选键；如果两边都按同一顺序取，
/// `qssj` + `jssj` 同时存在时会取到同一个值，所以这里把「结束」语义的键提前。
const List<String> _kExamEndKeys = [
  'jssjmc',
  'jssj',
  'endTime',
  'kssjmc',
  'qssj',
  'kssj',
  'startTime',
];

/// 考场
const List<String> _kExamPlaceKeys = ['cdmc', 'kscd', 'place', 'examPlace'];

/// 座位号
const List<String> _kExamSeatKeys = ['zwh', 'seat', 'seatNo'];

/// 考试方式 / 类型
const List<String> _kExamTypeKeys = ['ksmc', 'ksfsmc', 'examType', 'kslxmc'];

/// 备注：接口文档没给，按正方惯用的 `bz` 兜底。
const List<String> _kExamRemarkKeys = ['bz', 'remark', 'ksbz'];

// ---------------------------------------------------------------------------
// 容错工具
// ---------------------------------------------------------------------------

/// 宽松转字符串：null → ''，数字 / bool 也接受，去首尾空白。
String _text(Object? value) {
  if (value == null) return '';
  if (value is String) return value.trim();
  return value.toString().trim();
}

/// 取候选键里第一个非空值。
String _pick(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = _text(json[key]);
    if (value.isNotEmpty) return value;
  }
  return '';
}

/// 取列表里第一个非空字符串（用于「几个原文里随便找一个带时间的」）。
String _firstNonEmpty(List<String> values) {
  for (final value in values) {
    final text = value.trim();
    if (text.isNotEmpty) return text;
  }
  return '';
}

/// `YYYY-M-D` / `YYYY/M/D` / `YYYY.M.D` 形态的日期。
final RegExp _kDate = RegExp(r'\d{4}[-/.]\d{1,2}[-/.]\d{1,2}');

/// 任意 `HH:mm`（时可以是 1 位；24 小时制）。
final RegExp _kClock = RegExp(r'(?:[01]?\d|2[0-3]):[0-5]\d');

/// `09:00-11:00` / `9:00~11:00` / `09:00 至 11:00` 形态的时间范围，两个捕获组各是一个时间点。
final RegExp _kTimeRange = RegExp(
  r'((?:[01]?\d|2[0-3]):[0-5]\d)\s*[-~—至]\s*((?:[01]?\d|2[0-3]):[0-5]\d)',
);

/// 完整的 `HH:mm` / `HH:mm:ss` 单个时间点。
final RegExp _kClockText = RegExp(r'^(\d{1,2}):(\d{2})(?::\d{2})?$');

/// 时间归一：全角冒号转半角、时补零、去掉秒（`"9：00:00"` → `"09:00"`）。
String _normalizeClock(String raw) {
  final text = raw.trim().replaceAll('：', ':');
  final match = _kClockText.firstMatch(text);
  if (match == null) return text;
  final hour = int.tryParse(match.group(1)!) ?? 0;
  return '${hour.toString().padLeft(2, '0')}:${match.group(2)}';
}

/// 从「2026-01-05 09:00:00」/「2026-01-05(09:00-11:00)」里只保留时间部分；
/// 没有日期形态时原样返回（它本身可能已经是 `"09:00"` / `"09:00-11:00"`）。
String _stripDate(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return '';
  final date = _kDate.firstMatch(text);
  if (date == null) return text;
  final rest = text.replaceFirst(date.group(0)!, '');
  final range = _kTimeRange.firstMatch(rest);
  if (range != null) {
    return '${_normalizeClock(range.group(1)!)}-${_normalizeClock(range.group(2)!)}';
  }
  final single = _kClock.firstMatch(rest);
  return single == null ? '' : _normalizeClock(single.group(0)!);
}

/// 去掉字符串里的时间部分（用于 `examDate` 兜底：日期字段里混了时间）。
String _stripTime(String raw) {
  var text = raw;
  final range = _kTimeRange.firstMatch(text);
  if (range != null) {
    text = text.replaceFirst(range.group(0)!, '');
  } else {
    final single = _kClock.firstMatch(text);
    if (single != null) text = text.replaceFirst(single.group(0)!, '');
  }
  // 去掉时间被抽走后残留的尾部连接符 / 括号 / 空白。
  return text.replaceAll(RegExp(r'[-~—至,，\s()（）]+$'), '').trim();
}

/// 考试日期归一：优先抽标准 `YYYY-M-D` 形态，抽不到就把时间部分剥掉。
String _dateOnly(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return '';
  final date = _kDate.firstMatch(text);
  if (date != null) {
    // 统一成 `YYYY-MM-DD`，方便和「时间」拼成一句展示文案。
    return date.group(0)!.replaceAll(RegExp(r'[/.]'), '-');
  }
  return _stripTime(text);
}

/// 把「日期 + 开始 + 结束」拼成展示用的一行，例如 `2026-01-05 09:00-11:00`。
///
/// 任一部分缺失就只拼有的；全都缺返回空串（UI 层显示「考试时间待定」）。
String _composeExamTime({
  required String date,
  required String start,
  required String end,
}) {
  final d = date.trim();
  final s = start.trim();
  final e = end.trim();

  final String time;
  if (s.isEmpty) {
    time = e;
  } else if (e.isEmpty || e == s || s.contains(e)) {
    // 只有一个点，或者原文本来就是「09:00-11:00」这种整串。
    time = s;
  } else {
    time = '$s-$e';
  }

  if (d.isEmpty) return time;
  if (time.isEmpty) return d;
  return '$d $time';
}

// ---------------------------------------------------------------------------
// 成绩（items[]）
// ---------------------------------------------------------------------------

/// 成绩查询 `items[]` 的一条记录。
class NtuGradeItem {
  const NtuGradeItem({
    this.courseName = '',
    this.courseNo = '',
    this.credit = '',
    this.score = '',
    this.gpa = '',
    this.examType = '',
    this.term = '',
    this.creditMark = '',
    this.raw = const <String, dynamic>{},
  });

  /// 课程名（`kcmc` 等，见 [_kCourseNameKeys]）
  final String courseName;

  /// 课程号（`kch` 等）
  final String courseNo;

  /// 学分，保留原始字符串（如 `"3.0"`、`"3"`）
  final String credit;

  /// 成绩，保留原始字符串（可能是数字 / 等级 / 「优秀」）
  final String score;

  /// 绩点，可能没有
  final String gpa;

  /// 考核方式 / 考试性质（如「考试」「考查」）
  final String examType;

  /// 学期描述，可能没有
  final String term;

  /// 学分标记等杂项，可为空
  final String creditMark;

  /// 原始 JSON：字段名还没确认，排查解析问题 / 以后改映射时不用重新抓包。
  final Map<String, dynamic> raw;

  /// 容错解析：所有字段都按候选键取值，取不到给空串，绝不抛异常。
  factory NtuGradeItem.fromJson(Map<String, dynamic> json) {
    return NtuGradeItem(
      courseName: _pick(json, _kCourseNameKeys),
      courseNo: _pick(json, _kCourseNoKeys),
      credit: _pick(json, _kCreditKeys),
      score: _pick(json, _kScoreKeys),
      gpa: _pick(json, _kGpaKeys),
      examType: _pick(json, _kGradeExamTypeKeys),
      term: _pick(json, _kTermKeys),
      creditMark: _pick(json, _kCreditMarkKeys),
      raw: json,
    );
  }
}

// ---------------------------------------------------------------------------
// 考试（items[]）
// ---------------------------------------------------------------------------

/// 考试查询 `items[]` 的一条记录。
class NtuExamItem {
  const NtuExamItem({
    this.courseName = '',
    this.examTime = '',
    this.examDate = '',
    this.examStart = '',
    this.examEnd = '',
    this.place = '',
    this.seat = '',
    this.examType = '',
    this.remark = '',
    this.raw = const <String, dynamic>{},
  });

  /// 课程名
  final String courseName;

  /// 拼装好的考试时间，如 `2026-01-05 09:00-11:00`（只有原文时就是原文）
  final String examTime;

  /// 日期原文（已归一成 `YYYY-MM-DD`；解析不出来时保留去时间后的原文）
  final String examDate;

  /// 开始时间原文（已归一成 `HH:mm`）
  final String examStart;

  /// 结束时间原文（已归一成 `HH:mm`）
  final String examEnd;

  /// 考场
  final String place;

  /// 座位号
  final String seat;

  /// 考试方式 / 类型
  final String examType;

  /// 备注
  final String remark;

  /// 原始 JSON
  final Map<String, dynamic> raw;

  /// 容错解析：日期 / 起止时间格式不统一，这里先按候选键取原文再归一，绝不抛异常。
  factory NtuExamItem.fromJson(Map<String, dynamic> json) {
    final rawDate = _pick(json, _kExamDateKeys);
    var start = _pick(json, _kExamStartKeys);
    var end = _pick(json, _kExamEndKeys);

    // 开始 / 结束候选键有重叠：两边取到同一串「09:00-11:00」时先拆成两个时间点。
    final range = _kTimeRange.firstMatch('$start $end');
    if (range != null) {
      start = _normalizeClock(range.group(1)!);
      end = _normalizeClock(range.group(2)!);
    } else {
      // 取到的是「2026-01-05 09:00:00」这种完整时间：只留时间部分。
      start = _stripDate(start);
      end = _stripDate(end);
      // 独立字段都没有时，再从其它可能带时间范围的原文里拆一次。
      if (start.isEmpty && end.isEmpty) {
        final source = _firstNonEmpty([
          _text(json['kssjmc']),
          _text(json['kssj']),
          _text(json['qssj']),
          _text(json['jssj']),
          _text(json['ksrq']),
        ]);
        final fallback = _kTimeRange.firstMatch(source);
        if (fallback != null) {
          start = _normalizeClock(fallback.group(1)!);
          end = _normalizeClock(fallback.group(2)!);
        } else {
          // 只有一个时间点：当成开始时间。
          final single = _kClock.firstMatch(source);
          if (single != null) start = _normalizeClock(single.group(0)!);
        }
      }
    }

    final date = _dateOnly(rawDate);
    return NtuExamItem(
      courseName: _pick(json, _kCourseNameKeys),
      examTime: _composeExamTime(date: date, start: start, end: end),
      examDate: date,
      examStart: start,
      examEnd: end,
      place: _pick(json, _kExamPlaceKeys),
      seat: _pick(json, _kExamSeatKeys),
      examType: _pick(json, _kExamTypeKeys),
      remark: _pick(json, _kExamRemarkKeys),
      raw: json,
    );
  }
}
