// ignore_for_file: deprecated_member_use
// Flutter 3.50 将 material.dart 标记为 deprecated，Material 组件本版本仍可用。
import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/backup_gateway.dart';
import '../data/knowledge_database.dart';
import '../data/library_database.dart';
import '../domain/knowledge_export.dart';
import 'library_page.dart';
import 'text_length_hint.dart';

/// V4.4.2（+41 P2-2）：跨域引用候选（只读快照，不写对方库）。
/// [domain] = life/work；[kind] = item/reminder；[targetId] = 对方库行 id；
/// [title] = 名称快照（存进 knowledge_refs.ref_title，不改被引用条目原文）。
class RefCandidate {
  const RefCandidate({
    required this.domain,
    required this.kind,
    required this.targetId,
    required this.title,
  });

  final String domain;
  final String kind;
  final int targetId;
  final String title;
}

/// 引用候选源回调（组合根从生活/工作域只读装配；null = 本版无候选源）。
typedef RefCandidatesLoader = Future<List<RefCandidate>> Function();

/// V4.3（+37 知识库功能）：知识系统页（顶栏第四栏的主体）。
///
/// PM 终审版（构想简报 + 开工回执七点）锁死口径：
/// * **三个页签**：今日学习摘要（时间线）／知识系统（树视图）／创作表达；
/// * 树三层封顶：学科 → 主题 → 条目；成熟度三档手动标
///   （🟤青果 🟡半熟 🔴熟果，app 不自动算）；
/// * 每条强制「一句话核心」——core_summary 为空不让保存
///   （对抗遗忘的防线，说不出来就是没消化）；
/// * 创作表达 = 学科根「创作表达」下 4 个系统预置主题
///   （写作手法拆解 / 情景描写积累 / 素材本 / 我的写作练习），
///   统一走 knowledge_entries 主表，模板特有字段进 knowledge_entry_meta
///   （键值对，模板标识 `_template`：technique / scene / material / practice）；
///   四主题可改名不可删；新建条目先选模板，表单按模板动态渲染；
/// * 写作练习（practice）成熟度固定 🔴熟果不给用户改（写完即完成，
///   不参与青果/半熟统计），字数自动统计只读；
/// * 起步原则：先粗后细、条目攒 10 条再分叉、每天一条——UI 不做分叉阻拦，
///   只在空态引导里体现。
///
/// 不做清单：不自动算成熟度、不自动生成一句话核心、不跨域混写
///（知识只写 knowledge.db）、不进顶栏/底栏之外的任何栏位。
class KnowledgePage extends StatefulWidget {
  const KnowledgePage({
    super.key,
    required this.store,
    this.gateway,
    this.refCandidatesLoader,
    this.libraryStore,
  });

  /// 知识库读写口（组合根注入；本页不持仓储、不碰 life/work）。
  final KnowledgeDatabase store;

  /// V4.4.1（+40）：系统分享/保存网关；null = 导出入口不可用（单测形态）。
  final BackupGateway? gateway;

  /// V4.4.2（+41 P2-2）：跨域引用候选源（只读；null = 无源时引用区只展示不添加）。
  final RefCandidatesLoader? refCandidatesLoader;

  /// V4.5.4（+53 图书馆）：图书馆读写口（null = 图书馆页签不显示）。
  /// 图书馆独立 library.db，页签嵌在知识区第 3 位（不占顶栏栏位）。
  final LibraryDatabase? libraryStore;

  @override
  State<KnowledgePage> createState() => _KnowledgePageState();
}

