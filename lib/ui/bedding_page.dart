// ignore_for_file: deprecated_member_use
// Flutter 3.50 将 material.dart 标记为 deprecated，Material 组件本版本仍可用。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../data/bedding_database.dart';
import '../domain/bedding_catalog.dart';

/// V4.4.5（+44 衣寝返工）：床品页（衣寝侧栏「床品」标签主体）。
///
/// 品类四类（被子/褥子/床垫/床单被套）、独立位置体系（床/储物箱/阳台
/// 等，与衣橱/仓储完全隔离）、状态四态（干净/晾晒中/待洗/已洗未收）、
/// 待洗超 3 天进生活区概览催办（与衣橱合并显示）、换季提醒。
///
/// 红线落地：
/// * 纯本地不联网——换季手动切，无任何自动归类；
/// * 独立模块——数据只进 [BeddingDatabase]（bedding.db），不碰衣橱/仓储账；
/// * **条目可编辑**（+44 返工②同款教训）：详情弹窗带「编辑」入口，
///   编辑不碰状态字段，流转记录不丢。
class BeddingPage extends StatefulWidget {
  const BeddingPage({super.key, required this.store});

  final BeddingDatabase store;

  @override
  State<BeddingPage> createState() => _BeddingPageState();
}

class _BeddingPageState extends State<BeddingPage> {
  List<Map<String, Object?>> _items = const <Map<String, Object?>>[];
  List<Map<String, Object?>> _locations = const <Map<String, Object?>>[];

  String _filterCategory = 'all';
  String _filterStatus = 'all_status';

  // V4.5.2（+51）：与衣橱同款——筛选默认折叠，给床品列表腾可视区。
  bool _filtersExpanded = false;

  String? _seasonHint;
  bool _showSeasonHint = false;

  String? _docsPath;

  @override
  void initState() {
    super.initState();
    _reload();
    _ensureDocsPath();
  }

