// ignore_for_file: deprecated_member_use
// Flutter 3.50 将 material.dart 标记为 deprecated，Material 组件本版本仍可用。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../data/knowledge_database.dart';
import '../data/library_database.dart';
import '../domain/library_catalog.dart';
import 'text_length_hint.dart';

/// V4.5.4（+53）图书馆页（知识区页签第 3 位）。
///
/// PM 完整回执口径：
/// * 列表页：封面网格 + 状态筛选（全部/想读/在读/读完/弃读）+ 最近更新排序；
/// * 详情页：封面大图 + 图书信息 + 遍数列表 + 关联条目汇总（正文/批注评论/
///   回顾三区**默认折叠**，点开才展开，时间戳精确到分钟 `YYYY-MM-DD HH:mm`）；
/// * 录入页：先存图书信息，再关联知识条目（支持稍后补）；详情页直接切状态
///   自动触发遍数；「开启第 N 遍」显式顺延；每遍可加备注；
/// * 快照模式：刷新按引用 ID 重拉正文+批注+回顾覆盖旧快照；源条目删除提示
///   「源条目已删除，是否移除？」；图书自身字段/遍数不跟刷新同步。
class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.store,
    required this.knowledgeStore,
  });

  /// 图书馆读写口（组合根注入，数据层已注入知识快照源）。
  final LibraryDatabase store;

  /// 知识库只读口（关联条目候选 + 搜索；不写知识库）。
  final KnowledgeDatabase knowledgeStore;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  String _filter = 'all';
  String _keyword = '';
  List<Map<String, Object?>> _books = const <Map<String, Object?>>[];
  bool _loading = true;
  String? _docsPath;

  @override
  void initState() {
    super.initState();
    _prepareDocs();
    _reload();
  }

  Future<void> _prepareDocs() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      if (!mounted) return;
      setState(() => _docsPath = docs.path);
    } catch (_) {
      // 无文档目录：封面走占位，不炸页面。
    }
  }

  Future<void> _reload() async {
    final books = await widget.store.books(status: _filter, keyword: _keyword);
    if (!mounted) return;
    setState(() {
      _books = books;
      _loading = false;
    });
  }

  SnackBar _snack(String text) => SnackBar(content: Text(text));

  File? _coverFile(String? relative) {
    final docs = _docsPath;
    if (docs == null || relative == null || relative.isEmpty) return null;
    final file = File('$docs${Platform.pathSeparator}library_covers'
        '${Platform.pathSeparator}$relative');
    return file.existsSync() ? file : null;
  }

  /// 相册选图 → 复制到应用文档目录 library_covers → 存相对文件名
  /// （与衣橱/床品照片同款口径；封面随备份打包由 PhotoAttachment 负责）。
  Future<String?> _pickCover() async {
    try {
      final x = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1200,
        imageQuality: 80,
      );
      if (x == null) return null;
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}${Platform.pathSeparator}library_covers');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final name = 'l_${DateTime.now().millisecondsSinceEpoch}.jpg';
      await File(x.path).copy('${dir.path}${Platform.pathSeparator}$name');
      return name;
    } catch (_) {
      return null;
    }
  }

  Widget _coverThumb(String? relative, {double size = 72}) {
    final file = _coverFile(relative);
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: file != null
          ? Image.file(file, width: size, height: size, fit: BoxFit.cover)
          : Container(
              width: size,
              height: size,
              color: Colors.grey.withAlpha(30),
              child: Icon(Icons.book_outlined, size: size * 0.5, color: Colors.grey),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              key: const Key('library_search'),
              decoration: const InputDecoration(
                labelText: '搜书名 / 作者',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (v) {
                _keyword = v;
                _reload();
              },
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView(
              key: const Key('library_filters'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: <Widget>[
                for (final f in LibraryCatalog.filters)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      key: Key('library_filter_$f'),
                      label: Text(f == 'all' ? '全部' : LibraryCatalog.statusLabel(f)),
                      selected: _filter == f,
                      onSelected: (_) {
                        setState(() => _filter = f);
                        _reload();
                      },
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _books.isEmpty
                    ? Center(
                        key: const Key('library_empty'),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            const Icon(Icons.library_books,
                                size: 56, color: Colors.grey),
                            const SizedBox(height: 8),
                            const Text('还没有书，点右下角 + 添加第一本',
                                style: TextStyle(color: Colors.grey)),
                            const SizedBox(height: 8),
                            FilledButton.tonalIcon(
                              key: const Key('library_empty_add'),
                              icon: const Icon(Icons.add),
                              label: const Text('添加图书'),
                              onPressed: () => _showBookForm(),
                            ),
                          ],
                        ),
                      )
                    : GridView.builder(
                        key: const Key('library_grid'),
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                          childAspectRatio: 0.78,
                        ),
                        itemCount: _books.length,
                        itemBuilder: (context, index) {
                          final b = _books[index];
                          return _bookCard(b);
                        },
                      ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        key: const Key('library_add'),
        onPressed: () => _showBookForm(),
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _bookCard(Map<String, Object?> b) {
    final status = b['status'] as String? ?? '';
    final rating = (b['rating'] as int?) ?? 0;
    return Card(
      key: Key('library_book_${b['id']}'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('library_book_open_${b['id']}'),
        onTap: () => _openBook(b['id'] as int),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              child: _coverThumb(b['cover_path'] as String?),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(b['title'] as String? ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  Text(b['author'] as String? ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.green.withAlpha(30),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(LibraryCatalog.statusLabel(status),
                            style: const TextStyle(fontSize: 11)),
                      ),
                      const Spacer(),
                      if (rating > 0)
                        Text('★$rating',
                            style: const TextStyle(
                                fontSize: 11, color: Colors.amber)),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- 录入 / 编辑（先存图书信息，再关联条目） ----------

  Future<void> _showBookForm({Map<String, Object?>? existing}) async {
    final titleCtrl =
        TextEditingController(text: existing?['title'] as String? ?? '');
    final authorCtrl =
        TextEditingController(text: existing?['author'] as String? ?? '');
    final shelfCtrl = TextEditingController(
        text: existing?['shelf_location'] as String? ?? '');
    final reflectionCtrl =
        TextEditingController(text: existing?['reflection'] as String? ?? '');
    String? coverPath = existing?['cover_path'] as String?;
    var status = existing?['status'] as String? ?? LibraryCatalog.statusWant;
    var rating = (existing?['rating'] as int?) ?? 0;
    final bookId = existing?['id'] as int?;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16,
              16 + MediaQuery.of(context).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(bookId == null ? '添加图书' : '编辑图书',
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                GestureDetector(
                  key: const Key('library_cover_pick'),
                  onTap: () async {
                    final name = await _pickCover();
                    if (name != null) setSheet(() => coverPath = name);
                  },
                  child: _coverThumb(coverPath, size: 88),
                ),
                const SizedBox(height: 4),
                const Text('点封面选图（可选）',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('library_title_field'),
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                      labelText: '书名 *', border: OutlineInputBorder(),
                      isDense: true),
                  onChanged: (_) => setSheet(() {}),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('library_author_field'),
                  controller: authorCtrl,
                  decoration: const InputDecoration(
                      labelText: '作者 *', border: OutlineInputBorder(),
                      isDense: true),
                  onChanged: (_) => setSheet(() {}),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: <Widget>[
                    for (final s in LibraryCatalog.statuses)
                      ChoiceChip(
                        key: Key('library_status_$s'),
                        label: Text(LibraryCatalog.statusLabel(s)),
                        selected: status == s,
                        onSelected: (_) => setSheet(() => status = s),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    const Text('评分：', style: TextStyle(fontSize: 13)),
                    for (var i = 1; i <= 5; i++)
                      IconButton(
                        key: Key('library_rating_$i'),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                            width: 32, height: 32),
                        icon: Icon(i <= rating ? Icons.star : Icons.star_border,
                            color: Colors.amber, size: 22),
                        onPressed: () => setSheet(() => rating = i == rating ? 0 : i),
                      ),
                    if (rating > 0)
                      TextButton(
                        key: const Key('library_rating_clear'),
                        onPressed: () => setSheet(() => rating = 0),
                        child: const Text('清除'),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                TextField(
                  key: const Key('library_shelf_field'),
                  controller: shelfCtrl,
                  decoration: const InputDecoration(
                      labelText: '书架位置（选填）', border: OutlineInputBorder(),
                      isDense: true),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('library_reflection_field'),
                  controller: reflectionCtrl,
                  maxLines: 4,
                  decoration: const InputDecoration(
                      labelText: '读后感（选填，独立字段）',
                      border: OutlineInputBorder(), isDense: true),
                ),
                if (longTextHint(reflectionCtrl.text) != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(longTextHint(reflectionCtrl.text)!,
                        style: const TextStyle(fontSize: 12, color: Colors.orange)),
                  ),
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('library_save'),
                  onPressed: titleCtrl.text.trim().isEmpty ||
                          authorCtrl.text.trim().isEmpty
                      ? null
                      : () => Navigator.pop(context, true),
                  child: const Text('保存'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (saved != true || !mounted) return;
    try {
      if (bookId == null) {
        await widget.store.addBook(
          title: titleCtrl.text.trim(),
          author: authorCtrl.text.trim(),
          coverPath: coverPath,
          status: status,
          rating: rating == 0 ? null : rating,
          shelfLocation: shelfCtrl.text.trim().isEmpty ? null : shelfCtrl.text.trim(),
          reflection: reflectionCtrl.text.trim().isEmpty ? null : reflectionCtrl.text.trim(),
        );
      } else {
        await widget.store.updateBook(
          bookId,
          title: titleCtrl.text.trim(),
          author: authorCtrl.text.trim(),
          coverPath: coverPath,
          rating: rating == 0 ? 0 : rating,
          shelfLocation: shelfCtrl.text.trim().isEmpty ? null : shelfCtrl.text.trim(),
          reflection: reflectionCtrl.text.trim().isEmpty ? null : reflectionCtrl.text.trim(),
        );
      }
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(_snack('已保存'));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(_snack('保存失败：$e'));
    }
  }

  // ---------- 详情页 ----------

  Future<void> _openBook(int bookId) async {
    await showDialog<void>(
      context: context,
      builder: (context) => _BookDetailDialog(
        store: widget.store,
        knowledgeStore: widget.knowledgeStore,
        bookId: bookId,
        coverBuilder: _coverThumb,
        onChanged: () => _reload(),
      ),
    );
  }
}

/// 图书详情弹窗：封面大图 + 图书信息 + 遍数列表 + 关联条目分区折叠。
class _BookDetailDialog extends StatefulWidget {
  const _BookDetailDialog({
    required this.store,
    required this.knowledgeStore,
    required this.bookId,
    required this.coverBuilder,
    required this.onChanged,
  });

  final LibraryDatabase store;
  final KnowledgeDatabase knowledgeStore;
  final int bookId;
  final Widget Function(String? relative, {double size}) coverBuilder;
  final Future<void> Function() onChanged;

  @override
  State<_BookDetailDialog> createState() => _BookDetailDialogState();
}

class _BookDetailDialogState extends State<_BookDetailDialog> {
  Map<String, Object?>? _book;
  List<Map<String, Object?>> _rounds = const <Map<String, Object?>>[];
  List<Map<String, Object?>> _refs = const <Map<String, Object?>>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final book = await widget.store.bookById(widget.bookId);
    final rounds = await widget.store.readingsOf(widget.bookId);
    final refs = await widget.store.entriesOf(widget.bookId);
    if (!mounted) return;
    setState(() {
      _book = book;
      _rounds = rounds;
      _refs = refs;
      _loading = false;
    });
  }

  Future<void> _setStatus(String status) async {
    await widget.store.setStatus(widget.bookId, status);
    await _load();
    await widget.onChanged();
  }

  Future<void> _startNextRound() async {
    await widget.store.startNextRound(widget.bookId);
    await _load();
    await widget.onChanged();
  }

  Future<void> _refreshAll() async {
    final result = await widget.store.refreshAllOfBook(widget.bookId);
    await _load();
    if (!mounted) return;
    final missing = _refs.where((r) => (r['missing'] as int?) == 1).toList();
    if (missing.isNotEmpty) {
      final remove = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('library_missing_dialog'),
          title: const Text('源条目已删除，是否移除？'),
          content: Text('有 ${missing.length} 条关联的知识条目已删除：\n'
              '${missing.map((r) => r['title_snapshot'] as String? ?? '').join('\n')}'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('保留'),
            ),
            FilledButton(
              key: const Key('library_missing_remove'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('移除'),
            ),
          ],
        ),
      );
      if (remove == true) {
        for (final r in missing) {
          await widget.store.removeEntry(r['id'] as int);
        }
        await _load();
      }
    } else if (!mounted) {
      return;
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('刷新完成：${result['synced'] ?? 0} 条已更新'),
      ));
    }
  }

  /// 关联知识条目：搜索候选 → 选中 → 保存引用 ID（快照随后拉）。
  Future<void> _linkEntry() async {
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => _EntryPickerDialog(store: widget.knowledgeStore),
    );
    if (picked == null) return;
    await widget.store.addEntry(widget.bookId, picked);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final book = _book;
    return AlertDialog(
      key: const Key('library_detail_dialog'),
      title: Text(book?['title'] as String? ?? '图书详情'),
      content: SizedBox(
        width: double.maxFinite,
        child: _loading || book == null
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Center(child: widget.coverBuilder(book['cover_path'] as String?, size: 120)),
                    const SizedBox(height: 8),
                    Text('${book['author'] as String? ?? ''}'
                        '${book['shelf_location'] == null ? '' : ' · ${book['shelf_location']}'}',
                        style: const TextStyle(color: Colors.grey)),
                    if (((book['rating'] as int?) ?? 0) > 0)
                      Text('评分：${'★' * (book['rating'] as int)}',
                          style: const TextStyle(color: Colors.amber)),
                    const SizedBox(height: 10),
                    // 状态操作（详情页直接切，自动触发遍数）。
                    Wrap(
                      spacing: 6,
                      children: <Widget>[
                        for (final s in LibraryCatalog.statuses)
                          ChoiceChip(
                            key: Key('library_detail_status_$s'),
                            label: Text(LibraryCatalog.statusLabel(s)),
                            selected: book['status'] == s,
                            onSelected: (_) => _setStatus(s),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // 遍数列表（每遍可加备注）。
                    Row(
                      children: <Widget>[
                        const Text('遍数记录',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                        const Spacer(),
                        TextButton.icon(
                          key: const Key('library_next_round'),
                          icon: const Icon(Icons.replay, size: 16),
                          label: const Text('开启第 N 遍'),
                          onPressed: _startNextRound,
                        ),
                      ],
                    ),
                    for (final r in _rounds)
                      _RoundRow(
                        row: r,
                        onNote: (note) async {
                          await widget.store.updateReadingNote(r['id'] as int, note);
                          await _load();
                        },
                      ),
                    if (_rounds.isEmpty)
                      const Text('暂无遍数记录（改「在读」自动生成第 1 遍）',
                          style: TextStyle(fontSize: 12, color: Colors.grey)),
                    const Divider(height: 20),
                    // 读后感（独立字段，不写入知识库）。
                    if ((book['reflection'] as String? ?? '').isNotEmpty) ...<Widget>[
                      const Text('读后感',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      Text(book['reflection'] as String),
                      const SizedBox(height: 12),
                    ],
                    // 关联条目汇总。
                    Row(
                      children: <Widget>[
                        const Text('关联知识条目',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                        const Spacer(),
                        IconButton(
                          key: const Key('library_refresh'),
                          icon: const Icon(Icons.refresh, size: 18),
                          tooltip: '刷新快照',
                          onPressed: _refreshAll,
                        ),
                        IconButton(
                          key: const Key('library_link_entry'),
                          icon: const Icon(Icons.add_link, size: 18),
                          tooltip: '关联条目',
                          onPressed: _linkEntry,
                        ),
                      ],
                    ),
                    for (final ref in _refs)
                      _EntrySnapshotCard(ref: ref, store: widget.store, onRemoved: _load),
                    if (_refs.isEmpty)
                      const Text('暂无关联条目，点右上角 🔗 添加',
                          style: TextStyle(fontSize: 12, color: Colors.grey)),
                  ],
                ),
              ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}

/// 遍数行（序号 + 起止日期精确到分钟 + 备注可编辑）。
class _RoundRow extends StatelessWidget {
  const _RoundRow({required this.row, required this.onNote});

  final Map<String, Object?> row;
  final Future<void> Function(String note) onNote;

  @override
  Widget build(BuildContext context) {
    final started = (row['started_at'] as int?);
    final finished = (row['finished_at'] as int?);
    final round = (row['round'] as int?) ?? 0;
    final note = row['note'] as String? ?? '';
    return ListTile(
      key: Key('library_round_${row['id']}'),
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(LibraryCatalog.roundLabel(round)),
      subtitle: Text(
        '开始 ${started == null ? '—' : LibraryCatalog.formatMinute(started)}'
        '${finished == null ? ' · 进行中' : ' · 读完 ${LibraryCatalog.formatMinute(finished)}'}'
        '${note.isEmpty ? '' : ' · $note'}',
        style: const TextStyle(fontSize: 12),
      ),
      trailing: IconButton(
        key: Key('library_round_note_${row['id']}'),
        icon: const Icon(Icons.edit_note, size: 18),
        tooltip: '备注',
        onPressed: () async {
          final ctrl = TextEditingController(text: note);
          final ok = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('本遍备注'),
              content: TextField(
                controller: ctrl,
                decoration: const InputDecoration(
                    labelText: '纸质 / 听书 / 精读等', border: OutlineInputBorder()),
              ),
              actions: <Widget>[
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('保存')),
              ],
            ),
          );
          if (ok == true) await onNote(ctrl.text.trim());
        },
      ),
    );
  }
}

/// 关联条目快照卡（正文区 / 批注评论区 / 回顾记录区，各默认折叠）。
class _EntrySnapshotCard extends StatefulWidget {
  const _EntrySnapshotCard({
    required this.ref,
    required this.store,
    required this.onRemoved,
  });

  final Map<String, Object?> ref;
  final LibraryDatabase store;
  final Future<void> Function() onRemoved;

  @override
  State<_EntrySnapshotCard> createState() => _EntrySnapshotCardState();
}

class _EntrySnapshotCardState extends State<_EntrySnapshotCard> {
  bool _bodyOpen = false;
  bool _annotationsOpen = false;
  bool _reviewsOpen = false;

  @override
  Widget build(BuildContext context) {
    final ref = widget.ref;
    final missing = (ref['missing'] as int?) == 1;
    final synced = ref['last_synced_at'] as int?;
    final body = LibraryDatabase.decodeBody(ref['body_json'] as String?);
    final annotations = LibraryDatabase.decodeRows(ref['annotations_json'] as String?);
    final reviews = LibraryDatabase.decodeRows(ref['reviews_json'] as String?);
    final core = body?['core_summary'] as String? ?? '';

    return Card(
      key: Key('library_entry_${ref['id']}'),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    missing
                        ? '关联内容已删除'
                        : (ref['title_snapshot'] as String? ?? '（未同步）'),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  key: Key('library_entry_remove_${ref['id']}'),
                  icon: const Icon(Icons.link_off, size: 18),
                  tooltip: '移除关联',
                  onPressed: () async {
                    await widget.store.removeEntry(ref['id'] as int);
                    await widget.onRemoved();
                  },
                ),
              ],
            ),
            Text(
              '最后同步 ${synced == null ? '—' : LibraryCatalog.formatMinute(synced)}',
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
            if (!missing) ...<Widget>[
              _fold(
                key: Key('library_entry_body_${ref['id']}'),
                label: '正文',
                open: _bodyOpen,
                onToggle: () => setState(() => _bodyOpen = !_bodyOpen),
                children: <Widget>[
                  Text(core.isEmpty ? '（无一句话核心）' : core),
                ],
              ),
              _fold(
                key: Key('library_entry_annotations_${ref['id']}'),
                label: '批注 / 评论（${annotations.length}）',
                open: _annotationsOpen,
                onToggle: () => setState(() => _annotationsOpen = !_annotationsOpen),
                children: <Widget>[
                  for (final a in annotations)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '${a['content'] as String? ?? ''}'
                        '\n　${a['created_at'] is int ? LibraryCatalog.formatMinute(a['created_at'] as int) : ''}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  if (annotations.isEmpty)
                    const Text('（无批注）',
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                ],
              ),
              _fold(
                key: Key('library_entry_reviews_${ref['id']}'),
                label: '回顾记录（${reviews.length}）',
                open: _reviewsOpen,
                onToggle: () => setState(() => _reviewsOpen = !_reviewsOpen),
                children: <Widget>[
                  for (final r in reviews)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '${r['content'] as String? ?? ''}'
                        '\n　${r['reviewed_at'] is int ? LibraryCatalog.formatMinute(r['reviewed_at'] as int) : ''}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  if (reviews.isEmpty)
                    const Text('（无回顾）',
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _fold({
    required Key key,
    required String label,
    required bool open,
    required VoidCallback onToggle,
    required List<Widget> children,
  }) {
    return Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        InkWell(
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: <Widget>[
                Icon(open ? Icons.expand_less : Icons.expand_more, size: 16),
                const SizedBox(width: 4),
                Text(label, style: const TextStyle(fontSize: 13)),
              ],
            ),
          ),
        ),
        if (open) ...children,
      ],
    );
  }
}

/// 知识条目候选选择器（只读搜索，不写知识库）。
class _EntryPickerDialog extends StatefulWidget {
  const _EntryPickerDialog({required this.store});

  final KnowledgeDatabase store;

  @override
  State<_EntryPickerDialog> createState() => _EntryPickerDialogState();
}

class _EntryPickerDialogState extends State<_EntryPickerDialog> {
  final _ctrl = TextEditingController();
  List<Map<String, Object?>> _results = const <Map<String, Object?>>[];

  Future<void> _search(String q) async {
    if (q.trim().isEmpty) {
      setState(() => _results = const <Map<String, Object?>>[]);
      return;
    }
    try {
      final rows = await widget.store.searchEntries(q, limit: 50);
      if (!mounted) return;
      setState(() => _results = rows);
    } catch (_) {
      if (!mounted) return;
      setState(() => _results = const <Map<String, Object?>>[]);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('关联知识条目'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: _ctrl,
              decoration: const InputDecoration(
                  labelText: '搜索标题 / 核心 / 来源',
                  border: OutlineInputBorder(), isDense: true),
              onChanged: _search,
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 300,
              child: _results.isEmpty
                  ? const Text('输入关键词搜索知识条目',
                      style: TextStyle(fontSize: 12, color: Colors.grey))
                  : ListView.builder(
                      key: const Key('library_picker_results'),
                      itemCount: _results.length,
                      itemBuilder: (context, index) {
                        final r = _results[index];
                        return ListTile(
                          key: Key('library_picker_${r['node_id']}'),
                          dense: true,
                          title: Text(r['title'] as String? ?? ''),
                          subtitle: Text(r['core_summary'] as String? ?? '',
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          onTap: () => Navigator.pop(context, r['node_id'] as int),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消')),
      ],
    );
  }
}
