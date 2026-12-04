import '../../schools/ntu/study_models.dart';

/// 一门课在分数分布图里所属的分数段。
class GradeBin {
  const GradeBin(this.label, this.count, this.credits);

  /// 段位标签：`90-100` / `80-89` / `70-79` / `60-69` / `<60`
  final String label;

  /// 落在这个段位的课程门数
  final int count;

  /// 落在这个段位的学分之和
  final double credits;
}

/// 成绩统计（由 [NtuGradeItem] 列表计算）。
///
/// 纯函数：不依赖 Flutter / 网络 / 时间，任何脏数据都只会让它少算一项，
/// 不会抛异常。比较适合直接放进单测。
class GradeStats {
  const GradeStats({
    required this.courseCount,
    required this.totalCredits,
    required this.earnedCredits,
    required this.weightedGpa,
    required this.weightedScore,
    required this.averageScore,
    required this.failedCount,
    required this.failedCredits,
    required this.bins,
    required this.hasNumericScore,
    required this.hasGpa,
  });

  /// 课程门数：列表长度（成绩解析不出来的课也算一门）
  final int courseCount;

  /// 总学分：能解析出学分的课程之和（学分解析失败按 0 计）
  final double totalCredits;

  /// 已获学分：及格（分数 >= 60 / 等级通过 / 绩点 >= 1.0）课程的学分之和
  final double earnedCredits;

  /// 按学分加权的平均绩点；没有可用绩点数据时为 0
  final double weightedGpa;

  /// 按学分加权的平均分；没有可解析成绩（含等级映射）时为 0
  final double weightedScore;

  /// 算术平均分：只看有数字成绩的课程，不看学分
  final double averageScore;

  /// 不及格门数
  final int failedCount;

  /// 不及格学分
  final double failedCredits;

  /// 5 段分布，顺序固定：90-100 / 80-89 / 70-79 / 60-69 / <60，永远是 5 个元素
  final List<GradeBin> bins;

  /// 是否至少有一门课能解析出数字成绩（含等级映射）
  final bool hasNumericScore;

  /// 是否至少有一门课能解析出「绩点 + 正学分」用于加权
  final bool hasGpa;

  /// 五段分布标签，顺序与 [bins] 一致。
  static const List<String> binLabels = <String>[
    '90-100',
    '80-89',
    '70-79',
    '60-69',
    '<60',
  ];

  /// 从成绩列表计算统计；空列表返回全 0（[bins] 仍是 5 个空段）。
  factory GradeStats.fromGrades(List<NtuGradeItem> grades) {
    var totalCredits = 0.0;
    var earnedCredits = 0.0;
    var failedCredits = 0.0;
    var failedCount = 0;

    var scoreSum = 0.0;
    var scoreCount = 0;
    var weightedScoreSum = 0.0;
    var weightedScoreCredit = 0.0;

    var gpaWeightedSum = 0.0;
    var gpaCredit = 0.0;

    // 五段的门数 / 学分，下标和 [binLabels] 对齐。
    final binCounts = List<int>.filled(binLabels.length, 0);
    final binCredits = List<double>.filled(binLabels.length, 0);

    for (final grade in grades) {
      // 学分：解析失败 / 负数 / 非有限值一律按 0 计，但门数照样算。
      final credit = _safeCredit(grade.credit);
      totalCredits += credit;

      // 成绩：先按数字，再看「优秀 / A」这类等级文本；都解析不出来就是 null。
      final score = parseScore(grade.score);
      if (score != null) {
        scoreSum += score;
        scoreCount++;
        if (credit > 0) {
          weightedScoreSum += score * credit;
          weightedScoreCredit += credit;
        }

        final binIndex = _binIndexOf(score);
        binCounts[binIndex]++;
        binCredits[binIndex] += credit;
      }

      // 绩点：只有「绩点可解析 + 学分 > 0」才参与加权。
      final gpa = parseNumber(grade.gpa);
      if (gpa != null && credit > 0) {
        gpaWeightedSum += gpa * credit;
        gpaCredit += credit;
      }

      // 及格判定：分数优先；分数缺失时退一步看绩点（有些成绩单只有绩点）。
      if (score != null) {
        if (score >= 60) {
          earnedCredits += credit;
        } else {
          failedCount++;
          failedCredits += credit;
        }
      } else if (gpa != null) {
        // 有绩点但没分数：>= 1.0 视为及格，否则按不及格统计。
        if (gpa >= 1.0) {
          earnedCredits += credit;
        } else {
          failedCount++;
          failedCredits += credit;
        }
      }
      // 分数、绩点都解析不出来：只计入门数 / 总学分，不参与及格与平均分统计。
    }

    final bins = <GradeBin>[
      for (var i = 0; i < binLabels.length; i++)
        GradeBin(binLabels[i], binCounts[i], binCredits[i]),
    ];

    return GradeStats(
      courseCount: grades.length,
      totalCredits: totalCredits,
      earnedCredits: earnedCredits,
      weightedGpa: gpaCredit > 0 ? gpaWeightedSum / gpaCredit : 0,
      weightedScore:
          weightedScoreCredit > 0 ? weightedScoreSum / weightedScoreCredit : 0,
      averageScore: scoreCount > 0 ? scoreSum / scoreCount : 0,
      failedCount: failedCount,
      failedCredits: failedCredits,
      bins: bins,
      hasNumericScore: scoreCount > 0,
      hasGpa: gpaCredit > 0,
    );
  }

