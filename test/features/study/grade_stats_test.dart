import 'package:flutter_test/flutter_test.dart';
import 'package:ntu_assistant/features/study/grade_stats.dart';
import 'package:ntu_assistant/schools/ntu/study_models.dart';

/// 造一条成绩：字段名走 [NtuGradeItem.fromJson] 的候选键，跟真实接口一致。
NtuGradeItem _grade({
  String name = '课程',
  String credit = '',
  String score = '',
  String gpa = '',
  String term = '',
}) {
  return NtuGradeItem.fromJson(<String, dynamic>{
    'kcmc': name,
    if (credit.isNotEmpty) 'xf': credit,
    if (score.isNotEmpty) 'cj': score,
    if (gpa.isNotEmpty) 'jd': gpa,
    if (term.isNotEmpty) 'xqmc': term,
  });
}

/// 断言某一分数段的门数 / 学分。
void _expectBin(GradeStats stats, int index, int count, double credits) {
  expect(stats.bins[index].count, count, reason: '第 $index 段门数');
  expect(stats.bins[index].credits, closeTo(credits, 0.0001),
      reason: '第 $index 段学分');
}

void main() {
  group('数字成绩 + 学分', () {
    test('加权平均 / 总学分 / 已获学分 / 绩点都正确', () {
      final stats = GradeStats.fromGrades([
        _grade(name: '高等数学', credit: '4', score: '92', gpa: '4.5'),
        _grade(name: '大学英语', credit: '2', score: '85', gpa: '3.5'),
        _grade(name: '体育', credit: '1', score: '60', gpa: '1.0'),
      ]);

      expect(stats.courseCount, 3);
      expect(stats.totalCredits, closeTo(7, 0.0001));
      expect(stats.earnedCredits, closeTo(7, 0.0001));
      expect(stats.failedCount, 0);
      expect(stats.failedCredits, 0);
      expect(stats.hasNumericScore, isTrue);
      expect(stats.hasGpa, isTrue);
      // (92*4 + 85*2 + 60*1) / 7
      expect(stats.weightedScore, closeTo(598 / 7, 0.0001));
      // 算术平均不看学分
      expect(stats.averageScore, closeTo(237 / 3, 0.0001));
      // (4.5*4 + 3.5*2 + 1.0*1) / 7
      expect(stats.weightedGpa, closeTo(26 / 7, 0.0001));
    });

    test('百分制 90 分正好落在 90-100 段，89 落在 80-89 段', () {
      final stats = GradeStats.fromGrades([
        _grade(credit: '1', score: '90'),
        _grade(credit: '1', score: '89'),
      ]);

      _expectBin(stats, 0, 1, 1);
      _expectBin(stats, 1, 1, 1);
    });
  });

  group('等级成绩', () {
    test('优秀 / 良好 / 及格 / 不及格 映射到百分制并计入分布', () {
      final stats = GradeStats.fromGrades([
        _grade(credit: '3', score: '优秀'),
        _grade(credit: '2', score: '良好'),
        _grade(credit: '1', score: '及格'),
        _grade(credit: '2', score: '不及格'),
      ]);

      expect(stats.courseCount, 4);
      expect(stats.totalCredits, closeTo(8, 0.0001));
      // 优秀 95 / 良好 85 / 及格 65 算通过，不及格（50）不算
      expect(stats.earnedCredits, closeTo(6, 0.0001));
      expect(stats.failedCount, 1);
      expect(stats.failedCredits, closeTo(2, 0.0001));
      expect(stats.hasNumericScore, isTrue);
      expect(stats.weightedScore, closeTo(620 / 8, 0.0001));
      expect(stats.averageScore, closeTo(295 / 4, 0.0001));

      _expectBin(stats, 0, 1, 3); // 95
      _expectBin(stats, 1, 1, 2); // 85
      _expectBin(stats, 2, 0, 0);
      _expectBin(stats, 3, 1, 1); // 65
      _expectBin(stats, 4, 1, 2); // 50
    });

    test('字母等级大小写不敏感', () {
      final stats = GradeStats.fromGrades([
        _grade(credit: '1', score: 'a'),
        _grade(credit: '1', score: 'B'),
        _grade(credit: '1', score: 'c'),
        _grade(credit: '1', score: 'D'),
        _grade(credit: '1', score: 'f'),
      ]);

      expect(stats.hasNumericScore, isTrue);
      expect(stats.weightedScore, closeTo((95 + 85 + 75 + 65 + 50) / 5, 0.0001));
      expect(stats.failedCount, 1); // 只有 F(50) 不及格
      expect(stats.failedCredits, closeTo(1, 0.0001));
    });
  });

  group('脏数据容错', () {
    test('缺学分 / 学分非数字 / 化学分：只影响统计口径，不抛异常', () {
      final stats = GradeStats.fromGrades([
        _grade(credit: '3', score: '80'),
        _grade(credit: '', score: '90'),
        _grade(credit: 'abc', score: '70'),
        _grade(credit: '2.5', score: '--'), // 成绩解析不出：只计门数和学分
        _grade(credit: '-2', score: '85'), // 负学分按 0 计
      ]);

      expect(stats.courseCount, 5);
      // 3 + 0 + 0 + 2.5 + 0
      expect(stats.totalCredits, closeTo(5.5, 0.0001));
      expect(stats.hasNumericScore, isTrue);
      // 只有 80 分那门有正学分 → 加权就是 80
      expect(stats.weightedScore, closeTo(80, 0.0001));
      // 算术平均：80 / 90 / 70 / 85 四门
      expect(stats.averageScore, closeTo(325 / 4, 0.0001));
      // 已获学分只算有正学分的课：3（80 分）；90/70 学分是 0，85 学分是 -2 → 0
      expect(stats.earnedCredits, closeTo(3, 0.0001));
      _expectBin(stats, 0, 1, 0); // 90
      _expectBin(stats, 1, 2, 3); // 80 + 85（85 学分被忽略）
      _expectBin(stats, 2, 1, 0); // 70
      expect(stats.bins.length, 5);
    });

    test('成绩全是 NaN / 乱码时只计门数与总学分，平均分归 0', () {
      final stats = GradeStats.fromGrades([
        _grade(credit: '3', score: 'NaN'),
        _grade(credit: '2', score: '暂无'),
        _grade(credit: 'NaN', score: '--'),
        _grade(credit: '4', gpa: 'Infinity'),
      ]);

      expect(stats.courseCount, 4);
      // 3 + 2 + NaN(按 0 计) + 4
      expect(stats.totalCredits, closeTo(9, 0.0001));
      expect(stats.earnedCredits, 0);
      expect(stats.failedCount, 0);
      expect(stats.failedCredits, 0);
      expect(stats.hasNumericScore, isFalse);
      expect(stats.hasGpa, isFalse);
      expect(stats.weightedScore, 0);
      expect(stats.averageScore, 0);
      expect(stats.bins.length, 5);
      for (final bin in stats.bins) {
        expect(bin.count, 0);
        expect(bin.credits, 0);
      }
    });

    test('0 分 / 负分算不及格，进 <60 段', () {
      final stats = GradeStats.fromGrades([
        _grade(credit: '2', score: '0'),
        _grade(credit: '3', score: '-5'),
      ]);

      expect(stats.failedCount, 2);
      expect(stats.failedCredits, closeTo(5, 0.0001));
      expect(stats.hasNumericScore, isTrue);
      _expectBin(stats, 4, 2, 5);
    });
  });

  group('只有绩点（缺分数）', () {
    test('绩点 >= 1.0 算及格，< 1.0 算不及格；不参与平均分与分布', () {
      final stats = GradeStats.fromGrades([
        _grade(name: 'A', credit: '2', gpa: '3.6'),
        _grade(name: 'B', credit: '1', gpa: '0.8'),
        _grade(name: 'C', credit: '3'), // 分数、绩点都没有
      ]);

      expect(stats.courseCount, 3);
      expect(stats.totalCredits, closeTo(6, 0.0001));
      expect(stats.earnedCredits, closeTo(2, 0.0001));
      expect(stats.failedCount, 1);
      expect(stats.failedCredits, closeTo(1, 0.0001));

      expect(stats.hasNumericScore, isFalse);
      expect(stats.weightedScore, 0);
      expect(stats.averageScore, 0);
      for (final bin in stats.bins) {
        expect(bin.count, 0);
      }

      expect(stats.hasGpa, isTrue);
      // (3.6*2 + 0.8*1) / (2 + 1)，没有学分那门不进加权
      expect(stats.weightedGpa, closeTo(8 / 3, 0.0001));
    });

    test('绩点只统计有正学分的课程；全都缺学分时 hasGpa=false', () {
      final stats = GradeStats.fromGrades([
        _grade(gpa: '4.0'),
        _grade(credit: '0', gpa: '3.0'),
        _grade(credit: 'abc', gpa: '2.0'),
      ]);

      expect(stats.hasGpa, isFalse);
      expect(stats.weightedGpa, 0);
      expect(stats.totalCredits, 0);
      expect(stats.courseCount, 3);
    });
  });

  group('分布与及格汇总', () {
    test('五个段位的门数和学分分别正确', () {
      final stats = GradeStats.fromGrades([
        _grade(credit: '4', score: '95'),
        _grade(credit: '3', score: '90'),
        _grade(credit: '2', score: '85'),
        _grade(credit: '1', score: '80'),
        _grade(credit: '1', score: '70'),
        _grade(credit: '2', score: '60'),
        _grade(credit: '3', score: '59'),
      ]);

      expect(stats.bins.length, 5);
      expect(stats.bins.map((b) => b.label).toList(),
          ['90-100', '80-89', '70-79', '60-69', '<60']);
      _expectBin(stats, 0, 2, 7);
      _expectBin(stats, 1, 2, 3);
      _expectBin(stats, 2, 1, 1);
      _expectBin(stats, 3, 1, 2);
      _expectBin(stats, 4, 1, 3);
      expect(stats.totalCredits, closeTo(16, 0.0001));
      expect(stats.earnedCredits, closeTo(13, 0.0001));
      expect(stats.failedCount, 1);
      expect(stats.failedCredits, closeTo(3, 0.0001));
    });

    test('all 及格时 failedCount / failedCredits 都是 0', () {
      final stats = GradeStats.fromGrades([
        _grade(credit: '4', score: '88'),
        _grade(credit: '3', score: '优秀'),
      ]);

      expect(stats.failedCount, 0);
      expect(stats.failedCredits, 0);
      expect(stats.earnedCredits, closeTo(7, 0.0001));
    });
  });

  group('空列表', () {
    test('全空列表：全 0，bins 仍是 5 个空段', () {
      final stats = GradeStats.fromGrades(const []);

      expect(stats.courseCount, 0);
      expect(stats.totalCredits, 0);
      expect(stats.earnedCredits, 0);
      expect(stats.weightedGpa, 0);
      expect(stats.weightedScore, 0);
      expect(stats.averageScore, 0);
      expect(stats.failedCount, 0);
      expect(stats.failedCredits, 0);
      expect(stats.hasNumericScore, isFalse);
      expect(stats.hasGpa, isFalse);
      expect(stats.bins.length, 5);
      for (final bin in stats.bins) {
        expect(bin.count, 0);
        expect(bin.credits, 0);
      }
    });
  });

  group('parseScore', () {
    test('数字 / 带空白 / 等级 / 无法解析', () {
      expect(parseScore('92'), closeTo(92, 0.0001));
      expect(parseScore(' 92.5 '), closeTo(92.5, 0.0001));
      expect(parseScore('优秀'), closeTo(95, 0.0001));
      expect(parseScore('优'), closeTo(95, 0.0001));
      expect(parseScore('良好'), closeTo(85, 0.0001));
      expect(parseScore('中等'), closeTo(75, 0.0001));
      expect(parseScore('及格'), closeTo(65, 0.0001));
      expect(parseScore('合格'), closeTo(65, 0.0001));
      expect(parseScore('通过'), closeTo(65, 0.0001));
      expect(parseScore('不及格'), closeTo(50, 0.0001));
      expect(parseScore('不合格'), closeTo(50, 0.0001));
      expect(parseScore('不通过'), closeTo(50, 0.0001));
      expect(parseScore('A'), closeTo(95, 0.0001));
      expect(parseScore('b'), closeTo(85, 0.0001));
      expect(parseScore(' 良好 '), closeTo(85, 0.0001));

      expect(parseScore('--'), isNull);
      expect(parseScore(''), isNull);
      expect(parseScore('   '), isNull);
      expect(parseScore('暂无'), isNull);
      expect(parseScore('NaN'), isNull);
    });
  });

  group('parseNumber', () {
    test('数字 / 负数 / 非数字', () {
      expect(parseNumber('4.5'), closeTo(4.5, 0.0001));
      expect(parseNumber('2'), closeTo(2, 0.0001));
      expect(parseNumber(' 3.0 '), closeTo(3, 0.0001));
      expect(parseNumber('-2'), closeTo(-2, 0.0001));

      expect(parseNumber('暂无'), isNull);
      expect(parseNumber(''), isNull);
      expect(parseNumber('NaN'), isNull);
      expect(parseNumber('Infinity'), isNull);
    });
  });
}
