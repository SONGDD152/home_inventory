import 'package:flutter/material.dart';

import '../data/backup_gateway.dart';
import '../data/daily_report_service.dart';
import '../domain/todo_agenda.dart';
import 'text_length_hint.dart';

/// V4.0：日报页（查看 / 编辑 / 导出）。
///
/// 导出两种格式：
///  * `.md` —— 零新增依赖（复用 [BackupGateway.saveBytesToDevice]）；
///  * `.docx` —— 自研最小 OOXML 生成器（**不引任何原生插件**）。
class DailyReportPage extends StatefulWidget {
  const DailyReportPage({
    super.key,
    required this.service,
    this.gateway,
    this.date,
  });

  /// 日报服务（生成内容 + 导出字节）。
  final DailyReportService service;

  /// 备份网关（保存到手机 / 分享）。
  final BackupGateway? gateway;

  /// 报告日期（默认今天）。
  final DateTime? date;

  @override
  State<DailyReportPage> createState() => _DailyReportPageState();
}

class _DailyReportPageState extends State<DailyReportPage> {
  late DateTime _date = widget.date ?? DateTime.now();
  final TextEditingController _controller = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  // V4.5.2（+51）：日报/周报/月报/年报切换，默认日报（旧行为不变）。
  ReportPeriod _period = ReportPeriod.day;
  // V4.5.6（+55）：已完成记录归档面板（只读按日期查，不弹提示、不改状态）。
  bool _showDoneArchive = false;
  List<TodoAgendaItem> _doneArchive = const <TodoAgendaItem>[];
  bool _archiveLoading = false;

  BackupGateway get _gateway => widget.gateway ?? SystemBackupGateway();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 当前周期的保存 key（周/月/年报加前缀，互不覆盖、也不覆盖日报）。
  String get _reportKey {
    final day = DailyReportService.formatDate(_date);
    return switch (_period) {
      ReportPeriod.day => day,
      ReportPeriod.week => 'week:$day',
      ReportPeriod.month => 'month:$day',
      ReportPeriod.year => 'year:$day',
    };
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    var content = '';
    final existing = await widget.service.reminders.getDailyReport(_reportKey);
    if (existing != null) {
      content = existing.contentMd;
    } else {
      content = _period == ReportPeriod.day
          ? await widget.service.buildContent(_date)
          : await widget.service.buildPeriodContent(_period, _date);
    }
    if (!mounted) return;
    setState(() {
      _controller.text = content;
      _loading = false;
    });
  }

  /// 切换周期：保存 key 与正文都随周期重取（编辑不串档）。
  Future<void> _switchPeriod(ReportPeriod p) async {
    if (p == _period) return;
    setState(() => _period = p);
    await _load();
  }

  Future<void> _pickDate() async {
    final picked = await _pickDateFrom(_date);
    if (picked == null) return;
    setState(() => _date = picked);
    await _load();
    // V4.5.6（+55）：归档面板开着时同步刷新归档（同日期，保持一致）。
    if (_showDoneArchive) await _loadDoneArchive();
  }

  /// V4.5.6（+55）：打开/关闭「已完成记录」归档面板。
  ///
  /// 只读查看：按当前 [_date] 查那天勾掉的待办，静默处理，不弹提示、
  /// 不改任何状态（日报完成量统计也不受影响）。
  Future<void> _toggleDoneArchive() async {
    final next = !_showDoneArchive;
    setState(() => _showDoneArchive = next);
    if (next) await _loadDoneArchive();
  }

  Future<void> _loadDoneArchive() async {
    setState(() => _archiveLoading = true);
    final items = await widget.service.loadDoneArchive(_date);
    if (!mounted) return;
    setState(() {
      _doneArchive = items;
      _archiveLoading = false;
    });
  }

  /// V4.5.2（+51）：导出日期选择——与「查看日期」分开，
  /// 导出时弹日历选哪天，选中日期只用于本次导出，不改页面当前 [_date]。
  /// 取消（返回 null）= 不导出。
  /// 导出文件名：日报沿用旧格式 `小本本日报-yyyy-MM-dd.ext`（回归锁），
  /// 周/月/年报按周期键命名，互不覆盖。
  String _fileName(DateTime date, String ext) {
    final stamp = DailyReportService.periodFileStamp(_period, date);
    final label = DailyReportService.periodLabel(_period);
    return '小本本$label-$stamp.$ext';
  }

  Future<DateTime?> _pickExportDate() =>
      _pickDateFrom(_date);

  Future<DateTime?> _pickDateFrom(DateTime initial) => showDatePicker(
        context: context,
        initialDate: initial,
        firstDate: DateTime.now().subtract(const Duration(days: 365)),
        lastDate: DateTime.now().add(const Duration(days: 30)),
      );

