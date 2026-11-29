import '../data/bedding_database.dart';

/// V4.4.5（+44 衣寝返工）：床品品类/季节/状态的**展示文案映射**。
///
/// 品类四类（PM 口径）：被子/褥子/床垫/床单被套。
/// 状态四态固定文案（不按品类区分）：干净/晾晒中/待洗/已洗未收。
/// 纯函数、无 IO，单测直测。
class BeddingCatalog {
  BeddingCatalog._();

  /// 品类 → 展示名。
  static const Map<String, String> categoryLabels = <String, String>{
    'quilt': '被子',
    'pad': '褥子',
    'mattress': '床垫',
    'bedding_set': '床单被套',
  };

  /// 季节 → 展示名（换季提醒用，与衣橱同值域）。
  static const Map<String, String> seasonLabels = <String, String>{
    'spring': '春',
    'summer': '夏',
    'autumn': '秋',
    'winter': '冬',
    'all': '四季通用',
  };

  /// 状态 → 展示名（四态固定，PM 口径）。
  static String statusLabel(String status) {
    switch (status) {
      case BeddingDatabase.statusClean:
        return '干净';
      case BeddingDatabase.statusDrying:
        return '晾晒中';
      case BeddingDatabase.statusCare:
        return '待洗';
      case BeddingDatabase.statusWashed:
        return '已洗未收';
      default:
        return status;
    }
  }

  /// 催办条目文案（格式与衣橱同款：「夏凉被 · 待洗 · 第5天」）。
  static String careUrgeLabel({
    required String name,
    required int waitDays,
  }) {
    return '$name · 待洗 · 第$waitDays天';
  }

  /// 「已等待天数」（与衣橱同口径：不足 1 天算第 1 天，第 4 天起催）。
  static int waitDaysSince(int statusChangedAt, {required int nowMs}) {
    final elapsed = nowMs - statusChangedAt;
    if (elapsed <= 0) return 0;
    return (elapsed / (24 * 60 * 60 * 1000)).floor() + 1;
  }

  /// 「多久没用」展示文案（PM 第五条口径：久未用按最近一次使用日期算）。
  static String unusedLabel(int? lastUsedAt, int createdAt, {required int nowMs}) {
    final base = lastUsedAt ?? createdAt;
    final days = (nowMs - base) ~/ (24 * 60 * 60 * 1000);
    if (days <= 0) return '今天用过';
    if (lastUsedAt == null) return '从未用过 · 已记 $days 天';
    return '$days 天没用';
  }

  /// 换季提醒文案（只提醒不动数据——红线）。
  static String seasonSwitchHint({
    required String fromSeason,
    required String toSeason,
    required int offSeasonCleanCount,
  }) {
    final from = seasonLabels[fromSeason] ?? fromSeason;
    final to = seasonLabels[toSeason] ?? toSeason;
    if (offSeasonCleanCount <= 0) return '换季：$from → $to。没有要收的床品。';
    return '换季：$from → $to。有 $offSeasonCleanCount 件$from季床品干净在位，可收起。';
  }
}
