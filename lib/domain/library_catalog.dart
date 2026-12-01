/// V4.5.4（+53）图书馆模块：状态常量、文案与时间戳格式（纯 Dart，无 Flutter
/// 依赖，UI / 数据层 / 测试同源）。
///
/// PM 完整回执口径：
/// * 阅读状态四档：想读 / 在读 / 读完 / 弃读；
/// * 时间戳精确到分钟，格式 `YYYY-MM-DD HH:mm`（本地时区）；
/// * 每遍备注是自由文本（纸质/听书/精读等），不自动归类。
class LibraryCatalog {
  LibraryCatalog._();

  static const String statusWant = 'want';
  static const String statusReading = 'reading';
  static const String statusDone = 'done';
  static const String statusDropped = 'dropped';

  /// 状态白名单（数据层校验 + UI 筛选项同源）。
  static const List<String> statuses = <String>[
    statusWant, statusReading, statusDone, statusDropped,
  ];

  /// 筛选顺序：全部 + 四状态（列表页筛选项）。
  static const List<String> filters = <String>[
    'all', statusWant, statusReading, statusDone, statusDropped,
  ];

  static String statusLabel(String status) {
    switch (status) {
      case statusWant:
        return '想读';
      case statusReading:
        return '在读';
      case statusDone:
        return '读完';
      case statusDropped:
        return '弃读';
      default:
        return '';
    }
  }

  /// 状态文案带图标（详情页切换按钮用）。
  static String statusGlyph(String status) {
    switch (status) {
      case statusWant:
        return '📖 想读';
      case statusReading:
        return '📚 在读';
      case statusDone:
        return '✅ 读完';
      case statusDropped:
        return '⏸ 弃读';
      default:
        return '';
    }
  }

  /// 精确到分钟的时间戳：`YYYY-MM-DD HH:mm`（本地时区）。
  /// PM 回执口径：所有批注/评论/回顾/同步时间都走这一个格式。
  static String formatMinute(int millis) {
    final d = DateTime.fromMillisecondsSinceEpoch(millis);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} '
        '${two(d.hour)}:${two(d.minute)}';
  }

  /// 遍数序号文案（第 N 遍）。
  static String roundLabel(int round) => '第 $round 遍';

  /// 五星评分合法区间（0=未评分，1..5）。
  static bool validRating(int? rating) =>
      rating == null || (rating >= 0 && rating <= 5);
}