  Future<void> _save() async {
    setState(() => _busy = true);
    await widget.service.reminders.saveDailyReport(
      _reportKey,
      _controller.text,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('日报已保存。')),
    );
  }

  Future<void> _exportMarkdown() async {
    final exportDate = await _pickExportDate();
    if (exportDate == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final bytes = await widget.service.buildMarkdown(exportDate,
          period: _period);
      final name = _fileName(exportDate, 'md');
      final saved = await _gateway.saveBytesToDevice(name, bytes);
      if (!mounted) return;
      if (saved != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已保存：$name')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出失败：$e')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  Future<void> _exportDocx() async {
    final exportDate = await _pickExportDate();
    if (exportDate == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final bytes = await widget.service.buildDocx(exportDate,
          period: _period);
      final name = _fileName(exportDate, 'docx');
      final saved = await _gateway.saveBytesToDevice(name, bytes);
      if (!mounted) return;
      if (saved != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已保存：$name')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出失败：$e')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  /// V4.5.6（+55）：已完成记录面板。
  ///
  /// 「完成日期 = [_date]」的待办清单，隔天从催办区移出的项在这里按日期找回。
  /// 只读：不提供勾选/恢复入口（PM 口径「嫌复杂就只留查看」），
  /// 静默：无 SnackBar、无气泡，不改变任何状态。
  Widget _doneArchivePanel() {
    final day = DailyReportService.formatDate(_date);
    return Container(
      key: const Key('done_archive_panel'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.green.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.green.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.archive_outlined,
                  size: 16, color: Colors.green.shade700),
              const SizedBox(width: 6),
              Text('已完成记录 · $day',
                  key: const Key('done_archive_title'),
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: Colors.green.shade800)),
            ],
          ),
          const SizedBox(height: 6),
          if (_archiveLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Text('加载中…', key: Key('done_archive_loading')),
            )
          else if (_doneArchive.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Text('这天没有已完成的记录。',
                  key: Key('done_archive_empty'),
                  style: TextStyle(fontSize: 12, color: Colors.grey)),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 168),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    for (var i = 0; i < _doneArchive.length; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Text(
                          '· ${_doneArchive[i].entry.title} · '
                          '${DailyReportService.formatTime(_doneArchive[i].doneAt)} · '
                          '${_doneArchive[i].sourceDisplayName}',
                          key: Key('done_archive_item_$i'),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('日报'),
        actions: <Widget>[
          // V4.5.6（+55）：已完成记录入口（隔天移出的项在这里按日期找回）。
          IconButton(
            key: const Key('report_done_archive'),
            tooltip: '已完成记录',
            onPressed: _loading ? null : _toggleDoneArchive,
            icon: Icon(_showDoneArchive
                ? Icons.archive
                : Icons.archive_outlined),
          ),
          IconButton(
            key: const Key('report_pick_date'),
            tooltip: '选日期',
            onPressed: _loading ? null : _pickDate,
            icon: const Icon(Icons.event),
          ),
        ],
      ),
      body: _loading
          // 静态文字而不是持续转的 CircularProgressIndicator：
          // 持续动画会让 widget 测试的 pumpAndSettle 永远等不到静止帧
          // （V4.1 批次 1 踩过的坑：概览页测试卡死 16 分钟）。
          ? const Center(child: Text('加载中…'))
          : Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: <Widget>[
                  // V4.5.2（+51）：日报/周报/月报/年报切换。
                  Wrap(
                    spacing: 6,
                    children: <Widget>[
                      for (final p in DailyReportService.allPeriods)
                        ChoiceChip(
                          key: Key('report_period_${p.name}'),
                          label: Text(DailyReportService.periodLabel(p),
                              style: const TextStyle(fontSize: 12)),
                          selected: _period == p,
                          onSelected: (_) => _switchPeriod(p),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(DailyReportService.periodTitle(_period, _date),
                      key: const Key('report_date_label')),
                  const SizedBox(height: 8),
                  // V4.5.6（+55）：已完成记录归档面板（只读、按日期查、静默）。
                  if (_showDoneArchive) _doneArchivePanel(),
                  Expanded(
                    child: TextField(
                      key: const Key('report_content'),
                      controller: _controller,
                      maxLines: null,
                      expands: true,
                      textAlignVertical: TextAlignVertical.top,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        hintText: '日报内容（可编辑）',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  if (longTextHint(_controller.text) != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        longTextHintText,
                        key: const Key('report_content_length_hint'),
                        style: const TextStyle(fontSize: 12, color: Colors.orange),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: <Widget>[
                      FilledButton(
                        key: const Key('report_save'),
                        onPressed: _busy ? null : _save,
                        child: const Text('保存'),
                      ),
                      OutlinedButton(
                        key: const Key('report_export_md'),
                        onPressed: _busy ? null : _exportMarkdown,
                        child: const Text('导出 .md'),
                      ),
                      OutlinedButton(
                        key: const Key('report_export_docx'),
                        onPressed: _busy ? null : _exportDocx,
                        child: const Text('导出 .docx'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}
