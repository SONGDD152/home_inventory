/// V4.4.1（+40 P1-5 / P2-8）知识条目文本导出。
///
/// 纯本地拼接：不做任何联网/AI 调用（AI 仅限读书报告入口的红线，
/// 本仓现状无 AI 能力，双选项即字段集裁剪）。
/// 批注不修改原文——这里的文本只是"原文 + 独立批注区"的展示副本。
library;

/// 读书报告版本：精简（一句话核心 + 3~5 条要点）/ 完整（含原文摘录、
/// 个人批注、章节梳理）。
enum ReadingReportStyle { brief, full }

class KnowledgeExport {
  KnowledgeExport._();

  /// V4.4.2（+41 P1-1）：回顾序号标签（「第 N 次回顾 · 日期」）。
  ///
  /// 回顾记录按时间**倒序**展示（最新在前），第 [index] 条（0-based）对应
  /// 时间正序的第 `count - index` 次回顾。[count] 为**未软删**的活跃记录数
  /// （进回收站的回顾不占用序号）。纯展示层编号，不落库。
  static String reviewLabel({
    required int index,
    required int count,
    required String date,
  }) {
    final nth = count - index;
    return nth > 0 ? '第 $nth 次回顾 · $date' : date;
  }

  /// 生成读书报告文本。
  ///
  /// [meta] = 模板字段键值对（章节梳理等从 meta 取）；
  /// [annotations] = 批注内容列表（按时间倒序传入）。
  static String buildReadingReport({
    required String title,
    required String coreSummary,
    String? source,
    Map<String, String> meta = const {},
    List<String> annotations = const [],
    ReadingReportStyle style = ReadingReportStyle.brief,
  }) {
    final buffer = StringBuffer()
      ..writeln('# 读书报告：$title')
      ..writeln();
    if (source != null && source.trim().isNotEmpty) {
      buffer..writeln('> 来源：$source')..writeln();
    }
    buffer
      ..writeln('## 一句话核心')
      ..writeln(coreSummary.trim().isEmpty ? '（未填写）' : coreSummary.trim())
      ..writeln();

    // 要点：优先模板 meta 的字段（最多 5 条），缺则从批注补足（最多 5 条）。
    final points = <String>[
      for (final entry in meta.entries)
        if (entry.value.trim().isNotEmpty && entry.key != '_template')
          '${entry.key}：${entry.value.trim()}',
      ...annotations.where((a) => a.trim().isNotEmpty),
    ].take(5).toList();
    buffer..writeln('## 要点')..writeln();
    if (points.isEmpty) {
      buffer..writeln('（暂无要点）')..writeln();
    } else {
      for (final point in points) {
        buffer.writeln('- $point');
      }
      buffer.writeln();
    }

    if (style == ReadingReportStyle.full) {
      buffer
        ..writeln('## 原文摘录 / 章节梳理')
        ..writeln();
      final chapters = meta.entries
          .where((e) => e.key != '_template' && e.value.trim().isNotEmpty)
          .toList();
      if (chapters.isEmpty) {
        buffer..writeln('（暂无章节信息）')..writeln();
      } else {
        for (final chapter in chapters) {
          buffer..writeln('### ${chapter.key}')..writeln(chapter.value.trim())..writeln();
        }
      }
      buffer
        ..writeln('## 个人批注')
        ..writeln();
      if (annotations.isEmpty) {
        buffer..writeln('（暂无批注）')..writeln();
      } else {
        var i = 1;
        for (final a in annotations) {
          buffer.writeln('${i++}. ${a.trim()}');
        }
        buffer.writeln();
      }
    }
    return buffer.toString();
  }

  /// 生成条目 Markdown（保留标题层级、标签；批注可选附带）。
  static String buildEntryMarkdown({
    required String title,
    required String coreSummary,
    String? source,
    List<String> tags = const [],
    Map<String, String> meta = const {},
    List<String> annotations = const [],
    bool includeAnnotations = false,
  }) {
    final buffer = StringBuffer()
      ..writeln('# $title')
      ..writeln();
    if (tags.isNotEmpty) {
      buffer
        ..writeln(tags.map((t) => '`$t`').join(' '))
        ..writeln();
    }
    if (source != null && source.trim().isNotEmpty) {
      buffer..writeln('> 来源：$source')..writeln();
    }
    buffer
      ..writeln('## 一句话核心')
      ..writeln(coreSummary.trim().isEmpty ? '（未填写）' : coreSummary.trim())
      ..writeln();
    final fields = meta.entries
        .where((e) => e.key != '_template' && e.value.trim().isNotEmpty)
        .toList();
    if (fields.isNotEmpty) {
      buffer..writeln('## 详情')..writeln();
      for (final field in fields) {
        buffer..writeln('### ${field.key}')..writeln(field.value.trim())..writeln();
      }
    }
    if (includeAnnotations && annotations.isNotEmpty) {
      buffer..writeln('## 批注')..writeln();
      for (final a in annotations) {
        buffer.writeln('- ${a.trim()}');
      }
      buffer.writeln();
    }
    return buffer.toString();
  }
}
