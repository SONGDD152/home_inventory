// V4.5.2（+51）周报/月报/年报专项锁：
//  ① 周期边界纯函数（周=周一起、月=自然月、年=自然年）；
//  ② 周期标题/文件名键（日报旧格式不变）；
//  ③ UI 四周期切换 + 保存 key 隔离 + 导出带周期（源码级锁）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:home_inventory/data/daily_report_service.dart';

/// 剥行注释读源码。
String _readCode(String path) => File(path)
    .readAsStringSync()
    .split('\n')
    .where((l) => !l.trimLeft().startsWith('//'))
    .join('\n');

void main() {
  group('V74-+51 周期边界纯函数', () {
    test('① 周边界=周一起 7 天（跨月/跨年也对）', () {
      // 2026-12-01 是周二 → 周一=11-30，周日=12-06。
      final w = DailyReportService.periodRange(
          ReportPeriod.week, DateTime(2026, 12, 1));
      expect(w[0], DateTime(2026, 11, 30));
      expect(w[1], DateTime(2026, 12, 7));
      // 周一当天 → 起点即当天。
      final m = DailyReportService.periodRange(
          ReportPeriod.week, DateTime(2026, 11, 30));
      expect(m[0], DateTime(2026, 11, 30));
      expect(m[1], DateTime(2026, 12, 7));
      // 跨年那周（2027-01-01 周五 → 周一=2026-12-28）。
      final y = DailyReportService.periodRange(
          ReportPeriod.week, DateTime(2027, 1, 1));
      expect(y[0], DateTime(2026, 12, 28));
      expect(y[1], DateTime(2027, 1, 4));
    });

    test('② 月/年边界=自然月、自然年', () {
      final mo = DailyReportService.periodRange(
          ReportPeriod.month, DateTime(2026, 2, 14));
      expect(mo[0], DateTime(2026, 2));
      expect(mo[1], DateTime(2026, 3));
      final leap = DailyReportService.periodRange(
          ReportPeriod.month, DateTime(2028, 2, 29)); // 闰年
      expect(leap[1], DateTime(2028, 3));
      final yr = DailyReportService.periodRange(
          ReportPeriod.year, DateTime(2026, 8, 3));
      expect(yr[0], DateTime(2026));
      expect(yr[1], DateTime(2027));
      final day = DailyReportService.periodRange(
          ReportPeriod.day, DateTime(2026, 12, 1, 15, 30));
      expect(day[0], DateTime(2026, 12, 1));
      expect(day[1], DateTime(2026, 12, 2));
    });

    test('③ 日报标题/文件名旧格式不变；周期标题带区间', () {
      expect(DailyReportService.periodTitle(ReportPeriod.day, DateTime(2026, 12, 1)),
          '小本本日报 · 2026-12-01');
      expect(DailyReportService.periodFileStamp(ReportPeriod.day, DateTime(2026, 12, 1)),
          '2026-12-01');
      final wt = DailyReportService.periodTitle(
          ReportPeriod.week, DateTime(2026, 12, 1));
      expect(wt, contains('小本本周报'));
      expect(wt, contains('2026-W49'));
      expect(wt, contains('2026-11-30~2026-12-06'));
      expect(DailyReportService.periodFileStamp(
          ReportPeriod.week, DateTime(2026, 12, 1)), '2026-W49');
      expect(DailyReportService.periodFileStamp(
          ReportPeriod.month, DateTime(2026, 12, 1)), '2026-12');
      expect(DailyReportService.periodFileStamp(
          ReportPeriod.year, DateTime(2026, 12, 1)), '2026');
      expect(DailyReportService.periodLabel(ReportPeriod.week), '周报');
      expect(DailyReportService.periodLabel(ReportPeriod.month), '月报');
      expect(DailyReportService.periodLabel(ReportPeriod.year), '年报');
      expect(DailyReportService.allPeriods.length, 4);
    });
  });

  group('V74-+51 周期汇总服务（源码级锁）', () {
    test('④ buildPeriodContent 按周期区间聚合四段 + 仓储动态 + 账目快照 + 知识', () {
      final src = _readCode('lib/data/daily_report_service.dart');
      expect(src.contains('Future<String> buildPeriodContent('), isTrue);
      expect(src.contains('dynamicsInRange(start, end)'), isTrue);
      // 四段按区间聚合（doneAt 落在区间内）。
      expect(src.contains('i.doneAt! >= startMs &&\n            i.doneAt! < endMs'),
          isTrue);
      // 账目快照标注「当前」（数据层不存历史快照）。
      expect(src.contains("buffer.writeln('六、账目快照（当前）：')"), isTrue);
      // 知识段取区间内 learned_at，作第七段有则显示。
      expect(src.contains('_knowledgeSectionLinesInRange(start, end)'), isTrue);
      expect(src.contains("buffer.writeln('七、本周期学习：')"), isTrue);
      // 仓储动态复用日报口径（唯一实现，避免两处漂移）。
      expect(src.contains('Future<List<String>> dynamicsInRange('), isTrue);
    });

    test('⑤ 导出带周期参数（md/docx），日报默认行为不变', () {
      final src = _readCode('lib/data/daily_report_service.dart');
      expect(src.contains('Future<Uint8List> buildMarkdown(DateTime date,\n      {ReportPeriod period = ReportPeriod.day})'),
          isTrue);
      expect(src.contains('Future<Uint8List> buildDocx(DateTime date,\n      {ReportPeriod period = ReportPeriod.day})'),
          isTrue);
      expect(src.contains('period == ReportPeriod.day\n        ? await buildContent(date)\n        : await buildPeriodContent(period, date)'),
          isTrue);
      expect(src.contains('if (period != ReportPeriod.day) return _buildPeriodDocx(period, date);'),
          isTrue);
      // 未完成 `!!` 行在周期 docx 里仍标红。
      expect(src.contains('DocxLine(raw.substring(2), red: true)'), isTrue);
    });
  });

  group('V74-+51 日报页周期切换（源码级锁）', () {
    test('⑥ 四个 chip 切换 + 保存 key 隔离 + 周期标签 + 导出文件名', () {
      final ui = _readCode('lib/ui/daily_report_page.dart');
      expect(ui.contains('ReportPeriod _period = ReportPeriod.day;'), isTrue);
      expect(ui.contains('for (final p in DailyReportService.allPeriods)'),
          isTrue);
      expect(ui.contains("Key('report_period_\${p.name}')"), isTrue);
      expect(ui.contains('Future<void> _switchPeriod(ReportPeriod p) async'),
          isTrue);
      // 保存 key 带周期前缀，互不覆盖也不覆盖日报。
      for (final k in <String>['day', 'week', 'month', 'year']) {
        expect(ui.contains('ReportPeriod.$k =>'), isTrue, reason: '$k 周期 key');
      }
      expect(ui.contains("'week:\$day'"), isTrue);
      expect(ui.contains("'month:\$day'"), isTrue);
      expect(ui.contains("'year:\$day'"), isTrue);
      // 加载按周期取内容。
      expect(ui.contains('await widget.service.buildPeriodContent(_period, _date)'),
          isTrue);
      // 文件名：日报旧格式 + 周期键（统一走 _fileName + periodFileStamp）。
      expect(ui.contains("String _fileName(DateTime date, String ext)"), isTrue);
      expect(ui.contains("'小本本\$label-\$stamp.\$ext'"), isTrue);
      expect(ui.contains('DailyReportService.periodFileStamp(_period, date)'),
          isTrue);
      // 旧交互不丢（+43 教训）。
      expect(ui.contains("Key('report_save')"), isTrue);
      expect(ui.contains("Key('report_export_md')"), isTrue);
      expect(ui.contains("Key('report_export_docx')"), isTrue);
      expect(ui.contains("Key('report_pick_date')"), isTrue);
    });
  });
}
