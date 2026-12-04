/// 南通大学（正方教务系统 V9）JSON → App 模型的映射层。
///
/// 这里只做「字段改名 + 类型归一 + 容错」：不发请求、不做持久化、不碰 UI。
/// 所有字段缺失 / 类型不对都不抛异常，给默认值——一条脏数据不应该让整张课表崩掉。
///
/// 周次统一走 [WeekPattern] 的位掩码（bit0 = 第 1 周），解析结果直接写进
/// [CourseBlock.weekMask]；不使用 [WeekParity]（那是本地演示数据的旧概念）。
///
/// 接口文档见 `docs/api/ntu.md` §2（课表）与 §3（空教室）。
library;

import '../../data/course.dart';
import 'zcd_parser.dart';

// ---------------------------------------------------------------------------
// 常量与容错工具
// ---------------------------------------------------------------------------

/// 教师缺失时的占位符
const String _kUnknownTeacher = '—';

/// 校区缺失时的默认值（通大主校区）
const String _kDefaultCampus = '啬园';

/// `xqmc`（如「啬园校区」「启东校区」）→ 短校区名（「啬园」「启东」）。
///
/// App 里 [CourseBlock.campus] 的约定是**短名**：演示数据写「啬园」，课表详情页
/// 自己拼「校区」二字（`'${course.campus}校区'`）。接口 `xqmc` 带「校区」后缀，
/// 直接透传会显示成「啬园校区校区」，所以这里统一剥掉后缀。
///
/// [fallback] 用于「字段缺失」场景：课表给「啬园」，空教室保留空串。
String _campusName(Object? raw, {String fallback = ''}) {
  final text = _text(raw);
  if (text.isEmpty) return fallback;
  final short = text.endsWith('校区')
      ? text.substring(0, text.length - 2).trim()
      : text;
  return short.isEmpty ? fallback : short;
}

final RegExp _digits = RegExp(r'\d+');

/// 宽松转字符串：null → ''，数字 / bool 也接受，去首尾空白。
String _text(Object? value) {
  if (value == null) return '';
  if (value is String) return value.trim();
  return value.toString().trim();
}

/// 取第一个非空值（用于 `kch`/`kch_id`、`kclb`/`kclbmc` 这类同义字段）。
String _firstText(List<Object?> values) {
  for (final value in values) {
    final text = _text(value);
    if (text.isNotEmpty) return text;
  }
  return '';
}

/// 宽松转 int：接受 int / num / 字符串（含 `"111.0"` 这种），失败返回 [fallback]。
int _toInt(Object? value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  final text = _text(value);
  if (text.isEmpty) return fallback;
  final direct = int.tryParse(text);
  if (direct != null) return direct;
  final asDouble = double.tryParse(text);
  if (asDouble != null) return asDouble.toInt();
  return fallback;
}

int _clamp(int value, int min, int max) {
  if (value < min) return min;
  if (value > max) return max;
  return value;
}

/// 宽松转 Map：不是 Map 时返回 null（JSON 里偶尔会是 [] 或 null）。
Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    final result = <String, dynamic>{};
    for (final entry in value.entries) {
      result[_text(entry.key)] = entry.value;
    }
    return result;
  }
  return null;
}

/// 宽松转 List：不是 List 时返回空列表。
List<Object?> _asList(Object? value) => value is List ? value : const <Object?>[];

/// 稳定哈希：逐字符求和。
///
/// 不用 `String.hashCode`——Dart 的字符串 hashCode 不保证跨进程稳定，
/// 重启后同一门课会换颜色；这里自己求和保证稳定。
int _stableHash(String text) {
  var sum = 0;
  for (final unit in text.codeUnits) {
    sum = (sum + unit) & 0x7fffffff;
  }
  return sum;
}

/// 节次范围（1..[kSectionCount]）。
typedef _SectionRange = ({int start, int end});

