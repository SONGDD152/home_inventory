/// V4.4.0（+39 P2-5）备份文件大小提示。
///
/// PM 清单口径：导出完成时弹一行「当前备份约 X MB」；
/// 超 50 MB 时额外提示「备份较大，建议导出 Markdown 归档旧数据」。
/// 纯提示、不阻断导出、不改动备份内容。
library;

String backupSizeHint(int bytes) {
  final mb = bytes / (1024 * 1024);
  final base = '当前备份约 ${mb.toStringAsFixed(1)} MB';
  return mb > 50
      ? '$base · 备份较大，建议导出 Markdown 归档旧数据'
      : base;
}
