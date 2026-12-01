// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:home_inventory/data/knowledge_database.dart';
import 'package:home_inventory/domain/backup_integrity.dart';
import 'package:home_inventory/domain/knowledge_export.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// V4.4.1（+40）专项：批注/评论独立表、读书报告双选项、MD 导出、
/// 数据入口重构（源码级锁）、搜索筛选（源码级锁）。
/// 真库测试只用于非 widget 场景（widget + ffi 会卡死 FakeAsync）。
void main() {
  sqfliteFfiInit();
  int tmpSeq = 0;

  Future<KnowledgeDatabase> newStore() async {
    final dir = await Directory.systemTemp.createTemp('v63_knowledge');
    return KnowledgeDatabase(
      injectedFactory: databaseFactoryFfi,
      injectedPath:
          '${dir.path}/k_${tmpSeq++}_${DateTime.now().microsecondsSinceEpoch}.db',
    );
  }

  Future<int> makeEntry(KnowledgeDatabase store, {String? title}) async {
    final subject = await store.addSubject('文学');
    final topic = await store.addTopic(subject, '小说');
    return store.addEntry(topic,
        title: title ?? '条目${tmpSeq++}',
        coreSummary: '一句话核心');
  }

  // ============ 一、批注表与读写 ============

  test('v63 批注：schema v15 建表，追加/倒序/编辑/软删全链', () async {
    final store = await newStore();
    final id = await makeEntry(store);
    expect(KnowledgeDatabase.version, 16);
    expect(await store.annotationsOf(id), isEmpty);

    final a1 = await store.addAnnotation(id, '第一条批注');
    await Future<void>.delayed(const Duration(milliseconds: 2));
    final a2 = await store.addAnnotation(id, '第二条批注');
    final rows = await store.annotationsOf(id);
    expect(rows.length, 2);
    expect(rows.first['id'], a2,
        reason: '时间倒序：后加的在前');
    expect(rows.last['content'], '第一条批注');

    await store.updateAnnotation(a1, '改过的批注');
    expect((await store.annotationsOf(id))
        .where((r) => r['id'] == a1)
        .single['content'], '改过的批注');

    await store.deleteAnnotation(a2);
    expect((await store.annotationsOf(id)).length, 1,
        reason: '软删不进界面');
    await store.close();
  });

  test('v63 批注：批量计数与条目原文隔离（改批注不动 core_summary）', () async {
    final store = await newStore();
    final id = await makeEntry(store);
    await store.addAnnotation(id, '批注A');
    await store.addAnnotation(id, '批注B');
    final counts = await store.annotationCountsOf(<int>[id, 99999]);
    expect(counts[id], 2);
    expect(counts.containsKey(99999), isFalse);

    final detail = await store.entryDetail(id);
    expect((detail!['entry'] as Map<String, Object?>)['core_summary'], '一句话核心');
    await store.addAnnotation(id, '再批注');
    final detail2 = await store.entryDetail(id);
    expect((detail2!['entry'] as Map<String, Object?>)['core_summary'], '一句话核心',
        reason: '红线：批注不修改原文');
    await store.close();
  });

  test('v63 迁移：v14 老库升级到 v15 自动建批注表（幂等）', () async {
    final dir = await Directory.systemTemp.createTemp('v63_migration');
    final path = '${dir.path}/legacy_${tmpSeq++}.db';
    final factory = databaseFactoryFfi;
    final legacy = await factory.openDatabase(path,
        options: OpenDatabaseOptions(
          version: 14,
          onCreate: (db, v) async {
            // 手造 v14 极简库：只建 nodes 一张表，升级路径只关心建新表。
            await db.execute('''
              CREATE TABLE knowledge_nodes (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                parent_id INTEGER,
                title TEXT NOT NULL,
                node_type TEXT NOT NULL,
                maturity INTEGER,
                is_system INTEGER NOT NULL DEFAULT 0,
                is_deleted INTEGER NOT NULL DEFAULT 0,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                deleted_at INTEGER
              )
            ''');
          },
        ));
    await legacy.close();
    final store = KnowledgeDatabase(
        injectedFactory: factory, injectedPath: path);
    await store.open(); // 触发 v14→v15 升级
    final rows = await store.annotationsOf(1);
    expect(rows, isEmpty);
    final a = await store.addAnnotation(1, '升级后可用');
    expect((await store.annotationsOf(1)).single['id'], a);
    await store.close();
  });

  test('v63 备份：批注表随 knowledge 备份往返（含软删保真）', () async {
    final store = await newStore();
    final id = await makeEntry(store);
    final a1 = await store.addAnnotation(id, '备份批注');
    final a2 = await store.addAnnotation(id, '软删批注');
    await store.deleteAnnotation(a2);
    final backup = await store.exportBackup();
    expect(backup.containsKey(KnowledgeDatabase.tableAnnotations), isTrue);
    final rows = backup[KnowledgeDatabase.tableAnnotations] as List<Object?>;
    expect(rows.length, 2, reason: '软删行也进备份，保真');

    final restored = await newStore();
    await restored.restoreBackup(backup);
    final live = await restored.annotationsOf(id);
    expect(live.length, 1);
    expect(live.single['content'], '备份批注');
    expect(live.single['id'], a1);
    await store.close();
    await restored.close();
  });

  test('v63 完整性校验：批注 node_id 悬空 / 空内容被拦', () async {
    final backup = <String, Object?>{
      'knowledge_nodes': <Object?>[
        <String, Object?>{'id': 1, 'title': '文学', 'node_type': 'subject', 'parent_id': null},
      ],
      'knowledge_entries': const <Object?>[],
      'knowledge_annotations': <Object?>[
        <String, Object?>{
          'id': 9,
          'node_id': 999,
          'content': '悬空批注',
        },
        <String, Object?>{
          'id': 10,
          'node_id': 1,
          'content': '   ',
        },
      ],
    };
    final issues = BackupIntegrity.validateKnowledgeBackup(backup);
    expect(issues.length, 2);
    expect(issues.any((i) => i.contains('knowledge_annotations[0]')), isTrue);
    expect(issues.any((i) => i.contains('knowledge_annotations[1]')), isTrue);
  });

  // ============ 二、读书报告双选项 / MD 导出（纯函数） ============

  test('v63 读书报告：精简版只含核心+要点，完整版含章节与批注', () async {
    final meta = <String, String>{
      '_template': 'technique',
      '原文摘录': '第一段原文',
      '为什么惊叹': '手法巧妙',
    };
    final brief = KnowledgeExport.buildReadingReport(
      title: '测试书',
      coreSummary: '核心句',
      source: '书名',
      meta: meta,
      annotations: <String>['批注一'],
    );
    expect(brief, contains('# 读书报告：测试书'));
    expect(brief, contains('核心句'));
    expect(brief, isNot(contains('## 个人批注')));
    expect(brief, isNot(contains('## 原文摘录 / 章节梳理')));

    final full = KnowledgeExport.buildReadingReport(
      title: '测试书',
      coreSummary: '核心句',
      source: '书名',
      meta: meta,
      annotations: <String>['批注一'],
      style: ReadingReportStyle.full,
    );
    expect(full, contains('## 原文摘录 / 章节梳理'));
    expect(full, contains('第一段原文'));
    expect(full, contains('## 个人批注'));
    expect(full, contains('批注一'));
  });

  test('v63 要点上限：精简版最多 5 条（meta + 批注）', () {
    final text = KnowledgeExport.buildReadingReport(
      title: '书',
      coreSummary: '核心',
      meta: <String, String>{
        'a': '1', 'b': '2', 'c': '3', 'd': '4', 'e': '5', 'f': '6',
      },
      annotations: <String>['批注'],
    );
    final section = text.split('## 要点')[1].split('##').first;
    expect(section.split('\n').where((l) => l.startsWith('- ')).length, 5);
  });

  test('v63 MD 导出：标题层级/标签/批注可选', () {
    final without = KnowledgeExport.buildEntryMarkdown(
      title: '条目',
      coreSummary: '核心',
      tags: const <String>['文学'],
      meta: const <String, String>{'字段': '值'},
      annotations: const <String>['批注'],
    );
    expect(without, contains('# 条目'));
    expect(without, contains('`文学`'));
    expect(without, contains('### 字段'));
    expect(without, isNot(contains('## 批注')));

    final withNotes = KnowledgeExport.buildEntryMarkdown(
      title: '条目',
      coreSummary: '核心',
      annotations: const <String>['批注'],
      includeAnnotations: true,
    );
    expect(withNotes, contains('## 批注'));
    expect(withNotes, contains('- 批注'));
  });

  // ============ 三、入口重构（源码级锁） ============

  test('v63 源码锁：数据管理签收页 = 内嵌数据概况，无备份按钮', () {
    final home = File('lib/ui/home_page.dart').readAsStringSync();
    final overview = File('lib/ui/data_overview_page.dart').readAsStringSync();
    expect(home, contains("const Key('data_management_overview_tab')"));
    expect(home, contains('embedded: true'));
    // 第三签构建方法内不再构造 DataManagementView。
    final start = home.indexOf('Widget _buildDataManagementTab()');
    final end = home.indexOf('Widget _buildBackupRestorePage()') > start
        ? home.indexOf('Widget _buildBackupRestorePage()', start + 1)
        : home.length;
    // 两个方法顺序可能互换，取方法体区间（到下一个 /// 注释块）。
    final body = home.substring(start, (end > start ? end : start + 900));
    expect(body, isNot(contains('DataManagementView(')));
    expect(body, contains('DataOverviewPage('));
    // 内嵌形态不铺备份按钮。
    final embedStart = overview.indexOf('if (widget.embedded)');
    final scaffoldStart = overview.indexOf('return Scaffold(', embedStart);
    final embedBody = overview
        .substring(embedStart, scaffoldStart)
        .split('\n')
        .where((l) => !l.trimLeft().startsWith('//'))
        .join('\n');
    // 剥注释后只允许刷新按钮（_refreshButton），不铺备份/恢复操作区。
    expect(embedBody, isNot(contains('ElevatedButton(')));
    expect(embedBody, isNot(contains('OutlinedButton(')));
    expect(embedBody, isNot(contains('FilledButton(')));
  });

  test('v63 源码锁：概览抽屉 2 项，仓储抽屉撤备份/概况', () {
    final home = File('lib/ui/home_page.dart').readAsStringSync();
    final drawerStart = home.indexOf('Widget _buildDrawer()');
    final drawer = home.substring(drawerStart, drawerStart + 9000);
    expect(drawer, contains("Key('drawer_data_overview')"));
    expect(drawer, contains("Key('drawer_backup')"));
    expect(drawer, contains('数据备份/恢复'));
    // V4.5.4（+53）：仓储业务工具已全部撤出全局抽屉，改为仓储四页签。
    expect(drawer, isNot(contains("Key('drawer_voice')")));
    expect(drawer, isNot(contains("Key('drawer_loans')")));
    expect(drawer, isNot(contains("Key('drawer_calibrate')")));
    expect(home, contains('StorageHubPage('));
    expect(File('lib/ui/storage_hub_page.dart').readAsStringSync(),
        contains("Key('storage_tabs')"));
    expect(
        RegExp(r"Key\('drawer_(backup|data_overview)'\)").allMatches(drawer).length,
        2,
        reason: '两个 key 只在概览抽屉出现一次');
  });

  test('v63 源码锁：搜索筛选三维 + 上限 100 保留', () {
    final page = File('lib/ui/knowledge_page.dart').readAsStringSync();
    for (final key in <String>[
      'knowledge_search_filter_module',
      'knowledge_search_filter_time',
      'knowledge_search_filter_tag',
    ]) {
      expect(page, contains(key));
    }
    expect(page, contains('knowledge_search_limit_hint'));
    expect(page, contains('filtered.length > 100'));
  });
}