/// 从 `jcs` → `jc` → `jcor` 依次抽数字，取前两个数字作为节次范围。
///
/// 支持 `"4-5"`、`"4-5节"`、`"第4-5节"`、`"3"`（单节次）等写法；
/// 首个数字必须落在 1..[kSectionCount] 内，否则换下一个候选字段。
/// 返回 null 表示这条记录没有可用的固定节次。
_SectionRange? _parseSections(List<String> candidates) {
  for (final raw in candidates) {
    final numbers = <int>[];
    for (final match in _digits.allMatches(raw)) {
      final value = int.tryParse(match.group(0)!);
      if (value != null) numbers.add(value);
    }
    if (numbers.isEmpty) continue;

    final rawStart = numbers.first;
    if (rawStart < 1 || rawStart > kSectionCount) continue;

    var start = rawStart;
    // 只有一个数字（如 `"3"`）时是单节次。
    var end = _clamp(numbers.length >= 2 ? numbers[1] : rawStart, 1, kSectionCount);
    if (end < start) {
      final swapped = start;
      start = end;
      end = swapped;
    }
    return (start: start, end: end);
  }
  return null;
}

/// 星期：`xqj` 是 `"1"`..`"7"`（也可能直接是数字）；解析不出来返回 0。
int _parseWeekday(Object? rawXqj) {
  final match = _digits.firstMatch(_text(rawXqj));
  if (match == null) return 0;
  final day = int.tryParse(match.group(0)!);
  if (day == null || day < 1 || day > 7) return 0;
  return day;
}

/// `zcd` → 周次位掩码。
///
/// 空 `zcd` 或解析结果为空时返回 null（不能返回 0：0 表示「一周都不上」，
/// 而空值更可能是接口数据缺失，交给 [CourseBlock] 的默认行为更安全）；
/// 解析器抛异常时同样兜成 null。
int? _weekMaskOf(String rawZcd, int totalWeeks) {
  if (rawZcd.isEmpty) return null;
  try {
    final pattern = WeekPattern.parse(rawZcd, totalWeeks: totalWeeks);
    return pattern.isEmpty ? null : pattern.mask;
  } catch (_) {
    return null;
  }
}

// ---------------------------------------------------------------------------
// 学生信息（xsxx）
// ---------------------------------------------------------------------------

/// `xsxx` 学生信息。
///
/// 注意：姓名 / 学号 / 班级 / 专业属于个人信息，按接口文档 §7.4 只在运行时内存里
/// 用于展示（如「已连接 张*」），**不落库、不上传、日志脱敏**。
class NtuStudentInfo {
  const NtuStudentInfo({
    required this.name,
    required this.studentNo,
    required this.className,
    required this.major,
  });

  /// 姓名（`XM`）
  final String name;

  /// 学号（`XH`）
  final String studentNo;

  /// 班级（`BJMC`）
  final String className;

  /// 专业（`ZYMC`）
  final String major;

  /// 字段缺失 / 类型不对一律给 `''`，不抛异常。
  factory NtuStudentInfo.fromJson(Map<String, dynamic> json) {
    return NtuStudentInfo(
      name: _text(json['XM']),
      studentNo: _text(json['XH']),
      className: _text(json['BJMC']),
      major: _text(json['ZYMC']),
    );
  }
}

// ---------------------------------------------------------------------------
// 课表条目（kbList[]）
// ---------------------------------------------------------------------------

/// `kbList[]` 中一条课程安排的原始字段（只保留用得到的）。
///
/// 字段名沿用正方接口的拼音字段，方便和 `docs/api/ntu.md` §2.2 对照；
/// 派生值（星期 / 节次 / 上课周次掩码）通过 getter 或 [toCourseBlock] 得到。
class NtuCourseDto {
  const NtuCourseDto({
    this.kcmc = '',
    this.kch = '',
    this.jxbmc = '',
    this.xm = '',
    this.cdmc = '',
    this.lh = '',
    this.cdbh = '',
    this.cdlbmc = '',
    this.xqj = '',
    this.jc = '',
    this.jcs = '',
    this.jcor = '',
    this.zcd = '',
    this.xqmc = '',
    this.xqhId = '',
    this.xf = '',
    this.kkxz = '',
    this.kclb = '',
  });

  /// 课程名 `kcmc`
  final String kcmc;

  /// 课程号 `kch`（缺失时取同义的 `kch_id`）
  final String kch;

  /// 教学班名 `jxbmc`，如「高等数学A（一）-0047」
  final String jxbmc;

  /// 教师姓名 `xm`
  final String xm;

  /// 教室 `cdmc`，如「JX3-4-103」
  final String cdmc;

  /// 教学楼 `lh`，如「7-8号教学楼」
  final String lh;

  /// 教室编号 `cdbh`
  final String cdbh;

