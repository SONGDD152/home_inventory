import 'dart:convert';
import 'dart:typed_data';

import '../domain/overview_reader.dart';
import '../domain/reminder_source.dart';
import '../domain/todo_agenda.dart';
import '../domain/todo_state_writer.dart';
import 'domain.dart';
import 'docx_writer.dart';
import 'inventory_repository.dart';
import 'knowledge_database.dart';
import 'reminder_repository.dart';
import 'report_state_store.dart';
import 'todo_state.dart';

/// V4.1：日报服务。
///
/// 日报 = 昨天的三块内容：
///  ① 当日提醒清单（标题 + 是否完成）；
///  ② 当日仓储动态（借出 / 归还 / 废弃流水，按时间戳筛）；
///  ③ 概览数字快照（两域汇总）。
///
/// **生成时机**：每天第一次打开 App 时检查昨天有没有日报，没有就补生成。
/// 判据 = 「已处理过的日期集合」，**按设备本地日期**判重，
/// 系统时间回拨到已处理过的日期也**不会重复补生成**（元宝第三轮要求）。
///
/// ## V4.1 批次 2：导出格式重做（元宝 B6 / B7）
///
/// 导出内容改为三块：
///  ① **已完成**：今日勾选已处理的条目，**带处理时间**；
///  ② **未完成**：提示框内未处理的条目，**标红** + 标注「已延期 N 次」+ 备注；
///  ③ **账目快照**。
///
/// 「未完成 = 提示框内未处理的条目」这条要求意味着导出与界面
/// **必须同源**——所以两边都走 [TodoAgenda] 的同一份口径，
/// 不会出现「界面上勾掉了、导出里还红着」的漂移。
class DailyReportService {
  DailyReportService({
    required this.storage,
    required this.reminders,
    required this.overview,
    this.todoReader,
    this.todoReaders = const <InventoryDomain, TodoStateReader>{},
    this.todoSources = const <ReminderSource>[],
    this.knowledgeReader,
    ReportStateStore? stateStore,
  }) : stateStore = stateStore ?? InMemoryReportStateStore();

  /// 仓储（提供借出/归还/废弃流水）。
  final InventoryRepository storage;

  /// 提醒（提供当日提醒清单 + 日报读写）。
  final ReminderRepository reminders;

  /// 概览读取口（提供两域数字快照）。
  final OverviewReader overview;

  /// 待办状态读取口（提供完成态 / 延期次数 / 备注）。
  ///
  /// null = 该环境没有待办状态能力 → 导出退化为「只有提醒清单 + 账目快照」。
  ///
  /// **单域快捷口**：只覆盖生活域；多域场景请用 [todoReaders]。
  final TodoStateReader? todoReader;

  /// 各域的待办状态读取口（key = 域）。
  ///
  /// **为什么必须按域**：`todo_states` 是**每库一张表**（物理分库），
  /// 而日报的催办条目是**跨域**的（生活区 + 工作区的借出到期都在界面上）。
  /// 只拿生活库的读口 → 工作区条目的状态读不到 → 导出里「未完成」清单
  /// 与界面上的提示框对不上（违反元宝 B6 的同源要求）。
  ///
  /// 状态配对时 key **带域前缀**（见 [TodoAgenda.stateKeyOf]），
  /// 两库的 `loan_due_1` 不会互相覆盖。
  final Map<InventoryDomain, TodoStateReader> todoReaders;

  /// 催办源（提供催办条目）。
  final List<ReminderSource> todoSources;

  /// V4.3（+37）：知识库读口（null = 无知识库能力 → 日报不出知识段）。
  ///
  /// 日报单份跨域（PM 拍板）：知识系统段与生活/工作内容共处一份日报，
  /// **有则显示、无则不出现**；前缀「小本本-…」由导出层负责。
  final KnowledgeDatabase? knowledgeReader;

  /// 判据状态存储。
  final ReportStateStore stateStore;

  /// 把日期格式化成 `yyyy-MM-dd`（**本地日期**，不用 UTC——用户看到的是本地那天）。
  static String formatDate(DateTime date) {
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }

