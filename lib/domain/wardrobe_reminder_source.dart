import '../data/bedding_database.dart';
import '../data/domain.dart';
import '../data/reminder.dart';
import '../data/wardrobe_database.dart';
import '../domain/bedding_catalog.dart';
import '../domain/wardrobe_catalog.dart';
import 'reminder_source.dart';

/// V4.4.5（+44 衣寝返工）：**衣寝催办源**——衣橱 + 床品待处理项
/// **合并显示**在生活区概览同一区块（PM 四条合并回执第四条）。
///
/// * 衣橱：care（待洗/待擦/待理/待护，按品类文案）超 3 天；
///   床品：care（待洗）超 3 天（晾晒中是正常过程不催）。
/// * 实现 [ReminderSource] 统一接口——条目自动落生活区块
///   （[OverviewEntry.domain] = life）。
/// * **只读展示**：催办条目没有勾选/延期状态机（不进 todo_states）——
///   「处理后消失」的口径是**改物品状态**（洗完标干净），催办列表
///   数据驱动自然不含它。写操作只发生在衣橱/床品页（概览不持写口）。
/// * 源 id 必须带域且避开 `loan_due_` 前缀（系统类图标判定）。
class WardrobeCareReminderSource implements ReminderSource {
  /// [_store] 衣橱库；[_bedding] 床品库（null = 床品未启用，只收衣橱条目）。
  WardrobeCareReminderSource(this._store, [this._bedding]);

  final WardrobeDatabase _store;
  final BeddingDatabase? _bedding;

  @override
  String get id => 'wardrobe_care_life';

  @override
  String get displayName => '生活区·衣寝待护理';

  @override
  Future<List<OverviewEntry>> loadEntries() async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final entries = <OverviewEntry>[];

    // 衣橱条目（待洗/待擦/待理/待护，文案按品类）。
    final rows = await _store.careItemsOverDays();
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

    // 床品条目（待洗超 3 天；+44 合并进同一催办区块）。
    final bedding = _bedding;
    if (bedding != null) {
      final bRows = await bedding.careItemsOverDays();
      for (final r in bRows) {
        final changedAt = (r['status_changed_at'] as num?)?.toInt() ?? 0;
        final waitDays = BeddingCatalog.waitDaysSince(changedAt, nowMs: nowMs);
        entries.add(OverviewEntry(
          id: '${id}_bedding_${r['id']}',
          title: BeddingCatalog.careUrgeLabel(
            name: r['name'] as String? ?? '',
            waitDays: waitDays,
          ),
          subtitle: '去床品处理：改回「干净」后自动从催办消失',
          done: false,
          dueAt: changedAt,
          domain: InventoryDomain.life,
          sourceType: 'bedding_care',
          sourceId: (r['id'] as num?)?.toInt(),
          startedAt: changedAt,
          priority: ReminderPriority.normal,
        ));
      }
    }

    // 等最久的排最前（两来源合并后统一排序）。
    entries.sort((a, b) =>
        (a.startedAt ?? 0).compareTo(b.startedAt ?? 0));
    return entries;
  }
}