class _KnowledgePageState extends State<KnowledgePage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController =
      TabController(length: widget.libraryStore == null ? 3 : 4, vsync: this);

  /// 搜索关键词（树视图页签）。
  String _searchQuery = '';

  /// V4.4.1（+40 P2-9）：搜索结果筛选（纯 UI 过滤，查询仍全量）。
  /// 模块 = 条目 / 学科 / 主题；时间范围 = 全部 / 近 7 天 / 近 30 天；
  /// 标签 = 全部 / 已打标签（本仓标签无独立写入口，留筛选框架）。
  String _searchModuleFilter = '全部';
  String _searchTimeFilter = '全部';
  String _searchTagFilter = '全部';

  /// V4.4.0（+39 P1-3）：树视图每个主题下条目分批渲染数（首屏 50，
  /// 滚到底加 50）。**查询逻辑不变**——store.childrenOf 仍全量取，
  /// 这里只管「一次画多少」；搜索/统计/导出全不受影响。
  int _treeVisibleCount = 50;

  /// 时间线缓存（今日学习摘要页签）。
  List<Map<String, Object?>>? _timeline;

  /// 学科根缓存（树视图页签）。
  List<Map<String, Object?>>? _subjects;

  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final dayStart = DateTime.now();
    final start = DateTime(dayStart.year, dayStart.month, dayStart.day);
    final end = start.add(const Duration(days: 1));
    final timeline = await widget.store.timeline(
      dayStartMs: start.millisecondsSinceEpoch,
      dayEndMs: end.millisecondsSinceEpoch,
    );
    final subjects = await widget.store.subjects();
    if (!mounted) return;
    setState(() {
      _timeline = timeline;
      _subjects = subjects;
      _treeVisibleCount = 50;
      _loading = false;
    });
  }

  // ---------- 成熟度 ----------

  static String _maturityLabel(int? m) {
    if (m == 2) return '🔴熟果';
    if (m == 1) return '🟡半熟';
    return '🟤青果';
  }

  // ---------- 通用小组件 ----------

  Widget _emptyHint(String text, {String? actionLabel, VoidCallback? onAction}) =>
      Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.grey)),
              if (actionLabel != null && onAction != null)
                const SizedBox(height: 12),
              if (actionLabel != null && onAction != null)
                FilledButton.tonalIcon(
                  key: const Key('knowledge_empty_action'),
                  icon: const Icon(Icons.add, size: 16),
                  label: Text(actionLabel),
                  onPressed: onAction,
                ),
            ],
          ),
        ),
      );

  SnackBar _snack(String text) => SnackBar(content: Text(text));

  void _showError(Object e) {
    if (!mounted) return;
    final msg = e is ArgumentError ? '${e.message}' : '$e';
    ScaffoldMessenger.of(context).showSnackBar(_snack(msg));
  }

  /// 单行信息（详情/表单共用）：标题加粗 + 内容；内容空则整行不渲染
  ///（详情页空字段不占位不留空行——PM 终审口径）。
  List<Widget> _infoRows(List<(String, String?)> rows) {
    final out = <Widget>[];
    for (final (label, value) in rows) {
      final v = (value ?? '').trim();
      if (v.isEmpty) continue;
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: RichText(
          text: TextSpan(
            style: DefaultTextStyle.of(context)
                .style
                .copyWith(fontSize: 14.5, height: 1.5),
            children: <TextSpan>[
              TextSpan(
                text: '$label：',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              TextSpan(text: v),
            ],
          ),
        ),
      ));
    }
    return out;
  }

  /// 详情页行定义：固定两行 + 模板字段按定义序（空字段不占位不留空行）。
  List<(String, String?)> _detailRows(
      Map<String, Object?>? entry,
      Map<String, String> meta,
      String? template) {
    final fields = template == null
        ? const <(String, String, bool)>[]
        : _templateFields[template] ?? const <(String, String, bool)>[];
    return <(String, String?)>[
      ('来源', entry?['source'] as String?),
      ('一句话核心', entry?['core_summary'] as String?),
      // 模板字段按定义序分行。
      for (final (label, key, _) in fields) (label, meta[key]),
    ];
  }

  // ---------- 页签①：今日学习摘要（时间线） ----------

  Widget _buildTimelineTab() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final items = _timeline ?? const <Map<String, Object?>>[];
    if (items.isEmpty) {
      return _emptyHint('今天还没捞。\n每天一条，从一句话核心开始。');
    }
    return ListView.builder(
      key: const Key('knowledge_timeline_list'),
      padding: const EdgeInsets.all(16),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        final title = item['title'] as String? ?? '';
        final source = item['source'] as String?;
        final core = item['core_summary'] as String? ?? '';
        final m = item['maturity'] as int?;
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            key: Key('knowledge_timeline_item_$index'),
            title: Text('$title  ${_maturityLabel(m)}'),
            subtitle: core.isEmpty ? null : Text(core, maxLines: 2),
            trailing: (source ?? '').isEmpty
                ? null
                : Text(source!, style: const TextStyle(fontSize: 12)),
            onTap: () => _openEntryDetail(item['node_id'] as int),
          ),
        );
      },
    );
  }

  // ---------- 页签②：知识系统（树视图） ----------

  Widget _buildTreeTab() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: TextField(
            key: const Key('knowledge_search_field'),
            decoration: const InputDecoration(
              hintText: '搜标题 / 一句话核心 / 来源',
              prefixIcon: Icon(Icons.search),
              isDense: true,
              border: OutlineInputBorder(),
            ),
            onChanged: (v) => setState(() => _searchQuery = v),
          ),
        ),
        Expanded(
          child: _searchQuery.trim().isEmpty
              ? _buildSubjectTree()
              : _buildSearchResults(),
        ),
      ],
    );
  }

  Widget _buildSubjectTree() {
    final subjects = _subjects ?? const <Map<String, Object?>>[];
    if (subjects.isEmpty) {
      // V4.4.2（+41 P2-1）：空状态带操作按钮——刷新后若已从回收站恢复
      // 立即见到数据，不留无出路的空白页。
      return _emptyHint(
        '还没在这棵树上结果。若误删可到回收站恢复，或点下方刷新。',
        actionLabel: '刷新',
        onAction: _reload,
      );
    }
    // V4.4.0（+39 P1-3）：滚动到底再放一批（每主题 50 → 100 → 150…）。
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n is ScrollUpdateNotification && n.metrics.extentAfter < 120) {
          if (_treeVisibleCount < 100000) {
            setState(() => _treeVisibleCount += 50);
          }
        }
        return false;
      },
      child: ListView.builder(
        key: const Key('knowledge_tree_list'),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        itemCount: subjects.length,
        itemBuilder: (context, index) {
          final subject = subjects[index];
          return _SubjectTile(
            store: widget.store,
            node: subject,
            onChanged: _reload,
            onOpenEntry: _openEntryDetail,
            onAddEntry: _showAddEntrySheet,
            visibleCount: _treeVisibleCount,
          );
        },
      ),
    );
  }

  Future<List<Map<String, Object?>>> _runSearch() async {
    final q = _searchQuery.trim();
    // 红线：搜索走全量（limit: null），UI 层才截 100 条 + 细化提示。
    final entries = await widget.store.searchEntries(q, limit: null);
    final nodes = await widget.store.searchNodes(q, limit: null);
    return <Map<String, Object?>>[...nodes, ...entries];
  }

  Widget _buildSearchResults() {
    return FutureBuilder<List<Map<String, Object?>>>(
      future: _runSearch(),
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final all = snap.data!;
        if (all.isEmpty) return _emptyHint('没有命中的条目。');
        // V4.4.1（+40 P2-9）：按模块/时间/标签做纯 UI 过滤（查询仍全量）。
        final filtered = all.where((row) {
          final type = row['node_type'] as String? ?? '';
          final moduleOk = _searchModuleFilter == '全部' ||
              (_searchModuleFilter == '条目' && type == 'entry') ||
              (_searchModuleFilter == '学科' && type == 'subject') ||
              (_searchModuleFilter == '主题' && type == 'topic');
          final learnedAt = (row['learned_at'] as num?)?.toInt();
          final now = DateTime.now().millisecondsSinceEpoch;
          final timeOk = _searchTimeFilter == '全部' ||
              (learnedAt != null &&
                  (_searchTimeFilter == '近 7 天'
                      ? now - learnedAt <= 7 * 24 * 3600 * 1000
                      : now - learnedAt <= 30 * 24 * 3600 * 1000));
          // 标签维度：本仓 tags 表无写入口，全部/已打标签两档预留框架。
          final tagOk = _searchTagFilter == '全部';
          return moduleOk && timeOk && tagOk;
        }).toList();
        if (filtered.isEmpty) return _emptyHint('当前筛选下没有命中的条目。');
        // V4.4.0（+39 P1-3）：搜索结果 UI 只展示前 100 条，超出给提示。
        // 查询本身仍全量（_runSearch 传 limit: null），统计/导出不受影响。
        final rows = filtered.length > 100 ? filtered.sublist(0, 100) : filtered;
        return Column(
          children: <Widget>[
            // 筛选条（三行 DropdownButton，纯 UI 状态，不触发 DB 查询）。
            Wrap(
              spacing: 8,
              children: <Widget>[
                _filterDropdown('模块', <String>['全部', '条目', '学科', '主题'],
                    _searchModuleFilter, (v) => setState(() => _searchModuleFilter = v!),
                    'knowledge_search_filter_module'),
                _filterDropdown('时间', <String>['全部', '近 7 天', '近 30 天'],
                    _searchTimeFilter, (v) => setState(() => _searchTimeFilter = v!),
                    'knowledge_search_filter_time'),
                _filterDropdown('标签', <String>['全部'],
                    _searchTagFilter, (v) => setState(() => _searchTagFilter = v!),
                    'knowledge_search_filter_tag'),
              ],
            ),
            Expanded(
              child: ListView.builder(
                key: const Key('knowledge_search_results'),
                padding: const EdgeInsets.all(12),
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final row = rows[index];
                  final isEntry = row.containsKey('core_summary');
                  final title = row['title'] as String? ?? '';
                  final type = row['node_type'] as String? ?? '';
                  final m = row['maturity'] as int?;
                  final core = row['core_summary'] as String?;
                  return ListTile(
                    key: Key('knowledge_search_row_$index'),
                    leading: Icon(isEntry ? Icons.sticky_note_2_outlined : null,
                        size: 20),
                    title: Text(isEntry
                        ? '$title  ${_maturityLabel(m)}'
                        : '$title（${_typeLabel(type)}）'),
                    subtitle: (core ?? '').isEmpty ? null : Text(core!, maxLines: 1),
                    onTap: () {
                      if (isEntry) {
                        _openEntryDetail(row['node_id'] as int);
                      }
                    },
                  );
                },
              ),
            ),
            if (filtered.length > 100)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  '结果较多，请细化关键词',
                  key: const Key('knowledge_search_limit_hint'),
                  style: const TextStyle(fontSize: 12, color: Colors.orange),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _filterDropdown(String label, List<String> options, String value,
      ValueChanged<String?> onChanged, String key) {
    return SizedBox(
      width: 110,
      child: DropdownButtonFormField<String>(
        key: Key(key),
        initialValue: options.contains(value) ? value : options.first,
        isDense: true,
        decoration: InputDecoration(labelText: label, isDense: true),
        items: <DropdownMenuItem<String>>[
          for (final option in options)
            DropdownMenuItem<String>(value: option, child: Text(option)),
        ],
        onChanged: onChanged,
      ),
    );
  }

  static String _typeLabel(String type) {
    if (type == 'subject') return '学科';
    if (type == 'topic') return '主题';
    return '条目';
  }

  // ---------- 页签③：创作表达 ----------

  static const List<(String, String, String)> _templates = <(String, String, String)>[
    ('technique', '写作手法拆解', '读到让拍案的手法，记下原文与为什么惊叹'),
    ('scene', '情景描写积累', '好画面存下来，标注氛围，想写时拿来化用'),
    ('material', '素材本', '观察到的、记住的、将来能用的'),
    ('practice', '我的写作练习', '每天一条，写完即熟果'),
  ];

  static String _templateName(String key) {
    for (final (k, name, _) in _templates) {
      if (k == key) return name;
    }
    return key;
  }

  Widget _buildCreativeTab() {
    return FutureBuilder<List<Map<String, Object?>>>(
      future: _loadCreativeTopics(),
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final topics = snap.data!;
        return ListView(
          key: const Key('knowledge_creative_list'),
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            const Text('选一个模板开始记',
                style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            ..._templates.map(_templateCard),
            const SizedBox(height: 16),
            const Divider(),
            const Text('已记录', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            if (topics.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('还没有创作条目。',
                    style: TextStyle(color: Colors.grey)),
              )
            else
              ...topics.map(_creativeEntryTile),
          ],
        );
      },
    );
  }

  /// 创作区已记录条目：4 个系统主题下的全部条目混排（learned_at 倒序）。
  Future<List<Map<String, Object?>>> _loadCreativeTopics() async {
    final subjects = await widget.store.subjects();
    Map<String, Object?>? creative;
    for (final s in subjects) {
      if (s['title'] == '创作表达') creative = s;
    }
    if (creative == null) return const <Map<String, Object?>>[];
    final topics = await widget.store
        .childrenOf(creative['id'] as int);
    final all = <Map<String, Object?>>[];
    for (final topic in topics) {
      final entries = await widget.store
          .entriesOfTopic(topic['id'] as int);
      for (final e in entries) {
        all.add(<String, Object?>{
          ...e,
          'topic_title': topic['title'],
        });
      }
    }
    all.sort((a, b) {
      final ta = a['learned_at'] as int? ?? 0;
      final tb = b['learned_at'] as int? ?? 0;
      return tb.compareTo(ta);
    });
    return all;
  }

  Widget _templateCard((String, String, String) t) {
    final (key, name, desc) = t;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        key: Key('knowledge_template_$key'),
        title: Text(name),
        subtitle: Text(desc, style: const TextStyle(fontSize: 12.5)),
        trailing: const Icon(Icons.add_circle_outline),
        onTap: () => _showCreateTemplateEntry(key),
      ),
    );
  }

  Widget _creativeEntryTile(Map<String, Object?> e) {
    final title = e['title'] as String? ?? '';
    final template = e['template'] as String?;
    final topic = e['topic_title'] as String? ?? '';
    final core = e['core_summary'] as String? ?? '';
    final m = e['maturity'] as int?;
    return ListTile(
      key: Key('knowledge_creative_${e['node_id']}'),
      title: Text('${_templateName(template ?? '')}·$title'
          '${template == 'practice' ? '' : '  ${_maturityLabel(m)}'}'),
      subtitle: core.isEmpty ? Text(topic) : Text(core, maxLines: 1),
      onTap: () => _openEntryDetail(e['node_id'] as int),
    );
  }

  // ---------- 表单 / 详情 ----------

  /// 新建普通条目（树视图里挂到某主题；模板=null = 自由条目）。
  Future<void> _showAddEntrySheet(int topicId) async {
    await _showEntryForm(topicId: topicId, template: null);
  }

  /// 创作区新建模板条目：先选模板卡片进来，直接落对应主题。
  Future<void> _showCreateTemplateEntry(String template) async {
    final topics = await _findCreativeTopics();
    final index = _templates.indexWhere((t) => t.$1 == template);
    if (index < 0 || index >= topics.length) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(_snack('创作表达主题缺失，请先重启应用完成初始化'));
      }
      return;
    }
    await _showEntryForm(
        topicId: topics[index]['id'] as int, template: template);
  }

  Future<List<Map<String, Object?>>> _findCreativeTopics() =>
      widget.store.creativeTopics();

  /// 模板字段定义（回执第 7 点锁死；带 * 为必填）。
  static const Map<String, List<(String, String, bool)>> _templateFields =
      <String, List<(String, String, bool)>>{
    'technique': <(String, String, bool)>[
      ('书名', 'book', false),
      ('作者', 'author', false),
      ('手法', 'technique', false),
      ('原文位置（页码或章节）', 'position', false),
      ('摘录', 'excerpt', true),
      ('为什么惊叹', 'why_amazing', false),
      ('我能怎么用', 'how_to_use', false),
    ],
    'scene': <(String, String, bool)>[
      ('来源', 'source', false),
      ('描写段落', 'paragraph', false),
      ('氛围（词）', 'mood', false),
      ('我能怎么化用', 'how_to_use', false),
    ],
    'material': <(String, String, bool)>[
      ('观察到的', 'observed', true),
      ('为什么记住', 'why_remember', false),
      ('可用场景', 'use_case', false),
    ],
    'practice': <(String, String, bool)>[
      ('写了什么', 'written', true),
      ('感觉', 'feeling', false),
      ('下次改进', 'improve', false),
    ],
  };

  /// 新增/编辑条目表单。
  ///
  /// [template] 非空 = 创作区模板条目：表单动态渲染模板字段；
  /// practice 成熟度固定 🔴 且字数自动统计（只读）。
  /// [existingNodeId] 非空 = 编辑模式（读详情回填）。
  Future<void> _showEntryForm({
    required int topicId,
    required String? template,
    int? existingNodeId,
  }) async {
    Map<String, Object?>? detail;
    Map<String, String> existingMeta = const <String, String>{};
    if (existingNodeId != null) {
      detail = await widget.store.entryDetail(existingNodeId);
      if (detail != null) {
        existingMeta =
            (detail['meta'] as Map<String, String>?) ?? const <String, String>{};
      }
    }
    final node = detail?['node'] as Map<String, Object?>?;
    final entry = detail?['entry'] as Map<String, Object?>?;
    if (!mounted) return;

    final titleCtrl = TextEditingController(
        text: node?['title'] as String? ?? '');
    final sourceCtrl = TextEditingController(
        text: entry?['source'] as String? ?? '');
    final coreCtrl = TextEditingController(
        text: entry?['core_summary'] as String? ?? '');
    final metaCtrls = <String, TextEditingController>{};
    var maturity = (node?['maturity'] as int?) ?? 0;
    if (template == 'practice') maturity = 2; // 写完即熟果，锁死。
    final metaFields = template == null
        ? const <(String, String, bool)>[]
        : _templateFields[template] ?? const <(String, String, bool)>[];
    for (final (_, key, _) in metaFields) {
      metaCtrls[key] = TextEditingController(
          text: existingMeta[key] ?? '');
    }
    var learnedAt = (entry?['learned_at'] as int?) ??
        DateTime.now().millisecondsSinceEpoch;

    final ok = await showModalBottomSheet<Object?>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheet) {
            Widget metaForm() => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (final (label, key, required_) in metaFields) ...<Widget>[
                      TextField(
                        key: Key('knowledge_meta_$key'),
                        controller: metaCtrls[key],
                        maxLines: (key == 'excerpt' ||
                                key == 'paragraph' ||
                                key == 'written' ||
                                key == 'observed')
                            ? 4
                            : 1,
                        decoration: InputDecoration(
                          labelText: required_ ? '$label *' : label,
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (_) => setSheet(() {}),
                      ),
                      if (longTextHint(metaCtrls[key]!.text) != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            longTextHintText,
                            key: Key('knowledge_meta_hint_$key'),
                            style: const TextStyle(
                                fontSize: 12, color: Colors.orange),
                          ),
                        ),
                      const SizedBox(height: 10),
                    ],
                    // 写作练习：字数自动统计（只读）。
                    if (template == 'practice')
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: ValueListenableBuilder<TextEditingValue>(
                          valueListenable: metaCtrls['written']!,
                          builder: (context, value, _) => Text(
                            '字数：${value.text.characters.length}（自动统计）',
                            style: const TextStyle(
                                fontSize: 12.5, color: Colors.grey),
                          ),
                        ),
                      ),
                  ],
                );

            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom:
                    MediaQuery.of(context).viewInsets.bottom + 16,
              ),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      existingNodeId == null
                          ? (template == null
                              ? '新建条目'
                              : '新建·${_templateName(template)}')
                          : '编辑条目',
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('knowledge_entry_title'),
                      controller: titleCtrl,
                      decoration: const InputDecoration(
                        labelText: '标题 *',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (template == null) ...<Widget>[
                      TextField(
                        key: const Key('knowledge_entry_source'),
                        controller: sourceCtrl,
                        decoration: const InputDecoration(
                          labelText: '来源（书名 / 作者 / 链接）',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (_) => setSheet(() {}),
                      ),
                      if (longTextHint(sourceCtrl.text) != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            longTextHintText,
                            key: const Key('knowledge_entry_source_hint'),
                            style: const TextStyle(
                                fontSize: 12, color: Colors.orange),
                          ),
                        ),
                      const SizedBox(height: 10),
                    ],
                    TextField(
                      key: const Key('knowledge_entry_core'),
                      controller: coreCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: '一句话核心 *（说不出来就是没消化）',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (_) => setSheet(() {}),
                    ),
                    if (longTextHint(coreCtrl.text) != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          longTextHintText,
                          key: const Key('knowledge_entry_core_hint'),
                          style: const TextStyle(
                              fontSize: 12, color: Colors.orange),
                        ),
                      ),
                    const SizedBox(height: 10),
                    // 成熟度三档（practice 锁死 🔴）。
                    if (template != 'practice')
                      Row(
                        children: <Widget>[
                          const Text('成熟度：'),
                          const SizedBox(width: 8),
                          for (var m = 0; m < 3; m++)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(_maturityLabel(m)),
                                selected: maturity == m,
                                onSelected: (_) =>
                                    setSheet(() => maturity = m),
                              ),
                            ),
                        ],
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text('成熟度：${_maturityLabel(2)}（写完即完成，固定熟果）',
                            style: const TextStyle(
                                fontSize: 13, color: Colors.grey)),
                      ),
                    const SizedBox(height: 6),
                    // 学习日期（默认今天；编辑模式只读展示，改动少）。
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: <Widget>[
                          const Text('学习日期：',
                              style: TextStyle(fontSize: 13.5)),
                          TextButton(
                            key: const Key('knowledge_entry_learned_date'),
                            onPressed: () async {
                              final picked = await showDatePicker(
                                context: context,
                                initialDate:
                                    DateTime.fromMillisecondsSinceEpoch(
                                        learnedAt),
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2100),
                              );
                              if (picked != null) {
                                setSheet(() {
                                  learnedAt = DateTime(picked.year,
                                          picked.month, picked.day)
                                      .millisecondsSinceEpoch;
                                });
                              }
                            },
                            child: Text(_dateLabel(learnedAt)),
                          ),
                        ],
                      ),
                    ),
                    if (template != null) ...<Widget>[
                      const Divider(),
                      metaForm(),
                    ],
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        if (existingNodeId != null &&
                            (node?['is_system'] as int? ?? 0) != 1)
                          TextButton(
                            key: const Key('knowledge_entry_delete'),
                            onPressed: () async {
                              final confirm = await showDialog<bool>(
                                context: context,
                                builder: (context) => AlertDialog(
                                  title: const Text('删除这条？'),
                                  // V4.3.1：文案统一 PM 口径（+38 补丁一）。
                                  content: const Text(
                                      '删除后从知识树隐藏，数据保留在本地备份，不可在界面恢复。'),
                                  actions: <Widget>[
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(context, false),
                                      child: const Text('取消'),
                                    ),
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(context, true),
                                      child: const Text('删除'),
                                    ),
                                  ],
                                ),
                              );
                              if (confirm == true &&
                                  context.mounted) {
                                Navigator.pop(context, 'delete');
                              }
                            },
                            child: const Text('删除',
                                style: TextStyle(color: Colors.red)),
                          ),
                        const Spacer(),
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('取消'),
                        ),
                        FilledButton(
                          key: const Key('knowledge_entry_save'),
                          onPressed: () {
                            if (titleCtrl.text.trim().isEmpty ||
                                coreCtrl.text.trim().isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                  _snack('标题和一句话核心都要填——说不出来就是没消化'));
                              return;
                            }
                            Navigator.pop(context, 'save');
                          },
                          child: const Text('保存'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (ok == null) return; // 取消。
    try {
      final meta = <String, String>{};
      if (template != null) meta['_template'] = template;
      for (final (label, key, required_) in metaFields) {
        final v = metaCtrls[key]!.text.trim();
        if (required_ && v.isEmpty) {
          if (mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(_snack('「$label」是必填项'));
          }
          return;
        }
        if (v.isNotEmpty) meta[key] = v;
      }
      if (existingNodeId != null) {
        if (ok == 'delete') {
          await widget.store.deleteNode(existingNodeId);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(_snack('已进回收站'));
          }
        } else {
          await widget.store.updateEntry(
            existingNodeId,
            title: titleCtrl.text.trim(),
            source: template == null ? sourceCtrl.text.trim() : null,
            coreSummary: coreCtrl.text.trim(),
            learnedAt: learnedAt,
            meta: template == null ? null : meta,
          );
          if (template != null && template != 'practice') {
            await widget.store.setMaturity(existingNodeId, maturity);
          }
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(_snack('已保存'));
          }
        }
      } else {
        await widget.store.addEntry(
          topicId,
          title: titleCtrl.text.trim(),
          source: template == null ? sourceCtrl.text.trim() : null,
          coreSummary: coreCtrl.text.trim(),
          learnedAt: learnedAt,
          maturity: template == 'practice' ? 2 : maturity,
          template: template,
          meta: meta,
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(_snack('已记下，每天一条'));
        }
      }
    } catch (e) {
      _showError(e);
    }
    await _reload();
    if (mounted) setState(() {}); // 创作区 FutureBuilder 刷新。
  }

  static String _dateLabel(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final mm = d.month.toString().padLeft(2, '0');
    final dd = d.day.toString().padLeft(2, '0');
    return '${d.year}-$mm-$dd';
  }

  // ---------- V4.4.1（+40）：读书报告双选项 / Markdown 导出 ----------

  /// 取条目的原文与批注（两种导出共用；批注独立表，不碰原文）。
  Future<(String, Map<String, String>, List<String>, String, List<String>)>
      _entryExportData(int nodeId) async {
    final detail = await widget.store.entryDetail(nodeId);
    if (detail == null) throw StateError('条目不存在或已删除');
    final node = detail['node'] as Map<String, Object?>;
    final entry = detail['entry'] as Map<String, Object?>?;
    final meta = detail['meta'] as Map<String, String>? ?? const {};
    var annotations = <String>[];
    try {
      annotations = (await widget.store.annotationsOf(nodeId))
          .map((a) => a['content'] as String? ?? '')
          .where((s) => s.trim().isNotEmpty)
          .toList();
    } catch (_) {
      // 单测 fake 未实现批注 API → 降级无批注（导出仍可用）。
    }
    final templateName = _templateName(entry?['template'] as String? ?? '');
    final tags = <String>[
      if (node['title'] != null && templateName.isNotEmpty) templateName,
    ];
    return (
      node['title'] as String? ?? '',
      meta,
      annotations,
      entry?['source'] as String? ?? '',
      tags
    );
  }

  /// 读书报告：精简版 / 完整版双选项（AI 仅限此入口；本仓无 AI 能力，
  /// 纯本地按字段集裁剪生成）。
  Future<void> _showReadingReportSheet({required int nodeId}) async {
    final data = await _entryExportData(nodeId);
    if (!mounted) return;
    var style = ReadingReportStyle.brief;
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Text('生成读书报告',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                RadioGroup<ReadingReportStyle>(
                  groupValue: style,
                  onChanged: (v) => setSheetState(() => style = v ?? style),
                  child: Column(
                    children: <Widget>[
                      RadioListTile<ReadingReportStyle>(
                        key: const Key('knowledge_report_brief'),
                        value: ReadingReportStyle.brief,
                        title: const Text('精简版'),
                        subtitle: const Text('一句话核心 + 3~5 条要点'),
                      ),
                      RadioListTile<ReadingReportStyle>(
                        key: const Key('knowledge_report_full'),
                        value: ReadingReportStyle.full,
                        title: const Text('完整版'),
                        subtitle: const Text('原文摘录、个人批注、章节梳理'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  key: const Key('knowledge_report_generate'),
                  icon: const Icon(Icons.description_outlined),
                  label: const Text('生成并保存'),
                  onPressed: () async {
                    final core = await _coreSummaryOf(nodeId);
                    final text = KnowledgeExport.buildReadingReport(
                      title: data.$1,
                      coreSummary: core,
                      source: data.$4,
                      meta: data.$2,
                      annotations: data.$3,
                      style: style,
                    );
                    // sheetContext 属弹窗自身、pop 是同步操作；保存走下方
                    // _saveKnowledgeText 内部 mounted 守卫，这里无需额外 guard。
                    // ignore: use_build_context_synchronously
                    Navigator.pop(sheetContext);
                    await _saveKnowledgeText(
                      '读书报告-${data.$1}.md',
                      text,
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<String> _coreSummaryOf(int nodeId) async {
    final detail = await widget.store.entryDetail(nodeId);
    final entry = detail?['entry'] as Map<String, Object?>?;
    return entry?['core_summary'] as String? ?? '';
  }

  /// 条目 Markdown 导出（可选附带批注，先走精简/完整选择简化为含批注开关）。
  Future<void> _exportKnowledgeMarkdown({required int nodeId}) async {
    final data = await _entryExportData(nodeId);
    if (!mounted) return;
    final core = await _coreSummaryOf(nodeId);
    if (!mounted) return;
    final includeAnnotations = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('knowledge_md_annotations_dialog'),
        title: const Text('导出 Markdown'),
        content: const Text('是否附带批注？批注独立存储，不修改原文。'),
        actions: <Widget>[
          TextButton(
            key: const Key('knowledge_md_without_annotations'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('不带批注'),
          ),
          FilledButton(
            key: const Key('knowledge_md_with_annotations'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('附带批注'),
          ),
        ],
      ),
    );
    if (includeAnnotations == null) return;
    final text = KnowledgeExport.buildEntryMarkdown(
      title: data.$1,
      coreSummary: core,
      source: data.$4,
      tags: data.$5,
      meta: data.$2,
      annotations: data.$3,
      includeAnnotations: includeAnnotations,
    );
    await _saveKnowledgeText('知识条目-${data.$1}.md', text);
  }

  /// 保存文本到设备（走系统保存面板；无 gateway 时提示不可用）。
  Future<void> _saveKnowledgeText(String fileName, String text) async {
    final gateway = widget.gateway;
    if (gateway == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(_snack('未配置文件导出通道'));
      return;
    }
    try {
      final bytes = utf8.encode(text);
      final saved = await gateway.saveBytesToDevice(fileName, bytes);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        _snack(saved == null ? '已取消导出' : '已保存：$fileName'),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(_snack('导出失败：$e'));
    }
  }

  /// V4.4.2（+41 P2-2）：选一个域内条目作为引用目标，返回 nodeId；
  /// 取消返回 null。只遍历 knowledge.db 的学科→主题→条目，不碰 life/work。
  Future<int?> _pickEntryToLink(BuildContext context) async {
    final candidates = <Map<String, Object?>>[];
    for (final subject in await widget.store.subjects()) {
      for (final topic in await widget.store.childrenOf(subject['id'] as int)) {
        for (final entry
            in await widget.store.entriesOfTopic(topic['id'] as int)) {
          candidates.add(entry);
        }
      }
    }
    if (!context.mounted) return null;
    return showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('knowledge_link_pick_dialog'),
        title: const Text('关联到哪个条目？'),
        content: SizedBox(
          width: double.maxFinite,
          child: candidates.isEmpty
              ? const Text('还没有可关联的条目。',
                  style: TextStyle(fontSize: 13, color: Colors.grey))
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: candidates.length,
                  itemBuilder: (context, i) => ListTile(
                    key: Key('knowledge_link_pick_${candidates[i]['id']}'),
                    dense: true,
                    title: Text(candidates[i]['title'] as String? ?? '',
                        style: const TextStyle(fontSize: 13)),
                    onTap: () => Navigator.pop(context, candidates[i]['id'] as int),
                  ),
                ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }

  /// V4.4.2（+41 P2-2）：只读选一个生活/工作域的物品或日程作为引用目标。
  /// 候选由组合根注入（本页不持 life/work 仓储），不写对方库。
  Future<RefCandidate?> _pickRefCandidate(BuildContext context) async {
    final loader = widget.refCandidatesLoader;
    if (loader == null) return null;
    List<RefCandidate> candidates;
    try {
      candidates = await loader();
    } catch (_) {
      candidates = const <RefCandidate>[];
    }
    if (!context.mounted) return null;
    return showDialog<RefCandidate>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('knowledge_ref_pick_dialog'),
        title: const Text('引用哪个物品/日程？'),
        content: SizedBox(
          width: double.maxFinite,
          child: candidates.isEmpty
              ? const Text('还没有可引用的物品/日程。',
                  style: TextStyle(fontSize: 13, color: Colors.grey))
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: candidates.length,
                  itemBuilder: (context, i) {
                    final c = candidates[i];
                    return ListTile(
                      key: Key('knowledge_ref_pick_${c.domain}_${c.kind}_${c.targetId}'),
                      dense: true,
                      title: Text(
                        '${_refKindLabel(c.kind)}${c.title}',
                        style: const TextStyle(fontSize: 13),
                      ),
                      subtitle: Text(c.domain == 'life' ? '生活区' : '工作区',
                          style: const TextStyle(fontSize: 11)),
                      onTap: () => Navigator.pop(context, c),
                    );
                  },
                ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }

  /// 引用目标类型文案（「引用自：物品XXX / 日程XXX」口径）。
  static String _refKindLabel(String kind) {
    if (kind == 'reminder') return '日程';
    if (kind == 'item') return '物品';
    return '';
  }

  /// 条目详情（按模板分行显示，空字段不占位不留空行）。
  Future<void> _openEntryDetail(int nodeId) async {
    final detail = await widget.store.entryDetail(nodeId);
    if (!mounted) return;
    if (detail == null) {
      ScaffoldMessenger.of(context).showSnackBar(_snack('条目不存在或已删除'));
      return;
    }
    final node = detail['node'] as Map<String, Object?>;
    final entry = detail['entry'] as Map<String, Object?>?;
    final meta = detail['meta'] as Map<String, String>? ?? const {};
    final template = entry?['template'] as String?;
    final learnedAt = entry?['learned_at'] as int?;
    final title = node['title'] as String? ?? '';
    final commentController = TextEditingController();
    // V4.4.2（+41 P1-1）：回顾记录输入状态（独立区，与批注分开）。
    final reviewController = TextEditingController();
    final now = DateTime.now();
    int reviewDate = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;

    // V4.4.1（+40 P1-4/6）：评论区/批注独立表读取，时间倒序；
    // 单测 fake store 未注入批注时降级空列表，不顶掉条目详情。
    Future<List<Map<String, Object?>>> loadAnnotations() async {
      try {
        return await widget.store.annotationsOf(nodeId);
      } catch (_) {
        return const <Map<String, Object?>>[];
      }
    }

    // V4.4.2（+41 P2-2）：域内引用边（保留 +41 已做的 knowledge.db 内互链）。
    Future<List<Map<String, Object?>>> loadLinks() async {
      try {
        return await widget.store.linksFrom(nodeId);
      } catch (_) {
        return const <Map<String, Object?>>[];
      }
    }

    // V4.4.2（+41 P1-1）：回顾记录（独立表，不碰批注），时间倒序。
    Future<List<Map<String, Object?>>> loadReviews() async {
      try {
        return await widget.store.reviewsOf(nodeId);
      } catch (_) {
        return const <Map<String, Object?>>[];
      }
    }

    // V4.4.2（+41 P2-2）：跨域引用（只读关联 life/work，不写对方库）。
    Future<List<Map<String, Object?>>> loadRefs() async {
      try {
        return await widget.store.refsOf(nodeId);
      } catch (_) {
        return const <Map<String, Object?>>[];
      }
    }

    var annotations = await loadAnnotations();
    var links = await loadLinks();
    var reviews = await loadReviews();
    var refs = await loadRefs();
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          key: const Key('knowledge_detail_dialog'),
          title: Text(title),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Wrap(
                    spacing: 8,
                    children: <Widget>[
                      if (template != null)
                        Chip(
                          label: Text(_templateName(template),
                              style: const TextStyle(fontSize: 12)),
                          visualDensity: VisualDensity.compact,
                        ),
                      Chip(
                        label: Text(
                            _maturityLabel(node['maturity'] as int?),
                            style: const TextStyle(fontSize: 12)),
                        visualDensity: VisualDensity.compact,
                      ),
                      if (learnedAt != null)
                        Chip(
                          label: Text(_dateLabel(learnedAt),
                              style: const TextStyle(fontSize: 12)),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ..._infoRows(_detailRows(entry, meta, template)),
                  const Divider(height: 20),
                  Row(
                    children: <Widget>[
                      const Text('批注 / 评论',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      const Spacer(),
                      Text('${annotations.length} 条',
                          style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  // 时间倒序展示（数据层已按 created_at DESC 排）。
                  for (final a in annotations)
                    ListTile(
                      key: Key('knowledge_annotation_${a['id']}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(a['content'] as String? ?? ''),
                      subtitle: Text(
                        _dateLabel((a['created_at'] as num?)?.toInt() ?? 0),
                        style: const TextStyle(fontSize: 11),
                      ),
                      trailing: IconButton(
                        key: Key('knowledge_annotation_delete_${a['id']}'),
                        icon: const Icon(Icons.delete_outline, size: 18),
                        tooltip: '删除批注',
                        onPressed: () async {
                          await widget.store.deleteAnnotation(a['id'] as int);
                          annotations = await loadAnnotations();
                          setDialogState(() {});
                        },
                      ),
                    ),
                  const Divider(height: 16),
                  // V4.4.2（+41 P1-1）：回顾记录（独立表，与批注两层东西）。
                  Row(
                    children: <Widget>[
                      const Text('回顾记录',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      const Spacer(),
                      Text('${reviews.length} 次',
                          style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    ],
                  ),
                  if (reviews.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 4),
                      child: Text('还没有回顾记录。点下方添加第一条。',
                          style: TextStyle(fontSize: 12, color: Colors.grey)),
                    )
                  else
                    for (var i = 0; i < reviews.length; i++)
                      ListTile(
                        key: Key('knowledge_review_${reviews[i]['id']}'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(reviews[i]['content'] as String? ?? '',
                            style: const TextStyle(fontSize: 13)),
                        subtitle: Text(
                          KnowledgeExport.reviewLabel(
                            index: i,
                            count: reviews.length,
                            date: _dateLabel(
                                (reviews[i]['reviewed_at'] as num?)?.toInt() ?? 0),
                          ),
                          key: Key('knowledge_review_label_${reviews[i]['id']}'),
                          style: const TextStyle(fontSize: 11),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            IconButton(
                              key: Key('knowledge_review_edit_${reviews[i]['id']}'),
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              tooltip: '编辑回顾',
                              onPressed: () async {
                                final r = reviews[i];
                                final editCtrl = TextEditingController(
                                    text: r['content'] as String? ?? '');
                                int editDate =
                                    (r['reviewed_at'] as num?)?.toInt() ?? reviewDate;
                                final ok = await showDialog<bool>(
                                  context: dialogContext,
                                  builder: (context) => AlertDialog(
                                    key: const Key('knowledge_review_edit_dialog'),
                                    title: const Text('编辑回顾'),
                                    content: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        TextField(
                                          controller: editCtrl,
                                          maxLines: 3,
                                          decoration: const InputDecoration(
                                              labelText: '回顾内容',
                                              border: OutlineInputBorder(),
                                              isDense: true),
                                        ),
                                        const SizedBox(height: 8),
                                        Row(
                                          children: <Widget>[
                                            Text('日期：${_dateLabel(editDate)}'),
                                            const Spacer(),
                                            TextButton.icon(
                                              key: const Key('knowledge_review_edit_date'),
                                              icon: const Icon(Icons.calendar_today, size: 16),
                                              label: const Text('改日期'),
                                              onPressed: () async {
                                                final d = await showDatePicker(
                                                  context: context,
                                                  initialDate: DateTime.fromMillisecondsSinceEpoch(editDate),
                                                  firstDate: DateTime(2000),
                                                  lastDate: DateTime(2100),
                                                );
                                                if (d != null) editDate = d.millisecondsSinceEpoch;
                                              },
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                    actions: <Widget>[
                                      TextButton(
                                        onPressed: () => Navigator.pop(context, false),
                                        child: const Text('取消'),
                                      ),
                                      TextButton(
                                        key: const Key('knowledge_review_edit_save'),
                                        onPressed: () => Navigator.pop(context, true),
                                        child: const Text('保存'),
                                      ),
                                    ],
                                  ),
                                );
                                if (ok != true || editCtrl.text.trim().isEmpty) return;
                                await widget.store.updateReview(
                                    r['id'] as int, editCtrl.text, editDate);
                                reviews = await loadReviews();
                                setDialogState(() {});
                              },
                            ),
                            IconButton(
                              key: Key('knowledge_review_delete_${reviews[i]['id']}'),
                              icon: const Icon(Icons.delete_outline, size: 18),
                              tooltip: '删除回顾（进回收站）',
                              onPressed: () async {
                                await widget.store.deleteReview(reviews[i]['id'] as int);
                                reviews = await loadReviews();
                                setDialogState(() {});
                              },
                            ),
                          ],
                        ),
                      ),
                  const SizedBox(height: 6),
                  TextField(
                    key: const Key('knowledge_review_field'),
                    controller: reviewController,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: '本次回顾内容',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  if (longTextHint(reviewController.text) != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        longTextHint(reviewController.text)!,
                        style: const TextStyle(fontSize: 12, color: Colors.orange),
                      ),
                    ),
                  Row(
                    children: <Widget>[
                      Text('回顾日期：${_dateLabel(reviewDate)}',
                          style: const TextStyle(fontSize: 12)),
                      const Spacer(),
                      TextButton.icon(
                        key: const Key('knowledge_review_date_pick'),
                        icon: const Icon(Icons.calendar_today, size: 16),
                        label: const Text('改日期'),
                        onPressed: () async {
                          final d = await showDatePicker(
                            context: dialogContext,
                            initialDate: DateTime.fromMillisecondsSinceEpoch(reviewDate),
                            firstDate: DateTime(2000),
                            lastDate: DateTime(2100),
                          );
                          if (d != null) {
                            setDialogState(() => reviewDate = d.millisecondsSinceEpoch);
                          }
                        },
                      ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.tonalIcon(
                      key: const Key('knowledge_review_add'),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('添加回顾'),
                      onPressed: reviewController.text.trim().isEmpty
                          ? null
                          : () async {
                              final text = reviewController.text;
                              reviewController.clear();
                              await widget.store.addReview(nodeId, text, reviewDate);
                              reviews = await loadReviews();
                              setDialogState(() {});
                            },
                    ),
                  ),
                  const Divider(height: 16),
                  // V4.4.2（+41 P2-2）：域内引用（仅 knowledge.db 内条目互链）。
                  Row(
                    children: <Widget>[
                      const Text('关联条目',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      const Spacer(),
                      Text('${links.length} 条',
                          style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    ],
                  ),
                  if (links.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 4),
                      child: Text('还没关联其他条目。',
                          style: TextStyle(fontSize: 12, color: Colors.grey)),
                    )
                  else
                    for (final link in links)
                      ListTile(
                        key: Key('knowledge_link_${link['link_id']}'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.link, size: 18),
                        title: Text(link['to_title'] as String? ?? '',
                            style: const TextStyle(fontSize: 13)),
                        trailing: IconButton(
                          key: Key('knowledge_link_delete_${link['link_id']}'),
                          icon: const Icon(Icons.link_off, size: 18),
                          tooltip: '取消关联',
                          onPressed: () async {
                            await widget.store
                                .removeLink(link['link_id'] as int);
                            links = await loadLinks();
                            setDialogState(() {});
                          },
                        ),
                        onTap: () async {
                          Navigator.pop(dialogContext);
                          await _openEntryDetail(link['to_node_id'] as int);
                        },
                      ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const Key('knowledge_link_add'),
                      icon: const Icon(Icons.add_link, size: 16),
                      label: const Text('关联条目',
                          style: TextStyle(fontSize: 13)),
                      onPressed: () async {
                        final picked = await _pickEntryToLink(dialogContext);
                        if (picked == null) return;
                        try {
                          await widget.store.addLink(nodeId, picked);
                          links = await loadLinks();
                          setDialogState(() {});
                        } catch (e) {
                          final msg = e is ArgumentError ? '${e.message}' : '$e';
                          if (dialogContext.mounted) {
                            ScaffoldMessenger.of(dialogContext)
                                .showSnackBar(SnackBar(content: Text(msg)));
                          }
                        }
                      },
                    ),
                  ),
                  const Divider(height: 16),
                  // V4.4.2（+41 P2-2）：跨域引用（只读关联 life/work 物品/日程）。
                  Row(
                    children: <Widget>[
                      const Text('跨域引用',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      const Spacer(),
                      Text('${refs.length} 条',
                          style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    ],
                  ),
                  if (refs.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 4),
                      child: Text('还没引用物品/日程。',
                          style: TextStyle(fontSize: 12, color: Colors.grey)),
                    )
                  else
                    for (final ref in refs)
                      ListTile(
                        key: Key('knowledge_ref_${ref['id']}'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.link, size: 18),
                        title: Text(
                          '引用自：${_refKindLabel(ref['ref_kind'] as String? ?? '')}${ref['ref_title'] as String? ?? ''}',
                          style: const TextStyle(fontSize: 13),
                        ),
                        trailing: IconButton(
                          key: Key('knowledge_ref_delete_${ref['id']}'),
                          icon: const Icon(Icons.link_off, size: 18),
                          tooltip: '取消引用',
                          onPressed: () async {
                            await widget.store.deleteRef(ref['id'] as int);
                            refs = await loadRefs();
                            setDialogState(() {});
                          },
                        ),
                      ),
                  if (widget.refCandidatesLoader != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        key: const Key('knowledge_ref_add'),
                        icon: const Icon(Icons.add_link, size: 16),
                        label: const Text('引用物品/日程',
                            style: TextStyle(fontSize: 13)),
                        onPressed: () async {
                          final picked = await _pickRefCandidate(dialogContext);
                          if (picked == null) return;
                          await widget.store.addRef(
                            fromNodeId: nodeId,
                            refDomain: picked.domain,
                            refKind: picked.kind,
                            refTargetId: picked.targetId,
                            refTitle: picked.title,
                          );
                          refs = await loadRefs();
                          setDialogState(() {});
                        },
                      ),
                    ),
                  const SizedBox(height: 6),
                  TextField(
                    key: const Key('knowledge_annotation_field'),
                    controller: commentController,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: '追加批注（不修改原文）',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  if (longTextHint(commentController.text) != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        longTextHint(commentController.text)!,
                        style: const TextStyle(fontSize: 12, color: Colors.orange),
                      ),
                    ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.tonalIcon(
                      key: const Key('knowledge_annotation_add'),
                      icon: const Icon(Icons.add_comment_outlined, size: 18),
                      label: const Text('添加批注'),
                      onPressed: commentController.text.trim().isEmpty
                          ? null
                          : () async {
                              final text = commentController.text;
                              commentController.clear();
                              await widget.store.addAnnotation(nodeId, text);
                              annotations = await loadAnnotations();
                              setDialogState(() {});
                            },
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton.icon(
              key: const Key('knowledge_detail_report'),
              icon: const Icon(Icons.description_outlined, size: 18),
              label: const Text('读书报告'),
              onPressed: () {
                Navigator.pop(dialogContext);
                _showReadingReportSheet(nodeId: nodeId);
              },
            ),
            TextButton.icon(
              key: const Key('knowledge_detail_export_md'),
              icon: const Icon(Icons.ios_share, size: 18),
              label: const Text('导出 MD'),
              onPressed: () {
                Navigator.pop(dialogContext);
                _exportKnowledgeMarkdown(nodeId: nodeId);
              },
            ),
            TextButton(
              key: const Key('knowledge_detail_edit'),
              onPressed: () {
                Navigator.pop(dialogContext);
                _showEntryForm(
                  topicId: node['parent_id'] as int,
                  template: template,
                  existingNodeId: nodeId,
                );
              },
              child: const Text('编辑'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('关闭'),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- 主体 ----------

  @override
  Widget build(BuildContext context) {
    final library = widget.libraryStore;
    return DefaultTabController(
      length: library == null ? 3 : 4,
      child: Column(
        children: <Widget>[
          TabBar(
            key: const Key('knowledge_tabs'),
            controller: _tabController,
            tabs: <Widget>[
              const Tab(
                key: Key('knowledge_tab_timeline'),
                icon: Icon(Icons.today_outlined),
                text: '今日学习',
              ),
              const Tab(
                key: Key('knowledge_tab_tree'),
                icon: Icon(Icons.account_tree_outlined),
                text: '知识系统',
              ),
              if (library != null)
                const Tab(
                  key: Key('knowledge_tab_library'),
                  icon: Icon(Icons.library_books_outlined),
                  text: '图书馆',
                ),
              const Tab(
                key: Key('knowledge_tab_creative'),
                icon: Icon(Icons.edit_note_outlined),
                text: '创作表达',
              ),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: <Widget>[
                _buildTimelineTab(),
                _buildTreeTab(),
                if (library != null)
                  LibraryPage(
                    store: library,
                    knowledgeStore: widget.store,
                    // +54：关联条目点标题 → 退出详情 → 切知识系统页签并打开条目。
                    onOpenEntry: (nodeId) {
                      _tabController.animateTo(1);
                      _openEntryDetail(nodeId);
                    },
                  ),
                _buildCreativeTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 树视图里的学科块：学科名 + 果实数标记，展开显示主题。
class _SubjectTile extends StatelessWidget {
  const _SubjectTile({
    required this.store,
    required this.node,
    required this.onChanged,
    required this.onOpenEntry,
    required this.onAddEntry,
    required this.visibleCount,
  });

  final KnowledgeDatabase store;
  final Map<String, Object?> node;
  final Future<void> Function() onChanged;
  final Future<void> Function(int) onOpenEntry;
  final Future<void> Function(int) onAddEntry;

  /// V4.4.0（+39 P1-3）：每个主题下条目分批渲染数。
  final int visibleCount;

  static const Color _highlight = Color(0xFF2E7D32);
  Future<Map<String, int>> _count() =>
      store.fruitCountOf(node['id'] as int);

  Future<void> _confirmRename(BuildContext context) async {
    final ctrl =
        TextEditingController(text: node['title'] as String? ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('改个名字'),
        content: TextField(
          key: const Key('knowledge_rename_field'),
          controller: ctrl,
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      try {
        await store.updateNodeTitle(node['id'] as int, ctrl.text.trim());
        await onChanged();
      } catch (e) {
        final msg = e is ArgumentError ? '${e.message}' : '$e';
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(msg)));
        }
      }
    }
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除学科「${node['title']}」？'),
        content: const Text('整棵子树进回收站，恢复前不进搜索与日报。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) {
      try {
        await store.deleteNode(node['id'] as int);
        await onChanged();
      } catch (e) {
        final msg = e is ArgumentError ? '${e.message}' : '$e';
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(msg)));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = node['title'] as String? ?? '';
    final isCreative = title == '创作表达';
    return FutureBuilder<Map<String, int>>(
      future: _count(),
      builder: (context, snap) {
        final c = snap.data;
        final badge = c == null || c['total'] == 0
            ? ''
            : '（${c['unripe']}🟤 ${c['half']}🟡 ${c['ripe']}🔴）';
        return ExpansionTile(
          key: Key('knowledge_subject_${node['id']}'),
          title: Row(
            children: <Widget>[
              Expanded(child: Text('$title $badge')),
              PopupMenuButton<String>(
                onSelected: (action) async {
                  if (action == 'rename') {
                    await _confirmRename(context);
                  } else if (action == 'delete') {
                    await _confirmDelete(context);
                  }
                },
                itemBuilder: (context) => <PopupMenuEntry<String>>[
                  const PopupMenuItem<String>(
                      value: 'rename', child: Text('改名')),
                  if (!isCreative)
                    const PopupMenuItem<String>(
                        value: 'delete', child: Text('删除学科')),
                ],
              ),
            ],
          ),
          children: <Widget>[
            // V4.4.2（+41 主主题自然生长）：前 30 条不提示建主题；
            // 第 31 条起在学科空态给「建议归类到主题」提示（只提示、不强制）。
            FutureBuilder<int>(
              future: () async {
                try {
                  return await store.activeEntryCount();
                } catch (_) {
                  // 单测 fake store 无真库时降级 0，不顶掉学科树。
                  return 0;
                }
              }(),
              builder: (context, countSnap) {
                final total = countSnap.data ?? 0;
                if (total < 31) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    '已记 $total 条，建议归类到主题（不强制，可继续随手记）。',
                    key: const Key('knowledge_topic_suggestion'),
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                );
              },
            ),
            _TopicList(
              store: store,
              parentId: node['id'] as int,
              onChanged: onChanged,
              onOpenEntry: onOpenEntry,
              onAddEntry: onAddEntry,
              creativeFixed: isCreative,
              visibleCount: visibleCount,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: Key('knowledge_add_topic_${node['id']}'),
                  onPressed: () async {
                    final ctrl = TextEditingController();
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: Text('在「$title」下建主题'),
                        content: TextField(
                          controller: ctrl,
                          decoration: const InputDecoration(
                              hintText: '主题名（条目攒到 10 条再分叉）'),
                        ),
                        actions: <Widget>[
                          TextButton(
                            onPressed: () =>
                                Navigator.pop(context, false),
                            child: const Text('取消'),
                          ),
                          TextButton(
                            onPressed: () =>
                                Navigator.pop(context, true),
                            child: const Text('建'),
                          ),
                        ],
                      ),
                    );
                    if (ok == true && ctrl.text.trim().isNotEmpty) {
                      try {
                        await store.addTopic(
                            node['id'] as int, ctrl.text.trim());
                        await onChanged();
                      } catch (e) {
                        final msg = e is ArgumentError
                            ? '${e.message}'
                            : '$e';
                        if (context.mounted) {
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(
                                  content: Text(msg)));
                        }
                      }
                    }
                  },
                  icon: const Icon(Icons.add, size: 18, color: _highlight),
                  label: const Text('新建主题',
                      style: TextStyle(color: _highlight)),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 学科下的主题列表：展开显示条目；条目行点击开详情。
class _TopicList extends StatelessWidget {
  const _TopicList({
    required this.store,
    required this.parentId,
    required this.onChanged,
    required this.onOpenEntry,
    required this.onAddEntry,
    required this.creativeFixed,
    required this.visibleCount,
  });

  final KnowledgeDatabase store;
  final int parentId;
  final Future<void> Function() onChanged;
  final Future<void> Function(int) onOpenEntry;
  final Future<void> Function(int) onAddEntry;
  final bool creativeFixed;
  final int visibleCount;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, Object?>>>(
      future: store.childrenOf(parentId),
      builder: (context, snap) {
        final topics = snap.data ?? const <Map<String, Object?>>[];
        if (topics.isEmpty) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text('还没有主题。条目攒到 10 条再分叉，先粗后细。',
                style: TextStyle(color: Colors.grey.shade600, fontSize: 13)),
          );
        }
        return Column(
          children: <Widget>[
            for (final topic in topics)
              _TopicTile(
                store: store,
                node: topic,
                onChanged: onChanged,
                onOpenEntry: onOpenEntry,
                onAddEntry: onAddEntry,
                creativeFixed: creativeFixed,
                visibleCount: visibleCount,
              ),
          ],
        );
      },
    );
  }
}

class _TopicTile extends StatelessWidget {
  const _TopicTile({
    required this.store,
    required this.node,
    required this.onChanged,
    required this.onOpenEntry,
    required this.onAddEntry,
    required this.creativeFixed,
    required this.visibleCount,
  });

  final KnowledgeDatabase store;
  final Map<String, Object?> node;
  final Future<void> Function() onChanged;
  final Future<void> Function(int) onOpenEntry;
  final Future<void> Function(int) onAddEntry;
  final bool creativeFixed;

  /// V4.4.0（+39 P1-3）：每个主题下条目分批渲染数。
  final int visibleCount;

  /// V4.3.1（+38 补丁一）：删除主题。
  ///
  /// +37 真机打回硬伤一：主题行没有任何删除入口（deleteNode 接口做了，
  /// 界面没画——「方法存在≠接线存在」复发）。现在主题行右侧加 ⋮，
  /// 菜单含「删除主题」：
  ///  * 有子条目 → 拦住并提示「先清空或转移子条目」，不删；
  ///  * 空主题 → 二次确认（PM 口径文案）→ 软删进回收站（数据留底，
  ///    不物理删，红线照旧）。
  Future<void> _confirmDeleteTopic(BuildContext context) async {
    final title = node['title'] as String? ?? '';
    if (creativeFixed) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('创作表达下的四个主题是系统预置，不可删')));
      return;
    }
    final entries =
        await store.childrenOf(node['id'] as int);
    if (!context.mounted) return;
    if (entries.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('先清空或转移子条目，再删主题')));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('knowledge_delete_confirm_dialog'),
        title: Text('删除主题「$title」？'),
        content: const Text('删除后从知识树隐藏，数据保留在本地备份，不可在界面恢复。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const Key('knowledge_delete_confirm_ok'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await store.deleteNode(node['id'] as int);
      await onChanged();
    } catch (e) {
      final msg = e is ArgumentError ? '${e.message}' : '$e';
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
      }
    }
  }

  /// V4.3.1（+38 补丁一）：删除条目（树内长按入口）。
  /// 条目无子节点，直接二次确认后软删。
  Future<void> _confirmDeleteEntry(
      BuildContext context, Map<String, Object?> entry) async {
    final title = entry['title'] as String? ?? '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('knowledge_delete_confirm_dialog'),
        title: Text('删除条目「$title」？'),
        content: const Text('删除后从知识树隐藏，数据保留在本地备份，不可在界面恢复。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const Key('knowledge_delete_confirm_ok'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await store.deleteNode(entry['id'] as int);
      await onChanged();
    } catch (e) {
      final msg = e is ArgumentError ? '${e.message}' : '$e';
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
      }
    }
  }

  /// V4.4.2（+41 P2-3）：主题下条目批量调整成熟度。
  /// 弹窗内多选条目（state 留弹窗，不改 StatelessWidget 结构），选一档
  /// （🟤青果/🟡半熟/🔴熟果）后提交；数据层逐条校验，practice 非熟果
  /// 或含非条目 → 整批拒绝，ArgumentError 友好中文提示。
  Future<void> _batchMaturity(BuildContext context) async {
    final entries = await store.childrenOf(node['id'] as int);
    if (!context.mounted) return;
    if (entries.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('这个主题还没有条目')));
      return;
    }
    final selected = <int>{};
    var maturity = 0;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          key: const Key('knowledge_batch_maturity_dialog'),
          title: const Text('批量调整成熟度'),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('选择条目：', style: TextStyle(fontSize: 13)),
                  for (final e in entries)
                    CheckboxListTile(
                      key: Key('knowledge_batch_item_${e['id']}'),
                      dense: true,
                      value: selected.contains(e['id']),
                      title: Text(e['title'] as String? ?? '',
                          style: const TextStyle(fontSize: 13)),
                      onChanged: (checked) => setDialogState(() {
                        if (checked == true) {
                          selected.add(e['id'] as int);
                        } else {
                          selected.remove(e['id']);
                        }
                      }),
                    ),
                  const SizedBox(height: 8),
                  const Text('调整为：', style: TextStyle(fontSize: 13)),
                  Wrap(
                    spacing: 8,
                    children: <Widget>[
                      for (var m = 0; m < 3; m++)
                        ChoiceChip(
                          key: Key('knowledge_batch_maturity_$m'),
                          label: Text(const <String>['🟤青果', '🟡半熟', '🔴熟果'][m],
                              style: const TextStyle(fontSize: 12)),
                          selected: maturity == m,
                          onSelected: (_) => setDialogState(() => maturity = m),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const Key('knowledge_batch_maturity_ok'),
              onPressed: selected.isEmpty
                  ? null
                  : () async {
                      try {
                        await store.setMaturityBatch(selected.toList(), maturity);
                        if (dialogContext.mounted) Navigator.pop(dialogContext);
                        await onChanged();
                      } catch (e) {
                        final msg = e is ArgumentError ? '${e.message}' : '$e';
                        if (dialogContext.mounted) {
                          Navigator.pop(dialogContext);
                        }
                        if (context.mounted) {
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text(msg)));
                        }
                      }
                    },
              child: const Text('应用'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = node['title'] as String? ?? '';
    return FutureBuilder<List<Map<String, Object?>>>(
      future: store.childrenOf(node['id'] as int),
      builder: (context, snap) {
        final entries = snap.data ?? const <Map<String, Object?>>[];
        return ExpansionTile(
          key: Key('knowledge_topic_${node['id']}'),
          title: Row(
            children: <Widget>[
              Expanded(child: Text('$title（${entries.length} 条）')),
              // V4.3.1（+38 补丁一）：主题行右侧 ⋮ → 删除主题（+37 硬伤一返工）。
              PopupMenuButton<String>(
                key: Key('knowledge_topic_menu_${node['id']}'),
                onSelected: (action) async {
                  if (action == 'delete') {
                    await _confirmDeleteTopic(context);
                  } else if (action == 'batch_maturity') {
                    await _batchMaturity(context);
                  }
                },
                itemBuilder: (context) => <PopupMenuEntry<String>>[
                  const PopupMenuItem<String>(
                      value: 'batch_maturity', child: Text('批量调整成熟度')),
                  const PopupMenuItem<String>(
                      value: 'delete', child: Text('删除主题')),
                ],
              ),
            ],
          ),
          children: <Widget>[
            if (entries.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 0, 28, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('还没在这棵树上结果，去添加第一条。',
                      style: TextStyle(
                          color: Colors.grey.shade600, fontSize: 13)),
                ),
              )
            else
              for (final entry in entries.take(visibleCount))
                ListTile(
                  key: Key('knowledge_entry_${entry['id']}'),
                  dense: true,
                  leading: const Icon(Icons.sticky_note_2_outlined,
                      size: 18),
                  title: Text(
                    '${entry['title']}  ${entry['maturity'] == 2 ? '🔴' : entry['maturity'] == 1 ? '🟡' : '🟤'}',
                    style: const TextStyle(fontSize: 14),
                  ),
                  onTap: () => onOpenEntry(entry['id'] as int),
                  // V4.3.1（+38 补丁一）：长按条目 → 删除（+37 硬伤一返工）。
                  onLongPress: () => _confirmDeleteEntry(context, entry),
                ),
            if (!creativeFixed)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => onAddEntry(node['id'] as int),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('加条目',
                        style: TextStyle(fontSize: 13)),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