  /// 教室类别 `cdlbmc`，如「多媒体教室」
  final String cdlbmc;

  /// 星期 `xqj`（`"1"`..`"7"`，原样保留）
  final String xqj;

  /// 节次展示串 `jc`，如「4-5节」
  final String jc;

  /// 节次紧凑串 `jcs`，如「4-5」，优先用它解析
  final String jcs;

  /// 节次原始范围 `jcor`，如「6-8」（可能比 `jcs` 宽，仅作最后兜底）
  final String jcor;

  /// 上课周次 `zcd`，如「7-14周」「第18周」「6周,15周」，交给 [WeekPattern] 解析。
  /// 注意 `zcmc` 是职称，不是周次。
  final String zcd;

  /// 校区名 `xqmc`，如「啬园校区」「启东校区」
  final String xqmc;

  /// 校区 ID `xqh_id`
  final String xqhId;

  /// 学分 `xf`（原样字符串，如 `"5.0"`）
  final String xf;

  /// 课程性质 `kkxz`，如「必修」「选修」
  final String kkxz;

  /// 课程类别 `kclb`（缺失时取 `kclbmc`）
  final String kclb;

  /// 星期 1..7；解析不出来是 0（调用方应跳过该条目）。
  int get day => _parseWeekday(xqj);

  /// 起始节次 1..[kSectionCount]；解析不出来是 0。
  int get startSection => _parseSections([jcs, jc, jcor])?.start ?? 0;

  /// 结束节次 1..[kSectionCount]；解析不出来是 0。
  int get endSection => _parseSections([jcs, jc, jcor])?.end ?? 0;

  factory NtuCourseDto.fromJson(Map<String, dynamic> json) {
    return NtuCourseDto(
      kcmc: _text(json['kcmc']),
      // 文档里 kch 与 kch_id 等价，任一存在即可。
      kch: _firstText([json['kch'], json['kch_id']]),
      jxbmc: _text(json['jxbmc']),
      xm: _text(json['xm']),
      cdmc: _text(json['cdmc']),
      lh: _text(json['lh']),
      cdbh: _text(json['cdbh']),
      cdlbmc: _text(json['cdlbmc']),
      xqj: _text(json['xqj']),
      jc: _text(json['jc']),
      jcs: _text(json['jcs']),
      jcor: _text(json['jcor']),
      zcd: _text(json['zcd']),
      xqmc: _text(json['xqmc']),
      xqhId: _text(json['xqh_id']),
      xf: _text(json['xf']),
      kkxz: _text(json['kkxz']),
      kclb: _firstText([json['kclb'], json['kclbmc']]),
    );
  }

  /// 转成课表网格用的 [CourseBlock]。
  ///
  /// 映射规则：
  /// * id = `kch|jxbmc|day|startSection`（保证同一门课不同时段唯一）；
  /// * teacher = `xm`，空则「—」；room = `cdmc`，空则用 `lh`；
  /// * campus = `xqmc` 的短名（「啬园校区」→「啬园」，见 [_campusName]），空则「啬园」；
  /// * weekMask = [WeekPattern.parse] 的掩码（**不设置 parity**）；
  /// * colorIndex = 稳定哈希(`kch`) % 6。
  ///
  /// 容错：星期 / 节次解析失败时钳到合法范围（1..7、1..12），
  /// 宁可位置不准也不要在 UI 层用非法值布局；正常流程里
  /// [NtuTimetableResponse] 已经先把这类条目过滤掉了。
  CourseBlock toCourseBlock({int totalWeeks = 19}) {
    final sections = _parseSections([jcs, jc, jcor]);
    final start = sections?.start ?? 1;
    final end = sections?.end ?? start;
    final weekday = _clamp(day, 1, 7);

    return CourseBlock(
      id: '$kch|$jxbmc|$weekday|$start',
      name: kcmc,
      teacher: xm.isEmpty ? _kUnknownTeacher : xm,
      room: cdmc.isNotEmpty ? cdmc : lh,
      campus: _campusName(xqmc, fallback: _kDefaultCampus),
      day: weekday,
      startSection: start,
      endSection: end,
      // 周次只用位掩码表达（activeIn 里 weekMask 优先），不写 parity。
      weekMask: _weekMaskOf(zcd, totalWeeks),
      colorIndex: _stableHash(kch) % 6,
    );
  }
}

