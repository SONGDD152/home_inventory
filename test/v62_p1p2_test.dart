// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_inventory/data/knowledge_database.dart';
import 'package:home_inventory/domain/backup_archiver.dart';
import 'package:home_inventory/ui/backup_size_hint.dart';
import 'package:home_inventory/ui/data_overview_page.dart';
import 'package:home_inventory/ui/reminder_edit_dialog.dart';
import 'package:home_inventory/ui/text_length_hint.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// V4.4.0（+39）专项：P1 分页/字数提示 + P2 备份大小/数据概况。
/// 纯 Dart fake + 真库（非 widget）混用：widget 测试绝不碰真 ffi 库
/// （FakeAsync 与 isolate 不同步会卡死——V4.1.7 起的台账铁律）。
void main() {
  sqfliteFfiInit();
  int tmpSeq = 0;

  Future<KnowledgeDatabase> newStore() async {
    final dir = await Directory.systemTemp.createTemp('v62_knowledge');
    return KnowledgeDatabase(
      injectedFactory: databaseFactoryFfi,
      injectedPath:
          '${dir.path}/k_${tmpSeq++}_${DateTime.now().microsecondsSinceEpoch}.db',
    );
  }

  Future<void> settle(WidgetTester t) async {
    await t.pumpAndSettle();
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
  }

  // ============ P2-5 备份大小提示 ============

  test('P2-5：备份大小提示——小文件只报 MB，超 50 MB 追加归档建议', () {
    expect(backupSizeHint(2 * 1024 * 1024), contains('当前备份约 2.0 MB'));
    expect(backupSizeHint(2 * 1024 * 1024), isNot(contains('备份较大')));
    final big = backupSizeHint(60 * 1024 * 1024);
    expect(big, contains('当前备份约 60.0 MB'));
    expect(big, contains('备份较大，建议导出 Markdown 归档旧数据'));
    // 边界：正好 50 MB 不触发大文件提示（>50 才触发）。
    expect(backupSizeHint(50 * 1024 * 1024), isNot(contains('备份较大')));
  });

  // ============ P1-4 字数提示 ============

  test('P1-4：2000 字阈值——不截断、只提示（>2000 触发）', () {
    expect(longTextHint('字' * 1999), isNull);
    expect(longTextHint('字' * 2000), isNull);
    expect(longTextHint('字' * 2001), longTextHintText);
  });

  testWidgets('P1-4：提醒备注超 2000 字 → 界面提示，输入不被截断',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ReminderEditDialog())),
    );
    await settle(tester);
    final field = find.byKey(const Key('reminder_detail_field'));
    expect(field, findsOneWidget);
    expect(find.byKey(const Key('reminder_detail_length_hint')), findsNothing);

    await tester.enterText(field, '长' * 2001);
    await settle(tester);
    expect(find.byKey(const Key('reminder_detail_length_hint')),
        findsOneWidget);
    expect(find.text(longTextHintText), findsOneWidget);
    // 红线：不强制截断，PM 自己决定。
    expect((tester.widget(field) as TextField).controller!.text.length, 2001);
  });

  // ============ P1-3 分页：底层查询仍全量 ============

  test('P1-3：searchEntries 默认 50、limit:null 全量（灌 60 条）', () async {
    final store = await newStore();
    final subjects = await store.subjects();
    final literary = subjects.firstWhere((s) => s['title'] == '文学');
    final topicId = await store.addTopic(literary['id'] as int, '分页主题');
    for (var i = 0; i < 60; i++) {
      await store.addEntry(
        topicId,
        title: '高频词条目$i',
        source: '来源$i',
        coreSummary: '高频词核心$i',
      );
    }
    final limited = await store.searchEntries('高频词');
    final all = await store.searchEntries('高频词', limit: null);
    expect(limited.length, 50, reason: '默认口径不变（旧测试零回归）');
    expect(all.length, 60, reason: '搜索红线：仍走全量，UI 层才截 100');
  });

  test('P1-3：searchNodes 默认 20、limit:null 全量', () async {
    final store = await newStore();
    final subjects = await store.subjects();
    final literary = subjects.firstWhere((s) => s['title'] == '文学');
    for (var i = 0; i < 30; i++) {
      await store.addTopic(literary['id'] as int, '主题高频$i');
    }
    expect((await store.searchNodes('主题高频')).length, 20);
    expect((await store.searchNodes('主题高频', limit: null)).length, 30);
  });

  // ============ P2-6 数据概况页 ============

  testWidgets('P2-6：数据概况页——假 loader 统计逐行显示，纯展示不持仓储',
      (tester) async {
    var loadCalls = 0;
    Future<DataOverviewStats> fakeLoader() async {
      loadCalls++;
      return const DataOverviewStats(
        itemCount: 12,
        stock: 9,
        lent: 3,
        trashCount: 4,
        knowledgeEntries: 20,
        unripe: 5,
        halfRipe: 6,
        ripe: 9,
        creativeEntries: 7,
        backupCount: 3,
        backupBytes: 2 * 1024 * 1024,
        dbBytes: <String, int>{'home_inventory.db': 512 * 1024},
      );
    }

    await tester.pumpWidget(MaterialApp(
      home: DataOverviewPage(loadStats: fakeLoader),
    ));
    await settle(tester);

    expect(find.byKey(const Key('data_overview_items')), findsOneWidget);
    expect(find.text('12 件'), findsOneWidget);
    expect(find.text('9 个'), findsOneWidget);
    expect(find.text('3 个'), findsOneWidget);
    expect(find.text('4 条'), findsOneWidget);
    expect(find.byKey(const Key('data_overview_knowledge')), findsOneWidget);
    expect(find.text('20 条'), findsOneWidget);
    expect(find.text('7 条'), findsOneWidget);
    expect(find.text('3 份 · 2.00 MB'), findsOneWidget);
    expect(find.text('512.0 KB'), findsOneWidget);
    expect(loadCalls, 1);

    await tester.tap(find.byKey(const Key('data_overview_refresh')));
    await settle(tester);
    expect(loadCalls, 2, reason: '刷新按钮重新取数');
  });

  testWidgets('P2-6：loader 抛错 → 明确错误提示，不白屏', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: DataOverviewPage(loadStats: () async => throw StateError('boom')),
    ));
    await settle(tester);
    expect(find.byKey(const Key('data_overview_error')), findsOneWidget);
    expect(find.textContaining('加载失败'), findsOneWidget);
  });

  // ============ P2-6 内档占用统计 ============

  test('P2-6：archivedSize 只统计备份 json 的总字节数', () async {
    final dir = await Directory.systemTemp.createTemp('v62_archiver');
    final archiver =
        BackupArchiver(directoryResolver: () async => dir);
    File('${dir.path}/a.json').writeAsStringSync('a' * 100);
    File('${dir.path}/b.json').writeAsStringSync('b' * 50);
    File('${dir.path}/note.txt').writeAsStringSync('x' * 999);
    expect(await archiver.archivedCount(), 2);
    expect(await archiver.archivedSize(), 150);
  });

  // ============ 按钮颜色样式锁（PM 真机打回） ============

  test('按钮颜色：知识备份用 FilledButton.tonalIcon、恢复保持 OutlinedButton',
      () async {
    final src = File('lib/ui/data_management_page.dart').readAsStringSync();
    final knowledgeSection =
        src.substring(src.indexOf("class _DataManagementViewState"));
    final backupAt = knowledgeSection.indexOf("const Text('知识备份')");
    final restoreAt = knowledgeSection.indexOf("const Text('知识恢复')");
    final backupBlock = knowledgeSection.substring(
        backupAt < 1000 ? 0 : backupAt - 1000, backupAt);
    final restoreBlock = knowledgeSection.substring(
        restoreAt < 1000 ? 0 : restoreAt - 1000, restoreAt);
    expect(backupBlock, contains('FilledButton.tonalIcon'),
        reason: '知识备份=分区导出备份同款浅绿填充');
    expect(restoreBlock, contains('OutlinedButton.icon'),
        reason: '知识恢复=其他区恢复备份同款描边');
  });
}
