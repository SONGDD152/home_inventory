import '../data/domain.dart';
import '../data/reminder.dart';
import '../data/wardrobe_database.dart';
import '../domain/wardrobe_catalog.dart';
import 'reminder_source.dart';

/// V4.4.3（+42 衣橱）：衣橱催办源——「待洗/待擦/待理/待护」超 3 天
/// 的物品进**生活区概览**催办列表（PM 回执口径）。
///
/// * 实现 [ReminderSource] 统一接口——架构注释原话「将来衣橱按同一
///   接口注册进来，概览代码永不改动」；条目自动落进生活区块
///   （[OverviewEntry.domain] = life）。
/// * **只读展示**：催办条目没有勾选/延期状态机（不进 todo_states）——
///   「处理后消失」的口径是**改物品状态**（洗完标干净），催办列表
///   数据驱动自然不含它。写操作只发生在衣橱页（概览不持写口）。
/// * 源 id 必须带域且避开 `loan_due_` 前缀（系统类图标判定）。
class WardrobeCareReminderSource implements ReminderSource {
  WardrobeCareReminderSource(this._store);

  final WardrobeDatabase _store;

  @override
  String get id => 'wardrobe_care_life';

  @override
  String get displayName => '生活区·衣橱待护理';

  @override
  Future<List<OverviewEntry>> loadEntries() async {
    final rows = await _store.careItemsOverDays();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final entries = <OverviewEntry>[];
    for (final r in rows) {
      final changedAt = (r['status_changed_at'] as num?)?.toInt() ?? 0;
      final waitDays = WardrobeCatalog.waitDaysSince(changedAt, nowMs: nowMs);
      final category = r['category'] as String;
      entries.add(OverviewEntry(
        id: '${id}_${r['id']}',
        title: WardrobeCatalog.careUrgeLabel(
          name: r['name'] as String? ?? '',
          category: category,
          waitDays: waitDays,
        ),
        // 副标题：洗完/擦完/理完/护完把它标回「干净」即可消失。
        subtitle: '去衣橱处理：改回「干净」后自动从催办消失',
        done: false,
        dueAt: changedAt,
        domain: InventoryDomain.life,
        sourceType: 'wardrobe_care',
        sourceId: (r['id'] as num?)?.toInt(),
        startedAt: changedAt,
        priority: ReminderPriority.normal,
      ));
    }
    return entries;
  }
}