  /// 分数落在第几段：>=90 第 0 段，>=80 第 1 段，>=70 第 2 段，>=60 第 3 段，
  /// 其余（含负数）第 4 段。
  static int _binIndexOf(double score) {
    if (score >= 90) return 0;
    if (score >= 80) return 1;
    if (score >= 70) return 2;
    if (score >= 60) return 3;
    return 4;
  }

  /// 学分归一：解析不出 / 非有限值 / 负数都当作 0。
  static double _safeCredit(String raw) {
    final value = parseNumber(raw);
    if (value == null || value <= 0) return 0;
    return value;
  }
}

/// 把成绩字符串解析成百分制数字；解析不出返回 null。
///
/// 先当数字解析（容忍首尾空白），失败再按等级文本映射：
/// `优秀/优` 95、`良好/良` 85、`中等/中` 75、`及格/合格/通过` 65、
/// `不及格/不合格/不通过/未通过` 50、`A/B/C/D/F` 95/85/75/65/50。
double? parseScore(String raw) {
  final numeric = parseNumber(raw);
  if (numeric != null) return numeric;
  return _gradeToScore(raw);
}

/// 把学分 / 绩点解析成 double；解析不出返回 null。
///
/// `NaN` / `Infinity` 这类能被 `double.tryParse` 认出来的特殊值也按解析失败处理，
/// 免得一个脏字段把整页统计带成 NaN。
double? parseNumber(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final value = double.tryParse(text);
  if (value == null || !value.isFinite) return null;
  return value;
}

/// 等级文本 → 百分制数字；认不出来返回 null。
double? _gradeToScore(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;

  // 「不及格 / 不合格 / 不通过 / 未通过」都包含正面词干，必须先判，否则会被
  // 下面的「及格 / 合格 / 通过」提前命中。
  if (text.contains('不及格') ||
      text.contains('不合格') ||
      text.contains('不通过') ||
      text.contains('未通过')) {
    return 50;
  }
  if (text.contains('优秀') || text.contains('优')) return 95;
  if (text.contains('良好') || text.contains('良')) return 85;
  if (text.contains('中等') || text.contains('中')) return 75;
  if (text.contains('及格') ||
      text.contains('合格') ||
      text.contains('通过')) {
    return 65;
  }

  // 字母等级：大小写不敏感（`a` / `A` 都认）。
  switch (text.toUpperCase()) {
    case 'A':
      return 95;
    case 'B':
      return 85;
    case 'C':
      return 75;
    case 'D':
      return 65;
    case 'F':
      return 50;
  }
  return null;
}