  /// `HH:mm`（处理时间用）。
  static String formatTime(int? ms) {
    if (ms == null) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final h = d.hour.toString().padLeft(2, '0');
    final m = d.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  /// V4.5.2（+51）：报告周期（日报/周报/月报/年报）。
  /// 周=周一起 7 天；月=自然月；年=自然年。纯枚举，无 IO。
  static const List<ReportPeriod> allPeriods = <ReportPeriod>[
    ReportPeriod.day,
    ReportPeriod.week,
    ReportPeriod.month,
    ReportPeriod.year,
  ];

  /// 周期标签（UI 切换 chips + 正文标题用）。
  static String periodLabel(ReportPeriod p) => switch (p) {
        ReportPeriod.day => '日报',
        ReportPeriod.week => '周报',
        ReportPeriod.month => '月报',
        ReportPeriod.year => '年报',
      };

  /// 周期边界：给定区间内任一日期，返回该周期的 [start, end)（end 不含）。
  /// 周从周一 00:00 起算；月从 1 号；年从 1 月 1 号。纯函数可测。
  static List<DateTime> periodRange(ReportPeriod period, DateTime date) {
    final d = DateTime(date.year, date.month, date.day);
    switch (period) {
      case ReportPeriod.day:
        return <DateTime>[d, d.add(const Duration(days: 1))];
      case ReportPeriod.week:
        final monday = d.subtract(Duration(days: d.weekday - 1));
        return <DateTime>[monday, monday.add(const Duration(days: 7))];
      case ReportPeriod.month:
        return <DateTime>[
          DateTime(d.year, d.month),
          DateTime(d.year, d.month + 1),
        ];
      case ReportPeriod.year:
        return <DateTime>[DateTime(d.year), DateTime(d.year + 1)];
    }
  }

  /// 周期正文标题（如「小本本周报 · 2026-W49（11-30~12-06）」）。
  static String periodTitle(ReportPeriod period, DateTime date) {
    final key = formatDate(date);
    final range = periodRange(period, date);
    final span = '${formatDate(range[0])}~${formatDate(
          range[1].subtract(const Duration(days: 1)),
        )}';
    return switch (period) {
      ReportPeriod.day => '小本本日报 · $key',
      ReportPeriod.week =>
        '小本本周报 · ${_isoWeekKey(range[0])}（$span）',
      ReportPeriod.month => '小本本月报 · ${date.year}-${_pad(date.month)}（$span）',
      ReportPeriod.year => '小本本年报 · ${date.year}（$span）',
    };
  }

  /// 文件名键：日报 yyyy-MM-dd；周报 yyyy-Www；月报 yyyy-MM；年报 yyyy。
  static String periodFileStamp(ReportPeriod period, DateTime date) =>
      switch (period) {
        ReportPeriod.day => formatDate(date),
        ReportPeriod.week =>
          _isoWeekKey(periodRange(ReportPeriod.week, date)[0]),
        ReportPeriod.month => '${date.year}-${_pad(date.month)}',
        ReportPeriod.year => '${date.year}',
      };

  static String _pad(int n) => n.toString().padLeft(2, '0');

  /// ISO 周键 `yyyy-Www`（周一的 ISO week number）。
  static String _isoWeekKey(DateTime monday) {
    // ISO 8601：该周四所在年即 iso 年；第 1 周含首个周四。
    final thursday = monday.add(const Duration(days: 3));
    final isoYear = thursday.year;
    final jan4 = DateTime(isoYear, 1, 4);
    final week1Monday =
        jan4.subtract(Duration(days: jan4.weekday - 1));
    final week = monday.difference(week1Monday).inDays ~/ 7 + 1;
    return '$isoYear-W${_pad(week)}';
  }

  /// 每天首次打开 App 时调用：昨天没日报就补生成，返回是否真的生成了。
  ///
  /// 判重：已处理过的日期集合里**已有昨天** → 跳过（连开 20 次只生成 1 次；
  /// 系统时间回拨到昨天也跳过）。
  Future<bool> ensureYesterdayReport({DateTime? now}) async {
    final today = now ?? DateTime.now();
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    final key = formatDate(yesterday);
    final handled = await stateStore.handledDates();
    if (handled.contains(key)) return false;

    final existing = await reminders.getDailyReport(key);
    if (existing != null) {
      // 已经有日报（手动生成过）→ 只补判据，不重复生成。
      await stateStore.markHandled(key);
      return false;
    }

    final content = await buildContent(yesterday);
    await reminders.saveDailyReport(key, content);
    await stateStore.markHandled(key);
    return true;
  }

  /// 生成某天的日报正文（Markdown）。
  Future<String> buildContent(DateTime date) async {
    final key = formatDate(date);
    final buffer = StringBuffer();
    buffer.writeln('# 小本本日报 · $key');
    buffer.writeln();

    // V4.5.2（+51 PM 拍板）：正文统一「中文编号六段式」——
    // 一、未完成 / 二、今日进行中 / 三、已完成 / 四、明日前瞻 /
    // 五、仓储动态 / 六、账目快照；段标题带「：」，条目无 `- ` 前缀。
    // 页面顶部「日期：yyyy-MM-dd」由 UI 单独渲染，不进正文。
    // ① 催办四区——与概览日报签同源（共用 _loadAllItems，不另开查询）。
    final sections = await loadFourSections(date);

    // 第一段：今日待办未完成。
    buffer.writeln('一、未完成 · 今日待办未完成：');
    if (sections.pending.isEmpty) {
      buffer.writeln('今日没有待办未完成的条目');
    } else {
      for (final item in sections.pending) {
        // 标红标记：Markdown 无颜色语法，用 `!!` 前缀；
        // .docx 走 OOXML 真红色（见 buildDocx）。+51 去 `- [ ]` 前缀。
        buffer.writeln('!!${item.entry.title}'
            '${item.summary.isEmpty ? '' : '｜${item.summary}'}');
      }
    }
    buffer.writeln();

    // 第二段：今日进行中（用户主动标记的中间态）。
    buffer.writeln('二、今日进行中：');
    if (sections.inProgress.isEmpty) {
      buffer.writeln('今日没有进行中的条目');
    } else {
      for (final item in sections.inProgress) {
        buffer.writeln('${item.entry.title}'
            '${item.summary.isEmpty ? '' : '｜${item.summary}'}');
      }
    }
    buffer.writeln();

    // 第三段：今日完成。
    buffer.writeln('三、已完成 · 今日完成：');
    if (sections.done.isEmpty) {
      buffer.writeln('今日没有已完成的条目');
    } else {
      for (final item in sections.done) {
        final time = formatTime(item.doneAt);
        buffer.writeln('${item.entry.title}'
            '${time.isEmpty ? '' : '（处理于 $time）'}'
            '${item.summary.isEmpty ? '' : '｜${item.summary}'}');
      }
    }
    buffer.writeln();

    // 第四段：明日前瞻（严格明天一天、只读，导出标注「明日待办」）。
    buffer.writeln('四、明日前瞻 · 明日待办（只读）：');
    if (sections.tomorrow.isEmpty) {
      buffer.writeln('明天没有待办条目');
    } else {
      for (final item in sections.tomorrow) {
        buffer.writeln('${item.entry.title}'
            '${item.summary.isEmpty ? '' : '｜${item.summary}'}');
      }
    }
    buffer.writeln();

    // ② 当日仓储动态（复用周期口径的 [dynamicsInRange]，区间=当天）。
    buffer.writeln('五、仓储动态：');
    final dayStart = DateTime(date.year, date.month, date.day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    final dynamics = await dynamicsInRange(dayStart, dayEnd);
    if (dynamics.isEmpty) {
      buffer.writeln('今日没有仓储变动');
    } else {
      for (final line in dynamics) {
        buffer.writeln(line);
      }
    }
    buffer.writeln();

    // ③ 概览数字快照（两域）
    buffer.writeln('六、账目快照：');
    for (final snapshot in await readSnapshots()) {
      buffer.writeln('${snapshot.domain.label}：在库 ${snapshot.stock}｜在借 ${snapshot.lent}'
          '｜废弃未恢复 ${snapshot.discardedPending}｜总拥有 ${snapshot.totalOwned}'
          '｜${snapshot.isBalanced ? '账平' : '账不平'}');
    }

    // ②′ 知识系统段（+37 PM 拍板 + +51 排版）：单份跨域日报、有则显示无则不出现。
    // 拍板六段之后作「七、」，有知识条目才追加，不挤占截图六段编号。
    final knowledgeLines = await _knowledgeSectionLines(date);
    if (knowledgeLines.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('七、今日学习：');
      for (final line in knowledgeLines) {
        buffer.writeln(line.replaceFirst(RegExp(r'^- '), ''));
      }
    }

    return buffer.toString();
  }

  /// 周期内仓储动态（借出/归还/废弃），按 [start, end) 过滤，返回可直写正文的行。
  /// 日报与周/月/年报共用此口径（+51 抽取，避免两处漂移）。
  Future<List<String>> dynamicsInRange(DateTime start, DateTime end) async {
    final startMs = start.millisecondsSinceEpoch;
    final endMs = end.millisecondsSinceEpoch;
    final dynamics = <String>[];
    final loans = await storage.getAllLoans();
    for (final loan in loans) {
      if (loan.borrowedAt >= startMs && loan.borrowedAt < endMs) {
        dynamics.add('借出：${loan.itemName} → ${loan.borrowerName}（${loan.quantity} 个）');
      }
      final returned = loan.returnedAt;
      if (returned != null && returned >= startMs && returned < endMs) {
        dynamics.add('归还：${loan.itemName} ← ${loan.borrowerName}');
      }
    }
    final discards = await storage.getDiscards(includeRestored: true);
    for (final discard in discards) {
      if (discard.discardedAt >= startMs && discard.discardedAt < endMs) {
        dynamics.add('废弃：${discard.itemName}（${discard.quantity} 个）');
      }
    }
    return dynamics;
  }

  /// 周期汇总（V4.5.2 +51 周报/月报/年报，实时汇总那段时间的记录）。
  ///
  /// 与日报同一套中文编号六段式，区别：
  /// * 四段待办按**周期区间**聚合（完成=done_at 落在区间；未完成=due 落在区间
  ///   且未处理；进行中=当前仍 in_progress；下期前瞻=紧接的等长区间 due）；
  /// * 仓储动态走 [dynamicsInRange]（同一口径）；
  /// * 账目快照取**当前**读数（数据层不存历史快照，标注为「当前」不冒充历史）；
  /// * 知识段取区间内 learned_at，作「七、」有则显示。
  Future<String> buildPeriodContent(ReportPeriod period, DateTime date) async {
    final range = periodRange(period, date);
    final start = range[0];
    final end = range[1];
    final nextEnd = end.add(end.difference(start));
    final label = periodLabel(period);
    final buffer = StringBuffer();
    buffer.writeln('# ${periodTitle(period, date)}');
    buffer.writeln();

    final all = await _loadAllItems();
    final startMs = start.millisecondsSinceEpoch;
    final endMs = end.millisecondsSinceEpoch;
    final nextEndMs = nextEnd.millisecondsSinceEpoch;
    int? dayOf(TodoAgendaItem i) {
      final due = i.sourceDueAt;
      return due == null ? null : TodoAgenda.dateOnly(due);
    }
    final todayKey = TodoAgenda.dateOnly(startMs);
    final endKey = TodoAgenda.dateOnly(endMs - 1);
    final nextKey = TodoAgenda.dateOnly(endMs);
    final nextEndKey = TodoAgenda.dateOnly(nextEndMs - 1);

    final pending = all
        .where((i) =>
            !i.isDone &&
            !i.isInProgress &&
            dayOf(i) != null &&
            dayOf(i)! >= todayKey &&
            dayOf(i)! <= endKey)
        .toList();
    final inProgress = all.where((i) => i.isInProgress).toList();
    final done = all
        .where((i) =>
            i.doneAt != null &&
            i.doneAt! >= startMs &&
            i.doneAt! < endMs)
        .toList();
    final upcoming = all
        .where((i) =>
            !i.isDone &&
            !i.isInProgress &&
            dayOf(i) != null &&
            dayOf(i)! >= nextKey &&
            dayOf(i)! <= nextEndKey)
        .toList();

    String itemLine(TodoAgendaItem i) => '${i.entry.title}'
        '${i.summary.isEmpty ? '' : '｜${i.summary}'}';

    buffer.writeln('一、未完成 · $label待办未完成：');
    if (pending.isEmpty) {
      buffer.writeln('本周期没有待办未完成的条目');
    } else {
      for (final i in pending) {
        buffer.writeln('!!${itemLine(i)}');
      }
    }
    buffer.writeln();

    buffer.writeln('二、进行中：');
    if (inProgress.isEmpty) {
      buffer.writeln('本周期没有进行中的条目');
    } else {
      for (final i in inProgress) {
        buffer.writeln(itemLine(i));
      }
    }
    buffer.writeln();

    buffer.writeln('三、已完成 · 本$label完成（${done.length} 条）：');
    if (done.isEmpty) {
      buffer.writeln('本周期没有已完成的条目');
    } else {
      for (final i in done) {
        final dateTag = formatDate(
            DateTime.fromMillisecondsSinceEpoch(i.doneAt!));
        buffer.writeln('$dateTag ${itemLine(i)}（处理于 ${formatTime(i.doneAt)}）');
      }
    }
    buffer.writeln();

    buffer.writeln('四、下期前瞻 · 待办（只读）：');
    if (upcoming.isEmpty) {
      buffer.writeln('下周期没有待办条目');
    } else {
      for (final i in upcoming) {
        buffer.writeln(itemLine(i));
      }
    }
    buffer.writeln();

    buffer.writeln('五、仓储动态：');
    final dynamics = await dynamicsInRange(start, end);
    if (dynamics.isEmpty) {
      buffer.writeln('本周期没有仓储变动');
    } else {
      for (final line in dynamics) {
        buffer.writeln(line);
      }
    }
    buffer.writeln();

    buffer.writeln('六、账目快照（当前）：');
    for (final snapshot in await readSnapshots()) {
      buffer.writeln('${snapshot.domain.label}：在库 ${snapshot.stock}｜在借 ${snapshot.lent}'
          '｜废弃未恢复 ${snapshot.discardedPending}｜总拥有 ${snapshot.totalOwned}'
          '｜${snapshot.isBalanced ? '账平' : '账不平'}');
    }

    final knowledgeLines = await _knowledgeSectionLinesInRange(start, end);
    if (knowledgeLines.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('七、本周期学习：');
      for (final line in knowledgeLines) {
        buffer.writeln(line);
      }
    }
    return buffer.toString();
  }

  /// 知识段行（区间版）：[start, end) 内 learned_at 的条目。
  Future<List<String>> _knowledgeSectionLinesInRange(
      DateTime start, DateTime end) async {
    final reader = knowledgeReader;
    if (reader == null) return const <String>[];
    final rows = await reader.timeline(
      dayStartMs: start.millisecondsSinceEpoch,
      dayEndMs: end.millisecondsSinceEpoch,
    );
    return _knowledgeLinesFromRows(rows);
  }

  /// 知识行拼装（日报单日与周期汇总共用）。
  List<String> _knowledgeLinesFromRows(List<Map<String, Object?>> rows) {
    final lines = <String>[];
    for (final row in rows) {
      final title = row['title'] as String? ?? '';
      final source = row['source'] as String?;
      final core = row['core_summary'] as String? ?? '';
      final m = row['maturity'] as int?;
      final template = row['template'] as String?;
      final fruit = m == 2 ? '🔴' : m == 1 ? '🟡' : '🟤';
      final prefix = (template ?? '').isEmpty
          ? ''
          : '${_templateLabel(template!)}·';
      final parts = <String>[
        '- $prefix$title $fruit',
        if ((source ?? '').isNotEmpty) '（来源：$source）',
        if (core.isNotEmpty) '——$core',
      ];
      lines.add(parts.join(' ').replaceFirst(RegExp(r'^- '), ''));
    }
    return lines;
  }

  /// 知识段行（[date] 当天 learned_at 的条目；前缀用模板名区分，如
  /// 「写作手法拆解·《白夜行》」）。条目格式：标题 + 来源 + 一句话核心 +
  /// 成熟度 🟤🟡🔴。没有知识库能力或当天没条目 → 空列表（段不出现）。
  Future<List<String>> _knowledgeSectionLines(DateTime date) async {
    final reader = knowledgeReader;
    if (reader == null) return const <String>[];
    final dayStart = DateTime(date.year, date.month, date.day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    final rows = await reader.timeline(
      dayStartMs: dayStart.millisecondsSinceEpoch,
      dayEndMs: dayEnd.millisecondsSinceEpoch,
    );
    final lines = <String>[];
    for (final row in rows) {
      final title = row['title'] as String? ?? '';
      final source = row['source'] as String?;
      final core = row['core_summary'] as String? ?? '';
      final m = row['maturity'] as int?;
      final template = row['template'] as String?;
      final fruit = m == 2 ? '🔴' : m == 1 ? '🟡' : '🟤';
      final prefix = (template ?? '').isEmpty
          ? ''
          : '${_templateLabel(template!)}·';
      final parts = <String>[
        '- $prefix$title $fruit',
        if ((source ?? '').isNotEmpty) '（来源：$source）',
        if (core.isNotEmpty) '——$core',
      ];
      lines.add(parts.join(' '));
    }
    return lines;
  }

  /// 模板名（与知识页创作区口径一致）。
  static String _templateLabel(String key) {
    switch (key) {
      case 'technique':
        return '写作手法拆解';
      case 'scene':
        return '情景描写积累';
      case 'material':
        return '素材本';
      case 'practice':
        return '我的写作练习';
    }
    return key;
  }

  /// 取全部催办条目（source + state 配对 + 排序），**不做日期过滤**。
  ///
  /// V4.1.4：这是「同源」的唯一取数口——`loadAgenda`（界面/旧导出）与
  /// 四区导出都基于它，不另开数据库查询。四区只在其上按状态/日期过滤。
  Future<List<TodoAgendaItem>> _loadAllItems() async {
    if (todoSources.isEmpty) return const <TodoAgendaItem>[];
    // 状态：**逐域读**（todo_states 每库一张表），合并时 key 带域前缀。
    final states = <String, TodoState>{};
    for (final domain in InventoryDomain.values) {
      final reader = todoReaders[domain];
      if (reader == null) continue;
      for (final state in await reader.loadStates()) {
        states[TodoAgenda.stateKeyOf(domain, state.entryKey)] = state;
      }
    }
    // 单域快捷口（未配 todoReaders 时用）：按生活域算。
    final legacy = todoReader;
    if (legacy != null && todoReaders.isEmpty) {
      for (final state in await legacy.loadStates()) {
        states[TodoAgenda.stateKeyOf(InventoryDomain.life, state.entryKey)] =
            state;
      }
    }
    final items = <TodoAgendaItem>[];
    for (final source in todoSources) {
      final isSystem = source.id.startsWith('loan_due_');
      for (final entry in await source.loadEntries()) {
        final state =
            states[TodoAgenda.stateKeyOf(entry.domain, entry.stateKey)];
        items.add(TodoAgendaItem(
          entry: entry,
          state: state,
          sourceDisplayName: source.displayName,
          isSystemHint: isSystem,
        ));
      }
    }
    // 排序口径与界面同源（裁定①：优先级高 → 中 → 低）。
    TodoAgenda.sortByPriority(items);
    return items;
  }

  /// 读取某日的催办条目（条目 + 状态配对），**口径与界面同源**。
  ///
  /// [date] = 报告日期。判定用该日 23:59 作为基准（日报讲的是「那天的事」）。
  Future<List<TodoAgendaItem>> loadAgenda(DateTime date) async {
    final all = await _loadAllItems();
    if (all.isEmpty) return all;
    final basis = DateTime(date.year, date.month, date.day, 23, 59, 59);
    return all.where((i) => i.isInAgenda(basis)).toList();
  }

  /// V4.5.6（+55）：**已完成记录归档**——按完成日期查某天勾掉的待办。
  ///
  /// ## 口径（PM 拍板）
  ///
  /// - 完成当天：仍在催办区显示「已完成」态（[TodoAgenda.isInAgenda] 第③条）；
  /// - 跨到第二天：完成日期 ≠ 当天 → 自动从催办区隐藏（第⓪条），**静默**，不弹提示；
  /// - 移出的项**不是删除**：`todo_states.done_at` 原样保留，这里按日期查得回；
  /// - 日报「已完成」统计不变——本方法与 `loadFourSections().done` **同源**
  ///   （都用 `_loadAllItems()` + `dateOnly(doneAt)==dateOnly(date)`），
  ///   归档只是「查看入口」，不新写任何状态。
  ///
  /// 数据源是 [todoSources] 配对后的条目。注意：`todo_states` 是完成的权威源，
  /// 但源条目若已消失（借出已归还 → `LoanDueReminderSource` 跳过、
  /// 仓储状态已变更 → 不再超阈值），从源侧就查不到——这是既有边界。
  /// 归档以「界面上还能认出的已完成项」为准，与日报完成段逐条一致。
  Future<List<TodoAgendaItem>> loadDoneArchive(DateTime date) async {
    final all = await _loadAllItems();
    final day = TodoAgenda.dateOnly(date.millisecondsSinceEpoch);
    final done = all
        .where((i) =>
            i.isDone &&
            i.doneAt != null &&
            TodoAgenda.dateOnly(i.doneAt!) == day)
        .toList();
    // 完成时间倒序（最近勾的在前），与归档「按日期查」的直觉一致。
    done.sort((a, b) => (b.doneAt ?? 0).compareTo(a.doneAt ?? 0));
    return done;
  }

  /// V4.1.4：日报导出四区（纯导出层，界面两框不动）。
  ///
  /// 四段顺序：今日待办未完成 → 今日进行中 → 今日完成 → 明日前瞻。
  /// 全部基于 [_loadAllItems] 同源取数，不另开查询。
  Future<FourSections> loadFourSections(DateTime date) async {
    final all = await _loadAllItems();
    final today = TodoAgenda.dateOnly(date.millisecondsSinceEpoch);
    final tomorrow =
        TodoAgenda.dateOnly(DateTime(date.year, date.month, date.day + 1)
            .millisecondsSinceEpoch);

    int? dayOf(TodoAgendaItem i) {
      final due = i.sourceDueAt;
      return due == null ? null : TodoAgenda.dateOnly(due);
    }

    // ① 今日待办未完成：due_at=今天 + 未处理（pending，含从未处理）。
    final pending = all
        .where((i) => !i.isDone && !i.isInProgress && dayOf(i) == today)
        .toList();
    // ② 今日进行中：status=in_progress（用户主动标记，不限到期日）。
    final inProgress = all.where((i) => i.isInProgress).toList();
    // ③ 今日完成：done_at=今天（毫秒时间戳按自然日折）。
    final done = all
        .where((i) =>
            i.doneAt != null &&
            TodoAgenda.dateOnly(i.doneAt!) == today)
        .toList();
    // ④ 明日前瞻：严格 dateOnly(due_at)==明天 + pending，只读展示。
    //    只共用 dateOnly / 排序 / pending 判定，不套 isInAgenda 的提前量。
    final tomorrowPreview = all
        .where((i) =>
            !i.isDone && !i.isInProgress && dayOf(i) == tomorrow)
        .toList();
    return FourSections(
      pending: pending,
      inProgress: inProgress,
      done: done,
      tomorrow: tomorrowPreview,
    );
  }

  /// 两域概览快照。
  Future<List<DomainOverview>> readSnapshots() async {
    final life = await overview.read(InventoryDomain.life);
    final work = await overview.read(InventoryDomain.work);
    return <DomainOverview>[life, work];
  }

  /// 导出 Markdown 字节。[period] 默认日报；周/月/年报走周期汇总。
  Future<Uint8List> buildMarkdown(DateTime date,
      {ReportPeriod period = ReportPeriod.day}) async {
    final content = period == ReportPeriod.day
        ? await buildContent(date)
        : await buildPeriodContent(period, date);
    return Uint8List.fromList(utf8.encode(content));
  }

  /// 周期汇总的 docx（周/月/年报）：正文逐行转 DocxLine，`!!` 未完项标红。
  Future<Uint8List> _buildPeriodDocx(ReportPeriod period, DateTime date) async {
    final content = await buildPeriodContent(period, date);
    final lines = <DocxLine>[];
    for (final raw in content.split('\n')) {
      if (raw.startsWith('# ')) continue; // 标题走 DocxWriter.title。
      if (raw.isEmpty) {
        lines.add(const DocxLine(''));
      } else if (raw.startsWith('!!')) {
        lines.add(DocxLine(raw.substring(2), red: true));
      } else {
        lines.add(DocxLine(raw));
      }
    }
    return DocxWriter.buildLines(
      title: periodTitle(period, date),
      lines: lines,
    );
  }

  /// 导出 docx 字节（**零新增依赖**，自研最小 OOXML 生成）。
  ///
  /// 未完成清单**真标红**（OOXML `<w:color w:val="FF0000"/>`）。
  Future<Uint8List> buildDocx(DateTime date,
      {ReportPeriod period = ReportPeriod.day}) async {
    if (period != ReportPeriod.day) return _buildPeriodDocx(period, date);
    final key = formatDate(date);
    final sections = await loadFourSections(date);

    // V4.5.2（+51）：与 buildContent 同一套「中文编号六段式」——
    // 一~六 顺序、段标题带「：」、条目无前缀；未完成仍走 OOXML 真标红。
    final lines = <DocxLine>[];
    // 第一段：今日待办未完成（标红）。
    lines.add(const DocxLine('一、未完成 · 今日待办未完成：'));
    if (sections.pending.isEmpty) {
      lines.add(const DocxLine('今日没有待办未完成的条目'));
    } else {
      for (final item in sections.pending) {
        lines.add(DocxLine(
          '${item.entry.title}'
          '${item.summary.isEmpty ? '' : '｜${item.summary}'}',
          red: true,
        ));
      }
    }
    lines.add(const DocxLine(''));

    // 第二段：今日进行中。
    lines.add(const DocxLine('二、今日进行中：'));
    if (sections.inProgress.isEmpty) {
      lines.add(const DocxLine('今日没有进行中的条目'));
    } else {
      for (final item in sections.inProgress) {
        lines.add(DocxLine('${item.entry.title}'
            '${item.summary.isEmpty ? '' : '｜${item.summary}'}'));
      }
    }
    lines.add(const DocxLine(''));

    // 第三段：今日完成。
    lines.add(const DocxLine('三、已完成 · 今日完成：'));
    if (sections.done.isEmpty) {
      lines.add(const DocxLine('今日没有已完成的条目'));
    } else {
      for (final item in sections.done) {
        final time = formatTime(item.doneAt);
        lines.add(DocxLine('${item.entry.title}'
            '${time.isEmpty ? '' : '（处理于 $time）'}'
            '${item.summary.isEmpty ? '' : '｜${item.summary}'}'));
      }
    }
    lines.add(const DocxLine(''));

    // 第四段：明日前瞻（只读）。
    lines.add(const DocxLine('四、明日前瞻 · 明日待办（只读）：'));
    if (sections.tomorrow.isEmpty) {
      lines.add(const DocxLine('明天没有待办条目'));
    } else {
      for (final item in sections.tomorrow) {
        lines.add(DocxLine('${item.entry.title}'
            '${item.summary.isEmpty ? '' : '｜${item.summary}'}'));
      }
    }
    lines.add(const DocxLine(''));

    // 第五段：仓储动态（从 buildContent 正文取行，同源自带『五、』标题不重复）。
    final content = await buildContent(date);
    final dynamics = <String>[];
    final inDynamics = content.contains('五、仓储动态：');
    if (inDynamics) {
      final start = content.indexOf('五、仓储动态：');
      final end = content.indexOf('六、账目快照：');
      if (end > start) {
        final block = content.substring(start, end);
        for (final raw in block.split('\n')) {
          final t = raw.trim();
          if (t.isEmpty || t.startsWith('五、')) continue;
          dynamics.add(t);
        }
      }
    }
    lines.add(const DocxLine('五、仓储动态：'));
    if (dynamics.isEmpty) {
      lines.add(const DocxLine('今日没有仓储变动'));
    } else {
      for (final d in dynamics) {
        lines.add(DocxLine(d));
      }
    }
    lines.add(const DocxLine(''));

    // 第六段：账目快照。
    lines.add(const DocxLine('六、账目快照：'));
    for (final snapshot in await readSnapshots()) {
      lines.add(DocxLine('${snapshot.domain.label}：在库 ${snapshot.stock}｜在借 ${snapshot.lent}'
          '｜废弃未恢复 ${snapshot.discardedPending}｜总拥有 ${snapshot.totalOwned}'
          '｜${snapshot.isBalanced ? '账平' : '账不平'}'));
    }

    // 第七段（有则显示）：今日学习。
    final knowledgeLines = await _knowledgeSectionLines(date);
    if (knowledgeLines.isNotEmpty) {
      lines.add(const DocxLine(''));
      lines.add(const DocxLine('七、今日学习：'));
      for (final line in knowledgeLines) {
        lines.add(DocxLine(line.replaceFirst(RegExp(r'^- '), '')));
      }
    }

    return DocxWriter.buildLines(
      title: '小本本日报 · $key',
      lines: lines,
    );
  }
}

/// V4.5.2（+51）：报告周期枚举（日报/周报/月报/年报）。
enum ReportPeriod { day, week, month, year }

/// V4.1.4：日报导出四区数据（纯导出层的中间结构）。
class FourSections {
  const FourSections({
    required this.pending,
    required this.inProgress,
    required this.done,
    required this.tomorrow,
  });

  /// 今日待办未完成（due_at=今天 + pending）。
  final List<TodoAgendaItem> pending;

  /// 今日进行中（status=in_progress）。
  final List<TodoAgendaItem> inProgress;

  /// 今日完成（done_at=今天）。
  final List<TodoAgendaItem> done;

  /// 明日前瞻（严格 due_at=明天 + pending，只读）。
  final List<TodoAgendaItem> tomorrow;
}
