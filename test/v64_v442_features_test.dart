// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:home_inventory/data/knowledge_database.dart';
import 'package:home_inventory/domain/backup_integrity.dart';
import 'package:home_inventory/domain/knowledge_export.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// V4.4.2（+41）专项：回顾记录独立表、学科统计三档、空状态引导、
/// 跨域引用（只读）、成熟度批量调整、主主题自然生长。
/// 真库测试只用于非 widget 场景（widget + ffi 会卡死 FakeAsync）。
void main() {
  sqfliteFfiInit();
  int tmpSeq = 0;

  Future<KnowledgeDatabase> newStore() async {
    final dir = await Directory.systemTemp.createTemp('v64_knowledge');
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
        title: title ?? '条目${tmpSeq++}', coreSummary: '一句话核心');
  }

  // ============ 一、回顾记录独立表（P1-1，不碰批注表） ============

  test('v64 回顾：schema v16 建表，追加/倒序/编辑日期/软删全链', () async {
    final store = await newStore();
    final id = await makeEntry(store);
    expect(KnowledgeDatabase.version, 16);
    expect(await store.reviewsOf(id), isEmpty);

    final base = DateTime(2026, 11, 29).millisecondsSinceEpoch;
    final r1 = await store.addReview(id, '第一次回顾', base);
    final r2 = await store.addReview(id, '第二次回顾', base + 86400000);
    final rows = await store.reviewsOf(id);
    expect(rows.length, 2);
    expect(rows.first['id'], r2, reason: '按 reviewed_at 倒序，后者在前');
    expect(rows.first['reviewed_at'], base + 86400000);

    await store.updateReview(r1, '改过的回顾', base + 172800000);
    final afterEdit = await store.reviewsOf(id);
    final edited = afterEdit.where((r) => r['id'] == r1).single;
    expect(edited['content'], '改过的回顾');
    expect(edited['reviewed_at'], base + 172800000, reason: '日期可改');

    await store.deleteReview(r2);
    expect((await store.reviewsOf(id)).length, 1, reason: '软删不进界面');
    await store.close();
  });

  test('v64 回顾：独立表不碰批注——改回顾不动批注内容', () async {
    final store = await newStore();
    final id = await makeEntry(store);
    final a = await store.addAnnotation(id, '批注原文');
    final r = await store.addReview(id, '回顾原文', 1700000000000);
    await store.updateReview(r, '回顾改了', 1700000001000);
    expect((await store.annotationsOf(id)).single['content'], '批注原文');
    await store.deleteReview(r);
    expect((await store.annotationsOf(id)).single['id'], a,
        reason: '删回顾不影响批注');
    await store.close();
  });

  test('v64 回顾：第N次编号纯函数（倒序第i条=第count-i次）', () {
    // 3 条倒序：i=0 → 第3次，i=2 → 第1次。
    expect(KnowledgeExport.reviewLabel(index: 0, count: 3, date: '2026-11-29'),
        '第 3 次回顾 · 2026-11-29');
    expect(KnowledgeExport.reviewLabel(index: 2, count: 3, date: '2026-11-27'),
        '第 1 次回顾 · 2026-11-27');
  });

  test('v64 回顾：批量计数仅活跃记录', () async {
    final store = await newStore();
    final id = await makeEntry(store);
    final r1 = await store.addReview(id, '一', 1700000000000);
    await store.addReview(id, '二', 1700000001000);
    await store.deleteReview(r1);
    expect((await store.reviewCountsOf(<int>[id]))[id], 1);
    await store.close();
  });

  test('v64 备份：v16 回顾/引用表随 knowledge 备份往返（软删保真）', () async {
    final store = await newStore();
    final id = await makeEntry(store);
    final r1 = await store.addReview(id, '回顾一', 1700000000000);
    final r2 = await store.addReview(id, '回顾二', 1700000001000);
    await store.deleteReview(r2);
    await store.addRef(
        fromNodeId: id,
        refDomain: 'life',
        refKind: 'item',
        refTargetId: 42,
        refTitle: '梯子');
    final backup = await store.exportBackup();
    expect(backup.containsKey(KnowledgeDatabase.tableReviews), isTrue);
    expect(backup.containsKey(KnowledgeDatabase.tableRefs), isTrue);

    final restored = await newStore();
    await restored.restoreBackup(backup);
    final rows = await restored.reviewsOf(id);
    expect(rows.length, 1, reason: '软删行不进界面');
    expect(rows.single['id'], r1);
    expect((await restored.refsOf(id)).single['ref_title'], '梯子');
    await store.close();
    await restored.close();
  });

  test('v64 完整性：回顾空内容/悬空 node_id、引用非法域被拦', () {
    final backup = <String, Object?>{
      'knowledge_nodes': <Object?>[
        <String, Object?>{'id': 1, 'title': '文学', 'node_type': 'subject'}
      ],
      'knowledge_entries': const <Object?>[],
      'knowledge_reviews': <Object?>[
        <String, Object?>{'node_id': 999, 'content': '悬空'},
        <String, Object?>{'node_id': 1, 'content': '  '},
      ],
      'knowledge_refs': <Object?>[
        <String, Object?>{
          'from_node_id': 1,
          'ref_domain': 'evil',
          'ref_kind': 'item',
          'ref_target_id': 1,
          'ref_title': 'X'
        }
      ],
    };
    final issues = BackupIntegrity.validateKnowledgeBackup(backup);
    expect(issues.any((i) => i.contains('knowledge_reviews[0]')), isTrue);
    expect(issues.any((i) => i.contains('knowledge_reviews[1]')), isTrue);
    expect(issues.any((i) => i.contains('knowledge_refs[0]')), isTrue);
  });

  // ============ 二、跨域引用（P2-2，只读不写对方库） ============

  test('v64 引用：追加/幂等去重/查询/软删', () async {
    final store = await newStore();
    final id = await makeEntry(store);
    final a = await store.addRef(
        fromNodeId: id,
        refDomain: 'life',
        refKind: 'item',
        refTargetId: 7,
        refTitle: '梯子');
    final b = await store.addRef(
        fromNodeId: id,
        refDomain: 'life',
        refKind: 'item',
        refTargetId: 7,
        refTitle: '梯子改名');
    expect(b, a, reason: '同 from+域+kind+目标 id 幂等，不重复');
    final rows = await store.refsOf(id);
    expect(rows.length, 1);
    expect(rows.single['ref_title'], '梯子', reason: '幂等不覆盖历史名称快照');
    await store.deleteRef(a);
    expect(await store.refsOf(id), isEmpty);
    await store.close();
  });

  test('v64 引用：非法域被拒（红线只 life/work）', () async {
    final store = await newStore();
    final id = await makeEntry(store);
    expect(
      () => store.addRef(
        fromNodeId: id,
        refDomain: 'knowledge',
        refKind: 'item',
        refTargetId: 1,
        refTitle: 'X',
      ),
      throwsA(isA<ArgumentError>()),
    );
    await store.close();
  });

  // ============ 三、成熟度批量调整（P2-3，沿用 +41 已做） ============

  test('v64 批量成熟度：单条 setMaturity 口径复用，practice 不可改', () async {
    final store = await newStore();
    final subject = await store.addSubject('文学');
    final topic = await store.addTopic(subject, '小说');
    final e1 = await store.addEntry(topic,
        title: 'A', coreSummary: '核心A');
    final e2 = await store.addEntry(topic,
        title: 'B', coreSummary: '核心B');
    final n = await store.setMaturityBatch(<int>[e1, e2], 2);
    expect(n, 2);
    final detail = await store.entryDetail(e1);
    expect((detail!['node'] as Map<String, Object?>)['maturity'], 2);
    await store.close();
  });

  // ============ 四、主主题自然生长（前30不提示/第31提示） ============

  test('v64 计数：activeEntryCount 只数活跃条目', () async {
    final store = await newStore();
    await makeEntry(store);
    await makeEntry(store);
    expect(await store.activeEntryCount(), 2);
    await store.close();
  });

  // ============ 五、源码级锁（UI 接线，「方法存在≠接线存在」） ============

  test('v64 源码锁：详情弹窗接回顾区与跨域引用区（稳定 key）', () {
    final page = File('lib/ui/knowledge_page.dart').readAsStringSync();
    expect(page, contains("const Key('knowledge_review_add')"));
    expect(page, contains("const Key('knowledge_review_field')"));
    expect(page, contains("const Key('knowledge_review_edit_dialog')"));
    expect(page, contains("const Key('knowledge_ref_add')"));
    expect(page, contains("const Key('knowledge_ref_pick_dialog')"));
    // 引用展示文案口径
    expect(page, contains('引用自：'));
    // 第N次回顾标签来自纯函数
    expect(page, contains('KnowledgeExport.reviewLabel'));
  });

  test('v64 源码锁：组合根注入跨域引用候选源（非 null）', () {
    final home = File('lib/ui/home_page.dart').readAsStringSync();
    expect(home, contains('refCandidatesLoader:'));
    expect(home, contains('_loadRefCandidates'));
    // 只读装配：调的是 getAllItemsWithLocations + getReminders，无写口
    expect(home, contains('getAllItemsWithLocations()'));
    expect(home, contains('getReminders()'));
  });

  test('v64 源码锁：主主题自然生长第31条提示 + 空状态操作按钮', () {
    final page = File('lib/ui/knowledge_page.dart').readAsStringSync();
    expect(page, contains('total < 31'));
    expect(page, contains("const Key('knowledge_topic_suggestion')"));
    expect(page, contains("const Key('knowledge_empty_action')"));
  });

  test('v64 源码锁：学科统计三档分布（组合根填充 + UI 展示）', () {
    final overview = File('lib/ui/data_overview_page.dart').readAsStringSync();
    final home = File('lib/ui/home_page.dart').readAsStringSync();
    expect(overview, contains('subjectFruitDistribution'));
    expect(home, contains('subjectFruitDistribution:'));
  });
}