  Future<void> _ensureDocsPath() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      if (!mounted) return;
      setState(() => _docsPath = docs.path);
    } catch (_) {
      // 降级：路径拿不到就不显示缩略图（照片字段不受影响）。
    }
  }

  Future<void> _reload() async {
    final items = await widget.store.items();
    final locations = await widget.store.allLocations();
    if (!mounted) return;
    setState(() {
      _items = items;
      _locations = locations;
    });
  }

  // ---------- 照片（可选，V4.4.9 PM 反馈补入口）：相册选图 → 复制到应用文档目录 → 存相对文件名 ----------

  Future<String?> _pickPhoto() async {
    try {
      final picker = ImagePicker();
      final x = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1200,
        imageQuality: 80,
      );
      if (x == null) return null;
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/bedding_photos');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final name = 'b_${DateTime.now().millisecondsSinceEpoch}.jpg';
      await File(x.path).copy('${dir.path}/$name');
      return name;
    } catch (_) {
      return null; // 降级：无相册权限/取消 → 不带照片保存。
    }
  }

  File? _photoFile(String? relativeName) {
    if (relativeName == null || relativeName.isEmpty) return null;
    final docs = _docsPath;
    if (docs == null) return null;
    return File('$docs/bedding_photos/$relativeName');
  }

  /// 缩略图（照片/占位两态；渲染口径与衣橱 _thumb 一致）。
  Widget _beddingThumb(Map<String, Object?> it, {double size = 44}) {
    final photo = _photoFile(it['photo_path'] as String?);
    final hasPhoto = photo != null && photo.existsSync();
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: hasPhoto
          ? Image.file(photo, width: size, height: size,
              fit: BoxFit.cover,
              key: Key('bedding_photo_img_${it['id']}'))
          : Container(
              width: size,
              height: size,
              color: Colors.grey.withAlpha(40),
              child: Icon(Icons.bed, size: size * 0.5, color: Colors.grey),
            ),
    );
  }

  List<Map<String, Object?>> get _filteredItems => _items.where((it) {
        if (_filterCategory != 'all' &&
            it['category'] != _filterCategory) {
          return false;
        }
        if (_filterStatus != 'all_status' &&
            it['status'] != _filterStatus) {
          return false;
        }
        return true;
      }).toList();

  @override
  Widget build(BuildContext context) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        key: const Key('bedding_page'),
        appBar: AppBar(
          title: const Text('床品'),
          bottom: TabBar(
            tabs: const <Tab>[
              Tab(text: '床品'),
              Tab(text: '位置'),
            ],
          ),
        ),
        floatingActionButton: FloatingActionButton(
          key: const Key('bedding_add_button'),
          heroTag: 'bedding_add',
          onPressed: () => _showItemForm(null),
          child: const Icon(Icons.add),
        ),
        body: TabBarView(
          children: <Widget>[
            _buildItemsTab(nowMs),
            _buildLocationsTab(),
          ],
        ),
      ),
    );
  }

  // ---------- 床品签 ----------

  Widget _buildItemsTab(int nowMs) {
    return Column(
      children: <Widget>[
        _buildFilterHeader(),
        if (_filtersExpanded) ...<Widget>[
          _buildSeasonCard(nowMs),
          _buildFilterBar(),
        ],
        Expanded(
          child: _filteredItems.isEmpty
              ? Center(
                  key: const Key('bedding_empty'),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Text('还没有床品记录',
                          style: TextStyle(color: Colors.grey)),
                      const SizedBox(height: 8),
                      TextButton(
                        key: const Key('bedding_empty_add'),
                        onPressed: () => _showItemForm(null),
                        child: const Text('记一件床品'),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  key: const Key('bedding_item_list'),
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 80),
                  itemCount: _filteredItems.length,
                  itemBuilder: (context, index) =>
                      _itemCard(_filteredItems[index], nowMs),
                ),
        ),
      ],
    );
  }

  /// V4.5.2（+51）：筛选折叠头（与衣橱同款）——一行摘要 + 展开/收起。
  Widget _buildFilterHeader() {
    final category = _filterCategory == 'all'
        ? '全部'
        : (BeddingCatalog.categoryLabels[_filterCategory] ?? _filterCategory);
    final status = _filterStatus == 'all_status'
        ? '状态不限'
        : BeddingCatalog.statusLabel(_filterStatus);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: InkWell(
        key: const Key('bedding_filter_toggle'),
        onTap: () => setState(() => _filtersExpanded = !_filtersExpanded),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(10),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: <Widget>[
              const Icon(Icons.filter_list, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '筛选：$category · $status',
                  key: const Key('bedding_filter_summary'),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                _filtersExpanded ? '收起' : '展开',
                style: const TextStyle(fontSize: 12, color: Colors.teal),
              ),
              Icon(
                _filtersExpanded ? Icons.expand_less : Icons.expand_more,
                size: 18,
                color: Colors.teal,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSeasonCard(int nowMs) {
    return Card(
      key: const Key('bedding_season_card'),
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text('当前季节（换季提醒用）',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(
              key: const Key('bedding_season_selector'),
              spacing: 6,
              children: <Widget>[
                for (final s in BeddingDatabase.seasons)
                  ChoiceChip(
                    label: Text(BeddingCatalog.seasonLabels[s] ?? s,
                        style: const TextStyle(fontSize: 12)),
                    selected: _seasonHint == s,
                    onSelected: (_) => _switchSeason(s),
                  ),
              ],
            ),
            if (_showSeasonHint && _seasonHint != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  key: const Key('bedding_season_hint'),
                  _seasonHint!,
                  style: TextStyle(
                      fontSize: 12.5, color: Colors.orange.shade800),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 换季提醒：只提示可收几件，**不动任何数据**（红线：不自动归类）。
  Future<void> _switchSeason(String season) async {
    final count = await widget.store.offSeasonCleanCount(season);
    if (!mounted) return;
    setState(() {
      _seasonHint = BeddingCatalog.seasonSwitchHint(
        fromSeason: _seasonHint ?? '四季通用',
        toSeason: season,
        offSeasonCleanCount: count,
      );
      _showSeasonHint = true;
    });
  }

  Widget _buildFilterBar() {
    Widget chip(String value, String label,
            {required String group, required void Function(String) onPick}) =>
        ChoiceChip(
          label: Text(label, style: const TextStyle(fontSize: 12)),
          selected: group == value,
          onSelected: (_) => setState(() => onPick(value)),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            key: const Key('bedding_filter_category'),
            spacing: 6,
            children: <Widget>[
              chip('all', '全部',
                  group: _filterCategory,
                  onPick: (v) => _filterCategory = v),
              for (final c in BeddingDatabase.categories)
                chip(c, BeddingCatalog.categoryLabels[c] ?? c,
                    group: _filterCategory,
                    onPick: (v) => _filterCategory = v),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            key: const Key('bedding_filter_status'),
            spacing: 6,
            children: <Widget>[
              chip('all_status', '状态不限',
                  group: _filterStatus, onPick: (v) => _filterStatus = v),
              chip(BeddingDatabase.statusClean, '干净',
                  group: _filterStatus, onPick: (v) => _filterStatus = v),
              chip(BeddingDatabase.statusDrying, '晾晒中',
                  group: _filterStatus, onPick: (v) => _filterStatus = v),
              chip(BeddingDatabase.statusCare, '待洗',
                  group: _filterStatus, onPick: (v) => _filterStatus = v),
              chip(BeddingDatabase.statusWashed, '已洗未收',
                  group: _filterStatus, onPick: (v) => _filterStatus = v),
            ],
          ),
        ],
      ),
    );
  }

  Widget _itemCard(Map<String, Object?> it, int nowMs) {
    final id = it['id'] as int;
    final category = it['category'] as String;
    return ListTile(
      key: Key('bedding_item_card_$id'),
      // V4.4.9：列表带照片缩略图（没照片显示占位图标）。
      leading: _beddingThumb(it),
      onLongPress: () => _confirmDeleteItem(it),
      // +44 返工②同款：点卡片进详情（详情带编辑入口，不留只读）。
      onTap: () => _showItemDetail(it, nowMs),
      title: Text(
        '${it['name']}',
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '${BeddingCatalog.categoryLabels[category] ?? category}'
        ' · ${BeddingCatalog.seasonLabels[it['season']] ?? it['season']}'
        ' · ${BeddingCatalog.statusLabel(it['status'] as String)}'
        ' · ${BeddingCatalog.unusedLabel(
            (it['last_used_at'] as num?)?.toInt(),
            (it['created_at'] as num?)?.toInt() ?? 0,
            nowMs: nowMs)}',
        style: const TextStyle(fontSize: 12),
      ),
      trailing: PopupMenuButton<String>(
        key: Key('bedding_status_button_$id'),
        tooltip: '改状态 / 记使用',
        onSelected: (s) async {
          if (s == 'mark_used') {
            // 显式动作：晾晒完铺回/换洗完点一下记使用（不自动算）。
            await widget.store.markUsed(id);
          } else {
            await widget.store.setItemStatus(id, s);
          }
          await _reload();
        },
        itemBuilder: (context) => <PopupMenuEntry<String>>[
          const PopupMenuItem<String>(
            value: 'mark_used',
            height: 40,
            child: Text('记一次使用', style: TextStyle(fontSize: 13)),
          ),
          const PopupMenuDivider(),
          for (final s in <String>[
            BeddingDatabase.statusClean,
            BeddingDatabase.statusDrying,
            BeddingDatabase.statusCare,
            BeddingDatabase.statusWashed,
          ])
            PopupMenuItem<String>(
              value: s,
              child: Text(BeddingCatalog.statusLabel(s)),
            ),
        ],
        icon: const Icon(Icons.more_vert, size: 20),
      ),
    );
  }

  Future<void> _confirmDeleteItem(Map<String, Object?> it) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('bedding_delete_confirm'),
        title: const Text('删除床品'),
        content: Text('确定删除「${it['name']}」吗？（可进回收站找回前先确认）'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.store.deleteItem(it['id'] as int);
    await _reload();
  }

  // ---------- 详情弹窗（编辑入口；+44 返工②同款口径） ----------

  Future<void> _showItemDetail(Map<String, Object?> it, int nowMs) async {
    final id = it['id'] as int;
    final category = it['category'] as String;
    final locationName = _locationName(it['location_id'] as int?);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('床品详情',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              // V4.4.9：详情带照片（有照片显示，无照片不占位）。
              if (((it['photo_path'] as String?) ?? '').isNotEmpty &&
                  (_photoFile(it['photo_path'] as String?)
                          ?.existsSync() ??
                      false))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(
                      _photoFile(it['photo_path'] as String?)!,
                      width: 96,
                      height: 96,
                      fit: BoxFit.cover,
                      key: Key('bedding_detail_photo_$id'),
                    ),
                  ),
                ),
              _detailRow('名称', '${it['name']}'),
              _detailRow('品类',
                  BeddingCatalog.categoryLabels[category] ?? category),
              _detailRow('季节',
                  BeddingCatalog.seasonLabels[it['season']] ?? '${it['season']}'),
              if (locationName != null) _detailRow('位置', locationName),
              _detailRow('状态',
                  BeddingCatalog.statusLabel(it['status'] as String)),
              _detailRow('待洗计时起点',
                  _fmtDate((it['status_changed_at'] as num?)?.toInt() ?? 0)),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('关闭'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: Key('bedding_detail_edit_$id'),
                    icon: const Icon(Icons.edit, size: 16),
                    label: const Text('编辑'),
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      _showItemForm(it);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailRow(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 88,
              child: Text(label,
                  style: const TextStyle(fontSize: 13, color: Colors.grey)),
            ),
            Expanded(child: Text(value, style: const TextStyle(fontSize: 14))),
          ],
        ),
      );

  String _fmtDate(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
  }

  String? _locationName(int? id) {
    if (id == null) return null;
    for (final l in _locations) {
      if (l['id'] == id) return l['name'] as String?;
    }
    return null;
  }

  // ---------- 录入/编辑表单 ----------

  Future<void> _showItemForm(Map<String, Object?>? existing) async {
    final nameC = TextEditingController(text: existing?['name'] as String? ?? '');
    String category = existing?['category'] as String? ??
        BeddingDatabase.categories.first;
    String season = existing?['season'] as String? ?? 'all';
    int? locationId = (existing?['location_id'] as num?)?.toInt();
    // V4.4.9（+48 PM 反馈「记一件床品没有添加照片的位置」）：表单带照片入口。
    String? photoName = existing?['photo_path'] as String?;
    if (photoName != null && photoName.isEmpty) photoName = null;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
              16, 16, 16, MediaQuery.of(sheetContext).viewInsets.bottom + 16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(existing == null ? '记一件床品' : '编辑床品',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('bedding_name_field'),
                  controller: nameC,
                  decoration: const InputDecoration(
                      labelText: '名称（如：夏凉被）', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 10),
                const Text('品类（四类）',
                    style: TextStyle(fontSize: 13, color: Colors.grey)),
                Wrap(
                  key: const Key('bedding_category_chips'),
                  spacing: 6,
                  children: <Widget>[
                    for (final c in BeddingDatabase.categories)
                      ChoiceChip(
                        label: Text(
                            BeddingCatalog.categoryLabels[c] ?? c,
                            style: const TextStyle(fontSize: 12)),
                        selected: category == c,
                        onSelected: (_) =>
                            setSheetState(() => category = c),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text('季节', style: TextStyle(fontSize: 13, color: Colors.grey)),
                Wrap(
                  key: const Key('bedding_season_chips'),
                  spacing: 6,
                  children: <Widget>[
                    for (final s in BeddingDatabase.seasons)
                      ChoiceChip(
                        label: Text(
                            BeddingCatalog.seasonLabels[s] ?? s,
                            style: const TextStyle(fontSize: 12)),
                        selected: season == s,
                        onSelected: (_) => setSheetState(() => season = s),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                // 照片（可选）：相册选图 → 应用内档；口径与衣橱同款。
                Row(
                  children: <Widget>[
                    GestureDetector(
                      key: const Key('bedding_photo_pick'),
                      onTap: () async {
                        final name = await _pickPhoto();
                        if (name != null) {
                          setSheetState(() => photoName = name);
                        }
                      },
                      child: Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: photoName == null
                            ? const Icon(Icons.photo, color: Colors.grey)
                            : const Icon(Icons.check, color: Colors.green),
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Expanded(
                      child: Text('照片（可选）：相册选一张，存应用内不联网',
                          style: TextStyle(fontSize: 12, color: Colors.grey)),
                    ),
                  ],
                ),
                const Text('位置（独立位置体系，与衣橱/仓储隔离）',
                    style: TextStyle(fontSize: 13, color: Colors.grey)),
                Wrap(
                  key: const Key('bedding_location_chips'),
                  spacing: 6,
                  children: <Widget>[
                    ChoiceChip(
                      label: const Text('不指定',
                          style: TextStyle(fontSize: 12)),
                      selected: locationId == null,
                      onSelected: (_) =>
                          setSheetState(() => locationId = null),
                    ),
                    for (final l in _locations)
                      ChoiceChip(
                        label: Text('${l['name']}',
                            style: const TextStyle(fontSize: 12)),
                        selected: locationId == l['id'],
                        onSelected: (_) => setSheetState(
                            () => locationId = l['id'] as int),
                      ),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    TextButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const Key('bedding_save_button'),
                      onPressed: () async {
                        try {
                          if (existing == null) {
                            await widget.store.addItem(
                              name: nameC.text,
                              category: category,
                              season: season,
                              locationId: locationId,
                              photoPath: photoName,
                            );
                          } else {
                            // 编辑不碰状态字段——流转记录不丢。
                            await widget.store.updateItem(
                              existing['id'] as int,
                              name: nameC.text,
                              category: category,
                              season: season,
                              locationId: locationId,
                              photoPath: photoName,
                            );
                          }
                        } on ArgumentError catch (e) {
                          if (sheetContext.mounted) {
                            ScaffoldMessenger.of(sheetContext).showSnackBar(
                              SnackBar(content: Text('${e.message}')),
                            );
                          }
                          return;
                        }
                        Navigator.pop(sheetContext);
                        await _reload();
                      },
                      child: const Text('保存'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---------- 位置签（独立位置树） ----------

  Widget _buildLocationsTab() {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text('床品位置（床/储物箱/阳台等，三层封顶）',
                    style:
                        TextStyle(fontSize: 13, color: Colors.grey.shade700)),
              ),
              FilledButton.tonalIcon(
                key: const Key('bedding_location_add'),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('加位置'),
                onPressed: () => _showLocationForm(null),
              ),
            ],
          ),
        ),
        Expanded(
          child: _locations.isEmpty
              ? const Center(
                  key: Key('bedding_location_empty'),
                  child: Text('还没有位置，加一个吧',
                      style: TextStyle(color: Colors.grey)))
              : ListView.builder(
                  key: const Key('bedding_location_list'),
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 80),
                  itemCount: _locations.length,
                  itemBuilder: (context, index) {
                    final l = _locations[index];
                    final parent = l['parent_id'] as int?;
                    return ListTile(
                      key: Key('bedding_location_${l['id']}'),
                      leading: Icon(parent == null
                          ? Icons.inventory_2
                          : Icons.subdirectory_arrow_right,
                          size: 20),
                      title: Text('${l['name']}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          IconButton(
                            icon: const Icon(Icons.edit, size: 18),
                            onPressed: () => _showLocationForm(l),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18),
                            onPressed: () => _confirmDeleteLocation(l),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _showLocationForm(Map<String, Object?>? existing) async {
    final nameC = TextEditingController(text: existing?['name'] as String? ?? '');
    int? parentId = (existing?['parent_id'] as num?)?.toInt();
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
              16, 16, 16, MediaQuery.of(sheetContext).viewInsets.bottom + 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(existing == null ? '加床品位置' : '编辑位置',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              TextField(
                key: const Key('bedding_location_name'),
                controller: nameC,
                decoration: const InputDecoration(
                    labelText: '名称（如：主卧床/储物箱/阳台柜）',
                    border: OutlineInputBorder()),
              ),
              if (existing == null) ...<Widget>[
                const SizedBox(height: 8),
                const Text('上级位置（可选，三层封顶）',
                    style: TextStyle(fontSize: 13, color: Colors.grey)),
                Wrap(
                  spacing: 6,
                  children: <Widget>[
                    ChoiceChip(
                      label: const Text('顶级', style: TextStyle(fontSize: 12)),
                      selected: parentId == null,
                      onSelected: (_) =>
                          setSheetState(() => parentId = null),
                    ),
                    for (final l in _locations)
                      ChoiceChip(
                        label: Text('${l['name']}',
                            style: const TextStyle(fontSize: 12)),
                        selected: parentId == l['id'],
                        onSelected: (_) =>
                            setSheetState(() => parentId = l['id'] as int),
                      ),
                  ],
                ),
              ],
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('bedding_location_save'),
                    onPressed: () async {
                      try {
                        if (existing == null) {
                          await widget.store.addLocation(nameC.text,
                              parentId: parentId);
                        } else {
                          await widget.store
                              .updateLocationName(
                                  existing['id'] as int, nameC.text);
                        }
                      } on ArgumentError catch (e) {
                        if (sheetContext.mounted) {
                          ScaffoldMessenger.of(sheetContext).showSnackBar(
                            SnackBar(content: Text('${e.message}')),
                          );
                        }
                        return;
                      }
                      Navigator.pop(sheetContext);
                      await _reload();
                    },
                    child: const Text('保存'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDeleteLocation(Map<String, Object?> l) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除位置「${l['name']}」'),
        content: const Text('位置下有子位置或床品时无法删除。'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.store.deleteLocation(l['id'] as int);
    } on ArgumentError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('${e.message}')));
      }
      return;
    }
    await _reload();
  }
}