// ---------------------------------------------------------------------------
// 课表响应
// ---------------------------------------------------------------------------

/// 课表接口响应：`{ "xsxx": {...}, "kbList": [...], "sjkList": [...] }`。
class NtuTimetableResponse {
  const NtuTimetableResponse({
    required this.student,
    required this.courses,
  });

  /// 学生信息（可能缺失，缺失时为 null）
  final NtuStudentInfo? student;

  /// 已转换、可直接画到课表网格的课程
  final List<CourseBlock> courses;

  factory NtuTimetableResponse.fromJson(
    Map<String, dynamic> json, {
    int totalWeeks = 19,
  }) {
    final studentJson = _asMap(json['xsxx']);
    final student =
        studentJson == null ? null : NtuStudentInfo.fromJson(studentJson);

    final courses = <CourseBlock>[];
    for (final item in _asList(json['kbList'])) {
      final itemJson = _asMap(item);
      if (itemJson == null) continue;

      final dto = NtuCourseDto.fromJson(itemJson);
      // 没有固定「星期 + 节次」的条目画不进网格（例如纯线上课 / 待排课），跳过。
      if (dto.day < 1 || dto.startSection < 1) continue;

      courses.add(dto.toCourseBlock(totalWeeks: totalWeeks));
    }

    // sjkList（实践课，如军训 / 实习）故意不放进课表网格：
    // 它的周次字段叫 `qsjsz`（例 "3-4周"），且没有 `xqj` / `jcs`——
    // 实践课没有固定的星期和节次，塞进网格只能瞎猜位置，所以这里跳过。
    // 以后要做「实践课」列表时，可以单独解析 `qsjsz` + `WeekPattern`。

    return NtuTimetableResponse(student: student, courses: courses);
  }
}

// ---------------------------------------------------------------------------
// 空教室（items[]）
// ---------------------------------------------------------------------------

/// 空教室查询 `items[]` 的一条记录。
class NtuEmptyRoomItem {
  const NtuEmptyRoomItem({
    this.roomNo = '',
    this.roomName = '',
    this.buildingName = '',
    this.typeName = '',
    this.note = '',
    this.campus = '',
    this.seats = 0,
    this.freeSeats = 0,
    this.canBorrow = true,
  });

  /// 教室编号 `cdbh`
  final String roomNo;

  /// 教室名 `cdmc`，如「JX08-205」
  final String roomName;

  /// 教学楼 `jxlmc`
  final String buildingName;

  /// 教室类别 `cdlbmc`
  final String typeName;

  /// 备注 `bz`（如「已被后勤收走2024.06」）；非空时原样保留，不裁剪。
  final String note;

  /// 校区短名 `xqmc`（「啬园校区」→「啬园」，与 [CourseBlock.campus] 同一约定）；
  /// 部分版本没有该字段，缺失时为 `''`。
  ///
  /// 需求字段清单里没列它，但文档 §3 的 items 有 `xqmc`，先带上备用。
  final String campus;

  /// 总座位 `zws`（数字解析失败给 0）
  final int seats;

  /// 可用座位 `kszws1`（数字解析失败给 0）
  final int freeSeats;

  /// 是否可借用 `sfkjy`：值为「否」时为 false，其余（含缺失）视为 true。
  final bool canBorrow;

  factory NtuEmptyRoomItem.fromJson(Map<String, dynamic> json) {
    return NtuEmptyRoomItem(
      roomNo: _text(json['cdbh']),
      roomName: _text(json['cdmc']),
      buildingName: _text(json['jxlmc']),
      typeName: _text(json['cdlbmc']),
      // 需求：`bz` 非空原样保留（不 trim、不丢）。
      note: json['bz'] == null ? '' : json['bz'].toString(),
      campus: _campusName(json['xqmc']),
      seats: _toInt(json['zws']),
      freeSeats: _toInt(json['kszws1']),
      canBorrow: _parseCanBorrow(json['sfkjy']),
    );
  }
}

/// `sfkjy` 解析：文档里「否」= 不可借用；部分版本会返回 `0` / `false` / `N`，一并当否。
bool _parseCanBorrow(Object? raw) {
  final value = _text(raw).toLowerCase();
  if (value.isEmpty) return true; // 缺失时按可借处理
  return !(value == '否' ||
      value == '0' ||
      value == 'false' ||
      value == 'n' ||
      value == 'no');
}
