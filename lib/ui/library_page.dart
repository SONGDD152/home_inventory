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

/// V4.5.5（+54）图书馆页（知识区页签第 3 位）。
///
/// PM 二次改造口径（承接衣橱/仓储同构）：
/// * 列表页：撤两列网格，改**单列纵向卡片**（左封面 1:1.4 圆角 + 右书名两行/
///   作者单行/状态胶囊 + 右侧轻箭头），米白底绿点缀，整卡可点进详情；
/// * 详情页：取消居中 modal，改**全屏 push 页**（返回箭头 + 书名 + 更多菜单），
///   大封面可点放大、状态按钮横排不折行、遍数记录、关联条目可跳知识库；
/// * 搜索/语音命中书名或作者唯一一本 → 回车直接进对应全屏详情（语音=输入法
///   转文字进同一搜索框，无需改解析器）；
/// * 录入仍先存图书再关联条目；快照模式/遍数自动算/三区折叠/分钟时间戳
///   全部沿用 V4.5.4（+53）口径不回退。
class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.store,
    required this.knowledgeStore,
    this.onOpenEntry,
  });

  /// 图书馆读写口（组合根注入，数据层已注入知识快照源）。
  final LibraryDatabase store;

  /// 知识库只读口（关联条目候选 + 搜索；不写知识库）。
  final KnowledgeDatabase knowledgeStore;

  /// +54：关联条目点击跳知识库（由 KnowledgePage 注入切页签 + 打开条目）。
  /// null = 单测形态，点击只 pop 详情不跳。
  final ValueChanged<int>? onOpenEntry;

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

  /// 相册/拍照选图 → 复制到应用文档目录 library_covers → 存相对文件名
  /// （与衣橱/床品/餐饮照片同款口径；封面随备份打包由 PhotoAttachment 负责）。
  Future<String?> _pickCover({ImageSource source = ImageSource.gallery}) async {
    try {
      final x = await ImagePicker().pickImage(
        source: source,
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

  /// 选图入口：拍照 / 相册二选一（纯本地，沿用 image_picker）。
  Future<void> _chooseCover(void Function(String name) onPicked) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              key: const Key('library_cover_camera'),
              leading: const Icon(Icons.photo_camera),
              title: const Text('拍照'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              key: const Key('library_cover_gallery'),
              leading: const Icon(Icons.photo_library),
              title: const Text('从相册选'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    final name = await _pickCover(source: source);
    if (name != null) onPicked(name);
  }

  /// 封面缩略图：固定比例约 1:1.4，圆角，BoxFit.cover 不拉伸不变形。
  /// [size] 为宽度，高度按 1.4 倍；[square] = true 时用于录入表单旧口径（1:1）。
  Widget _coverThumb(String? relative, {double size = 72, bool square = false}) {
    final w = size;
    final h = square ? size : size * 1.4;
    final file = _coverFile(relative);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: file != null
          ? Image.file(file, width: w, height: h, fit: BoxFit.cover)
          : Container(
              width: w,
              height: h,
              color: Colors.green.withAlpha(16),
              child: Icon(Icons.book_outlined,
                  size: w * 0.46, color: Colors.green.shade300),
            ),
    );
  }

  /// +54：状态胶囊配色——想读橙 / 在读绿 / 读完灰绿 / 弃读灰（绿橙灰口径）。
  static Color statusColor(String status) {
    switch (status) {
      case LibraryCatalog.statusWant:
        return Colors.orange;
      case LibraryCatalog.statusReading:
        return Colors.green;
      case LibraryCatalog.statusDone:
        return Colors.teal;
      case LibraryCatalog.statusDropped:
        return Colors.grey;
      default:
        return Colors.grey;
    }
  }

  /// +54：搜索/语音提交时精确命中唯一书名或作者 → 直接进全屏详情。
  Future<void> _openExactMatch(String value) async {
    final q = value.trim();
    if (q.isEmpty) return;
    final rows = await widget.store.books(keyword: q);
    final exact = rows.where((b) =>
        (b['title'] as String?) == q || (b['author'] as String?) == q).toList();
    if (exact.length == 1 && mounted) {
      await _openBook(exact.first['id'] as int);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFBF9F1), // 米白底，绿点缀。
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              key: const Key('library_search'),
              decoration: const InputDecoration(
                labelText: '搜书名 / 作者',
                hintText: '输入书名或作者，回车直达详情',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (v) {
                _keyword = v;
                _reload();
              },
              onSubmitted: _openExactMatch,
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
                    : ListView.builder(
                        key: const Key('library_grid'), // 旧 key 保留，语义已改单列。
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
                        itemCount: _books.length,
                        itemBuilder: (context, index) => _bookCard(_books[index]),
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

  /// 单列卡片：左封面 1:1.4 + 右书名/作者/状态胶囊 + 轻箭头，整卡进详情。
  Widget _bookCard(Map<String, Object?> b) {
    final status = b['status'] as String? ?? '';
    final id = b['id'] as int;
    final color = statusColor(status);
    return Card(
      key: Key('library_book_$id'),
      margin: const EdgeInsets.symmetric(vertical: 5),
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      color: Colors.white,
      child: InkWell(
        key: Key('library_book_open_$id'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => _openBook(id),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _coverThumb(b['cover_path'] as String?, size: 80),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 112, // 与封面 80×112 对齐。
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(b['title'] as String? ?? '',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      Text(b['author'] as String? ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12, color: Colors.grey)),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: color.withAlpha(28),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(LibraryCatalog.statusLabel(status),
                            style: TextStyle(fontSize: 11, color: color)),
                      ),
                    ],
                  ),
                ),
              ),
              const Icon(Icons.chevron_right, color: Colors.grey, size: 20),
            ],
          ),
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
                  onTap: () => _chooseCover((name) => setSheet(() => coverPath = name)),
                  child: _coverThumb(coverPath, size: 88, square: true),
                ),
                const SizedBox(height: 4),
                const Text('点封面拍照或从相册选（可选）',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('library_title_field'),
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                      labelText: '书名 *', border: OutlineInputBorder(),
                      isDense: true),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('library_author_field'),
                  controller: authorCtrl,
                  decoration: const InputDecoration(
                      labelText: '作者 *', border: OutlineInputBorder(),
                      isDense: true),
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

  /// +54：删除图书（更多菜单入口，二次确认）。
  Future<void> _deleteBook(int bookId) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这本书？'),
        content: const Text('删除后进回收站，可在数据管理恢复。'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              key: const Key('library_delete_confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.store.deleteBook(bookId);
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(_snack('已删除'));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(_snack('删除失败：$e'));
    }
  }

  // ---------- 详情页（+54：全屏 push，非 modal） ----------

  Future<void> _openBook(int bookId) async {
    final book = await widget.store.bookById(bookId);
    if (!mounted || book == null) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => _BookDetailPage(
        store: widget.store,
        knowledgeStore: widget.knowledgeStore,
        bookId: bookId,
        coverBuilder: _coverThumb,
        onChanged: _reload,
        onEdit: (b) => _showBookForm(existing: b),
        onDelete: _deleteBook,
        onOpenEntry: widget.onOpenEntry,
      ),
    ));
    if (mounted) await _reload();
  }
}

