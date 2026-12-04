import 'package:flutter_test/flutter_test.dart';
import 'package:ntu_assistant/data/course.dart';
import 'package:ntu_assistant/schools/ntu/ntu_models.dart';
import 'package:ntu_assistant/schools/ntu/zcd_parser.dart';

void main() {
  // 各类 zcd 写法的期望掩码，先写死便于对照（bit0 = 第 1 周）。
  // 7-14 周：bit6..bit13 → 2^6 + 2^7 + ... + 2^13 = 16320
  const int mask7to14 = 16320;
  // 1-16 周(单)：1,3,...,15 → 1 + 4 + 16 + ... + 16384 = 21845 (0x5555)
  const int maskOdd1to15 = 21845;
  // 1-16 周(双)：2,4,...,16 → 2 + 8 + ... + 32768 = 43690 (0xAAAA)
  const int maskEven2to16 = 43690;

  group('基础格式', () {
    test('7-14周：连续区间映射到 bit6..bit13', () {
      final p = WeekPattern.parse('7-14周');

      expect(p.weeks, [7, 8, 9, 10, 11, 12, 13, 14]);
      expect(p.count, 8);
      expect(p.isEmpty, isFalse);
      expect(p.mask, mask7to14);
      // 明确断言位：第 13 周 → (mask >> 12) & 1 == 1
      expect((p.mask >> 12) & 1, 1);
      expect((p.mask >> 6) & 1, 1); // 第 7 周
      expect((p.mask >> 5) & 1, 0); // 第 6 周不在
      expect((p.mask >> 14) & 1, 0); // 第 15 周不在
      expect(p.contains(7), isTrue);
      expect(p.contains(14), isTrue);
      expect(p.contains(6), isFalse);
      expect(p.contains(15), isFalse);
      expect(p.parity, WeekParity.every);
      expect(p.toDisplay(), '第7-14周');
    });

    test('第18周：只有第 18 周，parity 为 even', () {
      final p = WeekPattern.parse('第18周');

      expect(p.weeks, [18]);
      expect(p.count, 1);
      expect(p.mask, 1 << 17);
      expect((p.mask >> 17) & 1, 1); // 第 18 周
      expect((p.mask >> 16) & 1, 0); // 第 17 周不在
      expect(p.contains(18), isTrue);
      expect(p.contains(17), isFalse);
      expect(p.parity, WeekParity.even);
      expect(p.toDisplay(), '第18周'); // 只有一周时不加（双）后缀
    });

    test('6周,15周：逗号分隔两段，顺序无关', () {
      final p = WeekPattern.parse('6周,15周');

      expect(p.weeks, [6, 15]);
      expect(p.count, 2);
      expect(p.mask, (1 << 5) | (1 << 14));
      expect((p.mask >> 5) & 1, 1); // 第 6 周
      expect((p.mask >> 14) & 1, 1); // 第 15 周
      expect(p.contains(6), isTrue);
      expect(p.contains(15), isTrue);
      // 6 偶、15 奇 → 不是单/双
      expect(p.parity, WeekParity.every);
      expect(p.toDisplay(), '第6、15周');
      // 顺序不影响结果
      expect(WeekPattern.parse('15周,6周').mask, p.mask);
    });

    test('中文逗号「，」与顿号「、」也能当分隔符', () {
      expect(WeekPattern.parse('6，15周').weeks, [6, 15]);
      expect(WeekPattern.parse('6、15周').weeks, [6, 15]);
      expect(WeekPattern.parse('1，3、5周').mask, 0x15);
      expect(WeekPattern.parse('6，15周').toDisplay(), '第6、15周');
    });

    test('3-4周：短连续区间', () {
      final p = WeekPattern.parse('3-4周');

      expect(p.weeks, [3, 4]);
      expect(p.mask, (1 << 2) | (1 << 3));
      expect((p.mask >> 2) & 1, 1);
      expect((p.mask >> 3) & 1, 1);
      expect((p.mask >> 1) & 1, 0);
      expect(p.parity, WeekParity.every);
      expect(p.toDisplay(), '第3-4周');
    });

    test('没有「周」字也能解析（1-8）', () {
      final p = WeekPattern.parse('1-8');

      expect(p.weeks, [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(p.count, 8);
      expect(p.mask, 255); // bit0..bit7
      expect(p.toDisplay(), '第1-8周');
    });

    test('各种区间符等价：- — – ~ ～ － 至 到', () {
      const variants = [
        '7-14周',
        '7—14周', // em dash
        '7–14周', // en dash
        '7~14周',
        '7～14周', // 全角波浪号
        '7－14周', // 全角连字符
        '7至14周',
        '7到14周',
      ];
      for (final raw in variants) {
        expect(
          WeekPattern.parse(raw).mask,
          mask7to14,
          reason: '区间符解析失败: $raw',
        );
      }
    });

    test('前后空格 / 全角空格 / 全角数字都能解析', () {
      expect(WeekPattern.parse('  第 7 - 14 周  ').mask, mask7to14);
      expect(WeekPattern.parse('\u3000第7-14周\u3000').mask, mask7to14);
      expect(WeekPattern.parse('\u30001-16周(单)\u3000').mask, maskOdd1to15);
      // 「第」「周」是计量词，写在区间两端也不能把区间拆成两个单周
      expect(WeekPattern.parse('第1周至第8周').weeks, [1, 2, 3, 4, 5, 6, 7, 8]);
      // 全角数字 + 全角连字符：１－８ → 1-8
      expect(WeekPattern.parse('１－８周').weeks, [1, 2, 3, 4, 5, 6, 7, 8]);
    });

    test('1,3,5周：逗号列举，parity 为 odd', () {
      final p = WeekPattern.parse('1,3,5周');

      expect(p.weeks, [1, 3, 5]);
      expect(p.count, 3);
      expect(p.mask, 0x15); // 1 + 4 + 16
      expect((p.mask >> 0) & 1, 1);
      expect((p.mask >> 2) & 1, 1);
      expect((p.mask >> 1) & 1, 0);
      expect(p.parity, WeekParity.odd);
      expect(p.toDisplay(), '第1-5周（单）');
    });
  });

  group('单双周', () {
    test('1-16周(单)：只保留奇数周', () {
      final p = WeekPattern.parse('1-16周(单)');

      expect(p.weeks, [1, 3, 5, 7, 9, 11, 13, 15]);
      expect(p.count, 8);
      expect(p.mask, maskOdd1to15);
      expect((p.mask >> 0) & 1, 1); // 第 1 周
      expect((p.mask >> 1) & 1, 0); // 第 2 周被过滤
      expect((p.mask >> 14) & 1, 1); // 第 15 周
      expect((p.mask >> 15) & 1, 0); // 第 16 周被过滤
      expect(p.contains(2), isFalse);
      expect(p.contains(16), isFalse);
      expect(p.parity, WeekParity.odd);
      expect(p.toDisplay(), '第1-15周（单）');
      // 带「第」字时结果一致
      expect(WeekPattern.parse('第1-16周(单)').mask, p.mask);
    });

    test('1-16周（双）：全角括号 + 只保留偶数周', () {
      final p = WeekPattern.parse('1-16周（双）');

      expect(p.weeks, [2, 4, 6, 8, 10, 12, 14, 16]);
      expect(p.mask, maskEven2to16);
      expect((p.mask >> 1) & 1, 1); // 第 2 周
      expect((p.mask >> 0) & 1, 0); // 第 1 周被过滤
      expect((p.mask >> 15) & 1, 1); // 第 16 周
      expect(p.contains(1), isFalse);
      expect(p.parity, WeekParity.even);
      expect(p.toDisplay(), '第2-16周（双）');
    });

    test('3-4周(单)：奇偶过滤后只剩第 3 周', () {
      final p = WeekPattern.parse('3-4周(单)');

      expect(p.weeks, [3]);
      expect(p.count, 1);
      expect(p.contains(4), isFalse); // 4 是偶数周，被（单）过滤
      expect(p.parity, WeekParity.odd);
      // 只剩一周时不追加（单）后缀，与「第18周」的显示规则一致
      expect(p.toDisplay(), '第3周');
    });

    test('3-7周(单)：多周按步长 2 压缩区间', () {
      final p = WeekPattern.parse('3-7周(单)');

      expect(p.weeks, [3, 5, 7]);
      expect(p.parity, WeekParity.odd);
      expect(p.toDisplay(), '第3-7周（单）');
    });

    test('单双周标记表示每周都上，不能误判成 odd', () {
      final p = WeekPattern.parse('1-4周(单双周)');

      expect(p.weeks, [1, 2, 3, 4]);
      expect(p.parity, WeekParity.every);
    });
  });

  group('容错与越界', () {
    test('空串 / 纯空白 → 空 pattern，不抛异常', () {
      for (final raw in ['', '   ', '\u3000\u3000']) {
        final p = WeekPattern.parse(raw);
        expect(p.isEmpty, isTrue, reason: '输入 "$raw" 应为空 pattern');
        expect(p.mask, 0);
        expect(p.count, 0);
        expect(p.weeks, isEmpty);
        expect(p.parity, WeekParity.every);
        expect(p.toDisplay(), '');
        expect(p.contains(1), isFalse);
      }
    });

    test('乱码 / 只有标记没有周次 → 空 pattern', () {
      for (final raw in ['abc', '周', '、、,', '(单)', '－', '第周']) {
        expect(
          WeekPattern.parse(raw).isEmpty,
          isTrue,
          reason: '乱码 "$raw" 应返回空 pattern',
        );
      }
    });

    test('非法片段跳过，合法片段保留', () {
      final p = WeekPattern.parse('1-4周, abc, 9周');

      expect(p.weeks, [1, 2, 3, 4, 9]);
      expect(p.count, 5);
      expect(p.contains(5), isFalse);
    });

    test('数字越界 clamp 到 1..totalWeeks（默认 19）', () {
      expect(WeekPattern.parse('0周').weeks, [1]);
      expect(WeekPattern.parse('0-3周').weeks, [1, 2, 3]);
      expect(WeekPattern.parse('25周').weeks, [19]);
      expect(WeekPattern.parse('17-25周').weeks, [17, 18, 19]);
      expect(WeekPattern.parse('17-25周').count, 3);
    });

    test('自定义 totalWeeks', () {
      expect(
        WeekPattern.parse('1-25', totalWeeks: 20).weeks,
        List<int>.generate(20, (i) => i + 1),
      );
      expect(WeekPattern.parse('1-25', totalWeeks: 30).count, 25);
      expect(WeekPattern.parse('20周', totalWeeks: 18).weeks, [18]);
      // 超出 totalWeeks 的位不计入，contains 也按 totalWeeks 截断
      final p = WeekPattern.parse('19周', totalWeeks: 18);
      expect(p.contains(19), isFalse);
      expect(p.contains(18), isTrue);
    });

    test('totalWeeks 非法（< 1）→ 空 pattern', () {
      final p = WeekPattern.parse('3周', totalWeeks: 0);
      expect(p.isEmpty, isTrue);
      expect(p.mask, 0);
      expect(p.totalWeeks, 0);
    });

    test('倒序区间（14-7）按升序容错', () {
      final p = WeekPattern.parse('14-7周');

      expect(p.weeks, [7, 8, 9, 10, 11, 12, 13, 14]);
      expect(p.mask, mask7to14);
    });
  });

  group('mask / 公开 API', () {
    test('maskOfWeek：第 n 周 → 1 << (n-1)，非法周次返回 0', () {
      expect(WeekPattern.maskOfWeek(1), 1);
      expect(WeekPattern.maskOfWeek(13), 4096); // 1 << 12，与文档 §3 的空教室示例一致
      expect(WeekPattern.maskOfWeek(18), 1 << 17);
      expect(WeekPattern.maskOfWeek(19), 1 << 18);
      expect(WeekPattern.maskOfWeek(0), 0);
      expect(WeekPattern.maskOfWeek(-3), 0);
      expect(WeekPattern.maskOfWeek(33), 0);
    });

    test('直接构造 WeekPattern：位与 totalWeeks 截断', () {
      const p = WeekPattern(1 << 12);
      expect(p.contains(13), isTrue);
      expect(p.contains(12), isFalse);
      expect(p.weeks, [13]);
      expect(p.count, 1);
      expect(p.isEmpty, isFalse);

      expect(const WeekPattern(0).isEmpty, isTrue);
      expect(const WeekPattern(0).count, 0);
      expect(const WeekPattern(0).weeks, isEmpty);
      expect(const WeekPattern(0).toDisplay(), '');

      // 第 20 周超出默认 19 周，构造时应被忽略
      expect(const WeekPattern(1 << 19).isEmpty, isTrue);
      expect(const WeekPattern(1 << 19).contains(20), isFalse);
    });

    test('parity 反推：全奇 → odd，全偶 → even，混合/空 → every', () {
      expect(const WeekPattern(0).parity, WeekParity.every);

      final oddMask =
          WeekPattern.maskOfWeek(3) | WeekPattern.maskOfWeek(5);
      expect(WeekPattern(oddMask).parity, WeekParity.odd);

      final evenMask =
          WeekPattern.maskOfWeek(2) | WeekPattern.maskOfWeek(4);
      expect(WeekPattern(evenMask).parity, WeekParity.even);

      final mixedMask =
          WeekPattern.maskOfWeek(2) | WeekPattern.maskOfWeek(3);
      expect(WeekPattern(mixedMask).parity, WeekParity.every);

      expect(WeekPattern.parse('第7周').parity, WeekParity.odd);
      expect(WeekPattern.parse('第18周').parity, WeekParity.even);
    });

    test('toDisplay 多段区间：第2-4、8、10-12周', () {
      final p = WeekPattern.parse('2-4,8,10-12周');

      expect(p.weeks, [2, 3, 4, 8, 10, 11, 12]);
      expect(p.count, 7);
      expect(p.toDisplay(), '第2-4、8、10-12周');
    });

    test('与 CourseBlock.activeIn 的位约定一致', () {
      final p = WeekPattern.parse('7-14周');
      final block = CourseBlock(
        id: 'test',
        name: '测试课',
        teacher: '某老师',
        room: 'JX3-4-101',
        campus: '啬园',
        day: 1,
        startSection: 1,
        endSection: 2,
        weekMask: p.mask,
      );

      expect(block.activeIn(7), isTrue);
      expect(block.activeIn(13), isTrue);
      expect(block.activeIn(6), isFalse);
      expect(block.activeIn(15), isFalse);
    });
  });

  // ntu_models 只依赖 course.dart + zcd_parser.dart（不依赖 http），所以这组测试
  // 在 `flutter pub get` 之前也能单独跑起来，覆盖 §2.2 / §3 的字段映射。
  group('ntu_models 字段映射', () {
    test('kbList 条目 → CourseBlock（jcs 优先、校区去「校区」后缀）', () {
      final dto = NtuCourseDto.fromJson(<String, dynamic>{
        'kcmc': '高等数学A（一）',
        'kch': '100001',
        'kch_id': '100001',
        'jxbmc': '高等数学A（一）-0047',
        'xm': '陈老师',
        'cdmc': 'JX3-4-103',
        'lh': '7-8号教学楼',
        'xqj': '1',
        'jc': '4-5节',
        'jcs': '4-5',
        'jcor': '6-8',
        'zcd': '7-14周',
        'xqmc': '啬园校区',
      });

      final block = dto.toCourseBlock();

      expect(block.day, 1);
      expect(block.startSection, 4); // jcs「4-5」优先于 jcor「6-8」
      expect(block.endSection, 5);
      expect(block.name, '高等数学A（一）');
      expect(block.teacher, '陈老师');
      expect(block.room, 'JX3-4-103');
      // 详情页自己拼「校区」二字，模型里必须是短名，否则显示「啬园校区校区」
      expect(block.campus, '啬园');
      expect(block.weekMask, mask7to14);
      expect(block.activeIn(7), isTrue);
      expect(block.activeIn(6), isFalse);
    });

    test('缺 jcs/jc 时用 jcor 兜底；缺教师/教室用占位', () {
      final dto = NtuCourseDto.fromJson(<String, dynamic>{
        'kcmc': '大学物理（一）',
        'xqj': '3',
        'jcor': '6-8',
        'zcd': '第18周',
        'lh': '教学9号楼',
      });

      final block = dto.toCourseBlock();

      expect(block.day, 3);
      expect(block.startSection, 6);
      expect(block.endSection, 8);
      expect(block.teacher, '—');
      expect(block.room, '教学9号楼');
      expect(block.campus, '啬园');
      expect(block.weekMask, 1 << 17);
    });

    test('空教室 items → NtuEmptyRoomItem（sfkjy=否、bz 原样、座位数字）', () {
      final item = NtuEmptyRoomItem.fromJson(<String, dynamic>{
        'cdbh': '0228',
        'cdmc': 'JX08-205',
        'jxlmc': '教学8号楼',
        'cdlbmc': '多媒体教室',
        'xqmc': '啬园校区',
        'zws': '111',
        'kszws1': '56',
        'bz': '已被后勤收走2024.06',
        'sfkjy': '否',
      });

      expect(item.roomNo, '0228');
      expect(item.roomName, 'JX08-205');
      expect(item.buildingName, '教学8号楼');
      expect(item.typeName, '多媒体教室');
      expect(item.seats, 111);
      expect(item.freeSeats, 56);
      expect(item.note, '已被后勤收走2024.06');
      expect(item.campus, '啬园');
      expect(item.canBorrow, isFalse);
    });
  });
}
