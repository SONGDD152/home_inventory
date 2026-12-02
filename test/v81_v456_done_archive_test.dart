// V4.5.6（+55）催办区完成日归档专项测试（PM 回执）。
//
// PM 验收重点：
// ① 勾选完成记完成时间（doneAt 已实现）——完成当天仍显示「已完成」态；
// ② 判定口径「完成日期 ≠ 今天即隐藏」——跨自然日 0 点静默移出催办区；
// ③ 未完成逾期项不受影响，继续显示、继续累计逾期天数；
// ④ 移出的项不是删除，进「已完成归档」——日报页按日期查，日报完成量不变；
// ⑤ 当天误勾可取消（toggleCycle done→pending 既有），隔天只留查看。
//
// 口径测试走纯 Dart（TodoAgenda.isInAgenda 无 IO），UI/归档走源码级锁
// （剥行注释），不碰真库与 path_provider，零回归风险。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:home_inventory/data/todo_state.dart';
import 'package:home_inventory/domain/todo_agenda.dart';

/// 剥行注释的源码级锁（与 v76/v80 同源）。
String codeOnly(String path) => File(path)
    .readAsLinesSync()
    .where((l) => !l.trimLeft().startsWith('//'))
    .join('\n');

void main() {
  final today = DateTime(2026, 12, 2, 13, 0);
  final todayDone = DateTime(2026, 12, 2, 9, 30);
  final yesterdayDone = DateTime(2026, 12, 1, 20, 0);
  final tomorrowDone = DateTime(2026, 12, 3, 9, 0);

  group('V81-+55 完成日归档：催办区过滤口径', () {
    test('① 完成当天 → 仍进催办区（已完成态：删除线/灰显/绿勾）', () {
      expect(
        TodoAgenda.isInAgenda(
          sourceDueAt: yesterdayDone.millisecondsSinceEpoch,
          nextDueAt: null,
          doneAt: todayDone.millisecondsSinceEpoch,
          date: today,
        ),
        isTrue,
        reason: '完成日期 == 判定日 → 留，显示已完成态',
      );
    });

    test('② 昨天完成 → 今天隐藏（跨自然日静默移出）', () {
      expect(
        TodoAgenda.isInAgenda(
          sourceDueAt: yesterdayDone.millisecondsSinceEpoch,
          nextDueAt: null,
          doneAt: yesterdayDone.millisecondsSinceEpoch,
          date: today,
        ),
        isFalse,
        reason: '完成日期 != 判定日 → 隐藏',
      );
    });

    test('③ 完成时间落在未来 → 今天也隐藏（口径收紧为 !=，补旧 < 边界）', () {
      expect(
        TodoAgenda.isInAgenda(
          sourceDueAt: yesterdayDone.millisecondsSinceEpoch,
          nextDueAt: null,
          doneAt: tomorrowDone.millisecondsSinceEpoch,
          date: today,
        ),
        isFalse,
        reason: 'PM 口径「完成日期 ≠ 今天即隐藏」，未来完成日也要挡',
      );
    });

    test('④ 未完成逾期项 → 仍进催办区（逾期天数继续累计）', () {
      expect(
        TodoAgenda.isInAgenda(
          sourceDueAt: yesterdayDone.millisecondsSinceEpoch,
          nextDueAt: null,
          doneAt: null,
          date: today,
        ),
        isTrue,
        reason: 'doneAt=null 不触发完成过滤，逾期留置规则不变',
      );
    });

    test('⑤ 延期项（有 nextDueAt）未完成 → 仍进催办区', () {
      expect(
        TodoAgenda.isInAgenda(
          sourceDueAt: yesterdayDone.millisecondsSinceEpoch,
          nextDueAt: today.millisecondsSinceEpoch,
          doneAt: null,
          date: today,
        ),
        isTrue,
      );
    });

    test('⑥ dateOnly 自然日折算：跨时刻同日归一', () {
      expect(
        TodoAgenda.dateOnly(todayDone.millisecondsSinceEpoch),
        equals(TodoAgenda.dateOnly(today.millisecondsSinceEpoch)),
      );
      expect(
        TodoAgenda.dateOnly(yesterdayDone.millisecondsSinceEpoch),
        isNot(equals(TodoAgenda.dateOnly(today.millisecondsSinceEpoch))),
      );
    });
  });

  group('V81-+55 完成日归档：状态与数据层', () {
    test('⑦ toggleCycle 仍支持当天误勾取消（done → pending）', () {
      expect(TodoStatus.toggleCycle, contains(TodoStatus.done));
      expect(TodoStatus.next(TodoStatus.done), equals(TodoStatus.pending));
      expect(TodoStatus.next(TodoStatus.pending),
          equals(TodoStatus.inProgress));
    });

    test('⑧ 完成时间仍落 doneAt（精确到毫秒，自然日可折）', () {
      const s = TodoState(
        sourceType: TodoSourceType.scheduleReminder,
        sourceId: 7,
        status: TodoStatus.done,
        doneAt: 1764629400000,
        createdAt: 0,
        updatedAt: 0,
      );
      expect(s.isDone, isTrue);
      expect(s.doneAt, isNotNull);
      expect(TodoAgenda.dateOnly(s.doneAt!), isA<int>());
    });
  });

  group('V81-+55 已完成归档：源码级锁', () {
    late String agenda;
    late String service;
    late String reportPage;

    setUpAll(() {
      agenda = codeOnly('lib/domain/todo_agenda.dart');
      service = codeOnly('lib/data/daily_report_service.dart');
      reportPage = codeOnly('lib/ui/daily_report_page.dart');
    });

    test('⑨ 过滤口径用 dateOnly 不相等（完成日 != 今天即隐藏）', () {
      expect(agenda, contains('dateOnly(doneAt) !='));
      expect(agenda, contains('dateOnly(date.millisecondsSinceEpoch)'));
    });

    test('⑩ 归档查询同源 _loadAllItems + dateOnly(doneAt)==date', () {
      expect(service, contains('Future<List<TodoAgendaItem>> loadDoneArchive(DateTime date)'));
      expect(service, contains('final all = await _loadAllItems()'));
      expect(service, contains('TodoAgenda.dateOnly(i.doneAt!) == day'));
      // 完成时间倒序
      expect(service, contains("done.sort((a, b) => (b.doneAt ?? 0).compareTo(a.doneAt ?? 0))"));
    });

    test('⑪ 日报完成段仍独立按 dateOnly(doneAt)==today（完成量不受影响）', () {
      expect(service, contains('TodoAgenda.dateOnly(i.doneAt!) == today'));
    });

    test('⑫ 日报页有归档入口与面板（只读/按日期查/静默）', () {
      expect(reportPage, contains("Key('report_done_archive')"));
      expect(reportPage, contains("Key('done_archive_panel')"));
      expect(reportPage, contains("Key('done_archive_title')"));
      expect(reportPage, contains("Key('done_archive_empty')"));
      expect(reportPage, contains('_loadDoneArchive()'));
      expect(reportPage, contains('widget.service.loadDoneArchive(_date)'));
    });

    test('⑬ 归档面板不提供恢复/勾选写口（PM：嫌复杂就只留查看）', () {
      expect(reportPage, isNot(contains("Key('done_archive_restore")));
      // 归档面板只读展示：无 setTodoStatus / markDone 调用。
      final panel = reportPage.substring(
          reportPage.indexOf('Widget _doneArchivePanel()'),
          reportPage.indexOf('@override', reportPage.indexOf('Widget _doneArchivePanel()')));
      expect(panel, isNot(contains('setTodoStatus')));
      expect(panel, isNot(contains('markDone')));
      expect(panel, isNot(contains('SnackBar')));
    });

    test('⑭ 版号锁 +55', () {
      expect(File('pubspec.yaml').readAsStringSync(), contains('version: 4.5.6+55'));
    });
  });
}