/// +54 图书详情**全屏页**：AppBar 返回 + 书名 + 更多；大封面可点放大；
/// 状态按钮横排不折行；遍数记录；关联条目（刷新/解绑/跳知识库）；
/// 底部返回 + 记笔记 + 更新进度。背景不漏列表（MaterialPageRoute 全屏）。
class _BookDetailPage extends StatefulWidget {
  const _BookDetailPage({
    required this.store,
    required this.knowledgeStore,
    required this.bookId,
    required this.coverBuilder,
    required this.onChanged,
    required this.onEdit,
    required this.onDelete,
    this.onOpenEntry,
  });

  final LibraryDatabase store;
  final KnowledgeDatabase knowledgeStore;
  final int bookId;
  final Widget Function(String? relative, {double size, bool square}) coverBuilder;
  final Future<void> Function() onChanged;
  final Future<void> Function(Map<String, Object?> book) onEdit;
  final Future<void> Function(int bookId) onDelete;
  final ValueChanged<int>? onOpenEntry;

  @override
  State<_BookDetailPage> createState() => _BookDetailPageState();
}

class _BookDetailPageState extends State<_BookDetailPage> {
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
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('刷新完成：${result['synced'] ?? 0} 条已更新'),
      ));
    }
  }

  /// 关联条目：搜索候选 → 选中 → 保存引用 ID（快照随后拉）。
  Future<void> _linkEntry() async {
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => _EntryPickerDialog(store: widget.knowledgeStore),
    );
    if (picked == null) return;
    await widget.store.addEntry(widget.bookId, picked);
    await _load();
  }

  /// 更多菜单删除：二次确认 → 删后进回收站 → 退出全屏详情。
  Future<void> _confirmDelete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这本书？'),
        content: const Text('删除后进回收站，可在数据管理恢复。'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              key: const Key('library_delete_confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.onDelete(widget.bookId);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  /// 点关联条目 → 退出全屏详情 → 回调 KnowledgePage 跳知识系统页签并打开条目。
  Future<void> _openKnowledgeEntry(int nodeId) async {
    Navigator.of(context).pop();
    widget.onOpenEntry?.call(nodeId);
  }

  /// 大封面点开放大。
  void _zoomCover(String? relative) {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: Colors.transparent,
        child: Center(
          child: widget.coverBuilder(relative, size: 260, square: true),
        ),
      ),
    );
  }

  /// 底部「记笔记」：编辑读后感（独立字段，不写知识库）。
  Future<void> _editReflection() async {
    final book = _book;
    if (book == null) return;
    final ctrl = TextEditingController(text: book['reflection'] as String? ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('记笔记 · 读后感'),
        content: TextField(
          controller: ctrl,
          maxLines: 6,
          decoration: const InputDecoration(
              labelText: '读后感（独立字段）', border: OutlineInputBorder()),
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              key: const Key('library_reflection_save'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('保存')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.store.updateBook(widget.bookId,
        reflection: ctrl.text.trim().isEmpty ? null : ctrl.text.trim());
    await _load();
    await widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final book = _book;
    final title = book?['title'] as String? ?? '图书详情';
    final status = book?['status'] as String? ?? '';
    return Scaffold(
      key: const Key('library_detail_dialog'), // 旧 key 保留，语义改全屏页。
      backgroundColor: const Color(0xFFFBF9F1),
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        leading: IconButton(
          key: const Key('library_detail_back'),
          icon: const Icon(Icons.arrow_back),
          tooltip: '返回',
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: <Widget>[
          PopupMenuButton<String>(
            key: const Key('library_detail_more'),
            onSelected: (value) async {
              if (value == 'edit' && book != null) {
                await widget.onEdit(book);
                await _load();
              } else if (value == 'delete') {
                await _confirmDelete();
              }
            },
            itemBuilder: (context) => const <PopupMenuEntry<String>>[
              PopupMenuItem<String>(value: 'edit', child: Text('编辑图书')),
              PopupMenuItem<String>(value: 'delete', child: Text('删除图书')),
            ],
          ),
        ],
      ),
      body: _loading || book == null
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              key: const Key('library_detail_scroll'),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // 大封面居中（屏宽 40~50%），可点放大。
                  Center(
                    child: GestureDetector(
                      key: const Key('library_cover_zoom'),
                      onTap: () => _zoomCover(book['cover_path'] as String?),
                      child: widget.coverBuilder(book['cover_path'] as String?, size: 160),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '${book['author'] as String? ?? ''}'
                    '${book['shelf_location'] == null ? '' : ' · ${book['shelf_location']}'}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.grey, fontSize: 13),
                  ),
                  if (((book['rating'] as int?) ?? 0) > 0)
                    Text('评分：${'★' * (book['rating'] as int)}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.amber)),
                  const SizedBox(height: 14),
                  // 状态按钮组：横排不折行，点击即切并留痕。
                  Row(
                    children: <Widget>[
                      for (final s in LibraryCatalog.statuses)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: _statusButton(s, selected: status == s),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // 遍数记录。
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
                    _EntrySnapshotCard(
                      ref: ref,
                      store: widget.store,
                      onRemoved: _load,
                      onOpen: (nodeId) => _openKnowledgeEntry(nodeId),
                    ),
                  if (_refs.isEmpty)
                    const Text('暂无关联条目，点右上角 🔗 添加',
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                ],
              ),
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
          child: Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('library_detail_bottom_back'),
                  icon: const Icon(Icons.arrow_back, size: 16),
                  label: const Text('返回'),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('library_note'),
                  icon: const Icon(Icons.note_add, size: 16),
                  label: const Text('记笔记'),
                  onPressed: _editReflection,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  key: const Key('library_progress'),
                  icon: const Icon(Icons.flag, size: 16),
                  label: const Text('更新进度'),
                  onPressed: _startNextRound,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusButton(String status, {required bool selected}) {
    final color = _LibraryPageState.statusColor(status);
    return InkWell(
      key: Key('library_detail_status_$status'),
      borderRadius: BorderRadius.circular(8),
      onTap: () => _setStatus(status),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: selected ? color : Colors.white,
          border: Border.all(color: color, width: 1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          LibraryCatalog.statusLabel(status),
          textAlign: TextAlign.center,
          style: TextStyle(
              fontSize: 12, color: selected ? Colors.white : color),
        ),
      ),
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
    required this.onOpen,
  });

  final Map<String, Object?> ref;
  final LibraryDatabase store;
  final Future<void> Function() onRemoved;
  final ValueChanged<int> onOpen;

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
    final nodeId = ref['node_id'] as int?;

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
                  child: InkWell(
                    key: Key('library_entry_open_${ref['id']}'),
                    onTap: missing || nodeId == null
                        ? null
                        : () => widget.onOpen(nodeId),
                    child: Text(
                      missing
                          ? '关联内容已删除'
                          : (ref['title_snapshot'] as String? ?? '（未同步）'),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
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
              '最后同步 ${synced == null ? '—' : LibraryCatalog.formatMinute(synced)}'
              '${missing || nodeId == null ? '' : ' · 点标题跳知识库'}',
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
