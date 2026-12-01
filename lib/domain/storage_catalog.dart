import 'dart:io';

/// V4.5.4（+53）仓储改造：两域同构的仓储口径常量与纯函数。
///
/// 状态五档：在库 / 借出 / 待修 / 待处理 / 已处理。
/// 老数据映射（PM 拍板）：未还借出→借出，回收站/废弃→已处理，其余→在库；
/// 待修/待处理只由用户手动标，系统不自动猜。
class StorageStatus {
  const StorageStatus._();

  static const String inStock = 'in_stock';
  static const String lent = 'lent';
  static const String toRepair = 'to_repair';
  static const String toProcess = 'to_process';
  static const String processed = 'processed';

  static const List<String> values = <String>[
    inStock, lent, toRepair, toProcess, processed,
  ];

  static String label(String value) => switch (value) {
        inStock => '在库',
        lent => '借出',
        toRepair => '待修',
        toProcess => '待处理',
        processed => '已处理',
        _ => '在库',
      };

  /// 催办阈值（天）：在库/已处理不催；借出 >7；待修/待处理 >3。
  static int? reminderDays(String value) => switch (value) {
        lent => 7,
        toRepair => 3,
        toProcess => 3,
        _ => null,
      };

  static bool get isManual => true;
}

/// 记账明细动作类型（只增不改的流水留痕）。
class StorageAction {
  const StorageAction._();

  static const String created = '新增';
  static const String moved = '改位置';
  static const String statusChanged = '改状态';
  static const String lent = '借出';
  static const String returned = '归还';
  static const String processed = '处理掉';
  static const String noteEdited = '编辑备注';

  static const List<String> values = <String>[
    created, moved, statusChanged, lent, returned, processed, noteEdited,
  ];
}

/// 时间戳精确到分钟：YYYY-MM-DD HH:mm。
String storageMinuteStamp(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

/// 一级·二级位置显示名（无二级时只显示一级）。
String storageLocationName(String first, [String? second]) =>
    second == null || second.trim().isEmpty ? first : '$first · $second';

/// 照片相对文件名 → 本机绝对路径（扩展库只存相对名，备份随包）。
String? storagePhotoPath(String docsPath, String? relative) {
  if (relative == null || relative.trim().isEmpty) return null;
  final file = File('$docsPath/storage_photos/$relative');
  return file.existsSync() ? file.path : null;
}
