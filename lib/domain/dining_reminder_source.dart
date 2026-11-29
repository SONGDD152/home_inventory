import '../data/dining_database.dart';
import '../data/domain.dart';
import '../data/reminder.dart';
import 'reminder_source.dart';

/// V4.4.5（+44 餐饮模块）：餐饮催办源——**进生活区概览**（PM 口径）。
///
/// * 食材：临期（充足且过期日期 3 天内，含已过期）→「牛奶 · 临期 · 剩1天」。
/// * 厨具：待洗超 1 天 / 损坏待修超 3 天 / 待采买超 3 天 →
///   「炒锅 · 待洗 · 第2天」。
/// * **只读展示**：处理后改状态/清理食材即从催办消失（数据驱动）。
/// * 源 id 带域且避开 `loan_due_` 前缀。
class DiningReminderSource implements ReminderSource {
  DiningReminderSource(this._store);

  final DiningDatabase _store;

  @override
  String get id => 'dining_care_life';

  @override
  String get displayName => '生活区·餐饮待处理';

  @override
  Future<List<OverviewEntry>> loadEntries() async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final entries = <OverviewEntry>[];

    // 食材临期（含已过期，更急排前——查询已按 expire_at 升序）。
    final expiring = await _store.expiringIngredients(nowMs: nowMs);
    for (final r in expiring) {
      final expireAt = (r['expire_at'] as num?)?.toInt();
      final daysLeft =
          expireAt == null ? 0 : (expireAt - nowMs) ~/ (24 * 60 * 60 * 1000);
      final when = expireAt != null && expireAt <= nowMs
          ? '已过期'
          : '剩${daysLeft + 1}天';
      entries.add(OverviewEntry(
        id: '${id}_ing_${r['id']}',
        title: '${r['name']} · 临期 · $when',
        subtitle: '去食材库处理：吃掉/清掉/改过期日期后自动消失',
        done: false,
        dueAt: expireAt ?? nowMs,
        domain: InventoryDomain.life,
        sourceType: 'dining_expiring',
        sourceId: (r['id'] as num?)?.toInt(),
        startedAt: nowMs,
        priority: ReminderPriority.normal,
      ));
    }

    // 厨具三类催办。
    final tools = await _store.urgeTools(nowMs: nowMs);
    for (final r in tools) {
      final changedAt = (r['status_changed_at'] as num?)?.toInt() ?? 0;
      final days = (nowMs - changedAt) ~/ (24 * 60 * 60 * 1000) + 1;
      final status = r['status'] as String;
      final label = status == DiningDatabase.toolWashing
          ? '待洗'
          : status == DiningDatabase.toolBroken
              ? '损坏待修'
              : '待采买';
      entries.add(OverviewEntry(
        id: '${id}_tool_${r['id']}',
        title: '${r['name']} · $label · 第$days天',
        subtitle: '去厨具管理处理：改状态后自动从催办消失',
        done: false,
        dueAt: changedAt,
        domain: InventoryDomain.life,
        sourceType: 'dining_tool',
        sourceId: (r['id'] as num?)?.toInt(),
        startedAt: changedAt,
        priority: ReminderPriority.normal,
      ));
    }

    // 过期日近的排前，同内按等待时长。
    entries.sort((a, b) =>
        (a.dueAt ?? 0).compareTo(b.dueAt ?? 0));
    return entries;
  }
}
