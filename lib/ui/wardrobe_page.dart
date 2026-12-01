// ignore_for_file: deprecated_member_use
// Flutter 3.50 将 material.dart 标记为 deprecated，Material 组件本版本仍可用。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../data/wardrobe_database.dart';
import '../domain/wardrobe_catalog.dart';

/// V4.4.3（+42 衣橱模块）：衣橱页（生活区底栏「衣橱」主体）。
///
/// 三页签：**物品**（列表/筛选/录入/状态切换）/ **搭配**（组合管理 +
/// 「今天穿这套」）/ **穿搭推荐**（手动天气+场合 → 纯本地组合 2~3 套）。
///
/// 红线落地：
/// * 纯本地不联网——天气手动输入，推荐是纯函数组合；
/// * 不自动生成/不自动归类——换季只提醒，不动任何数据；
/// * 独立模块——数据只进 [WardrobeDatabase]（wardrobe.db），不碰仓储账；
/// * 状态文案按品类显示（底层统一存 clean/care/washed）。
class WardrobePage extends StatefulWidget {
  const WardrobePage({super.key, required this.store});

  final WardrobeDatabase store;

  @override
  State<WardrobePage> createState() => _WardrobePageState();
}

class _WardrobePageState extends State<WardrobePage> {
  List<Map<String, Object?>> _items = const <Map<String, Object?>>[];
  List<Map<String, Object?>> _locations = const <Map<String, Object?>>[];
  List<Map<String, Object?>> _outfits = const <Map<String, Object?>>[];

  // 物品签筛选（内存过滤；+44 品类五类平级直选，旧细类值先归一再比对）。
  String _filterGroup = 'all';
  String _filterSeason = 'all_seasons';
  String _filterOccasion = 'all_occasions';
  String _filterStatus = 'all_status';

  // V4.5.2（+51）：筛选面板默认折叠，给物品列表腾出可视区。
  // 展开后四行 chips 原样出现（一个不删），开关只管显隐、不改过滤口径。
  bool _filtersExpanded = false;

  // 推荐签输入。
  final TextEditingController _tempController = TextEditingController(text: '20');
  bool _rainy = false;
  String _recSeason = 'autumn';
  String _recOccasion = 'daily';
  // V4.5.2（+51）：内搭/配饰「需要才推」——默认不勾，勾了才纳入推荐。
  bool _includeInner = false;
  bool _includeAccessories = false;
  List<List<Map<String, Object?>>> _recSets = const <List<Map<String, Object?>>>[];
  bool _recLoaded = false;

  @override
  void initState() {
    super.initState();
    _ensureDocsPath();
    _reload();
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

  @override
  void dispose() {
    _tempController.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final items = await widget.store.items();
    final locations = await widget.store.allLocations();
    final outfits = await widget.store.outfits();
    if (!mounted) return;
    setState(() {
      _items = items;
      _locations = locations;
      _outfits = outfits;
    });
  }

  // ---------- 照片（可选）：拍照/相册 → 复制到应用文档目录 → 存相对文件名 ----------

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
      final dir = Directory('${docs.path}/wardrobe_photos');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final name = 'w_${DateTime.now().millisecondsSinceEpoch}.jpg';
      await File(x.path).copy('${dir.path}/$name');
      return name;
    } catch (_) {
      return null; // 降级：无相册权限/取消 → 不带照片保存。
    }
  }

  File? _photoFile(String? relativeName) {
    if (relativeName == null || relativeName.isEmpty) return null;
    // 展示层：相对文件名 → 应用文档目录绝对路径（照片存内档，不联网）。
    // docsPath 由 _ensureDocsPath 预取缓存，未就绪时返回 null（无缩略图）。
    final docs = _docsPath;
    if (docs == null) return null;
    return File('$docs/wardrobe_photos/$relativeName');
  }

  String? _docsPath;

  // ---------- 物品签 ----------

  /// +44 品类归一（旧细类 → 五类；五类原样）。
  String _normCat(Object? category) =>
      WardrobeCatalog.normalizeCategory(category as String? ?? '');

  List<Map<String, Object?>> get _filteredItems {
    final cats = _filterGroup == 'all'
        ? WardrobeCatalog.mainCategories
        : <String>[_filterGroup];
    return _items.where((it) {
      if (!cats.contains(_normCat(it['category']))) return false;
      final season = it['season'] as String;
      if (_filterSeason != 'all_seasons' &&
          season != _filterSeason &&
          season != 'all') {
        return false;
      }
      if (_filterOccasion != 'all_occasions' &&
          it['occasion'] != _filterOccasion) {
        return false;
      }
      if (_filterStatus != 'all_status' && it['status'] != _filterStatus) {
        return false;
      }
      return true;
    }).toList();
  }

  Widget _buildItemsTab() {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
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
                  key: const Key('wardrobe_empty'),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Icon(Icons.checkroom,
                          size: 40, color: Colors.grey),
                      const SizedBox(height: 12),
                      const Text('衣橱还是空的',
                          style: TextStyle(color: Colors.grey)),
                      const SizedBox(height: 8),
                      FilledButton.tonalIcon(
                        key: const Key('wardrobe_empty_add'),
                        onPressed: () => _showItemForm(),
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('去添加第一件'),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  key: const Key('wardrobe_item_list'),
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 80),
                  itemCount: _filteredItems.length,
                  itemBuilder: (context, index) {
                    final it = _filteredItems[index];
                    return _itemCard(it, nowMs);
                  },
                ),
        ),
      ],
    );
  }

  /// V4.5.2（+51）：筛选折叠头——一行摘要 + 展开/收起开关。
  /// 默认收起，四行 chips 与换季卡收进 [if (_filtersExpanded)]；
  /// 摘要只反映当前 [filter] 值，不改过滤口径。
  Widget _buildFilterHeader() {
    final group = _filterGroup == 'all'
        ? '全部'
        : (WardrobeCatalog.categoryLabels[_filterGroup] ?? _filterGroup);
    final season = _filterSeason == 'all_seasons'
        ? '季节不限'
        : (WardrobeCatalog.seasonLabels[_filterSeason] ?? _filterSeason);
    final occasion = _filterOccasion == 'all_occasions'
        ? '场合不限'
        : (WardrobeCatalog.occasionLabels[_filterOccasion] ?? _filterOccasion);
    final status = _filterStatus == 'all_status' ? '状态不限' : _statusText(_filterStatus);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: InkWell(
        key: const Key('wardrobe_filter_toggle'),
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
                  '筛选：$group · $season · $occasion · $status',
                  key: const Key('wardrobe_filter_summary'),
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

  /// 状态展示文案（与 chips 同款，复用 displayLabel 口径）。
  String _statusText(String status) => WardrobeCatalog.statusLabel(status, 'clothes');

  /// 换季卡片：手动选当前季节 → 提示可收（红线：只提醒，不动数据）。
  Widget _buildSeasonCard(int nowMs) {
    // 当前季节近似=最近创建物品的季节？不——手动选择（PM 口径：手动）。
    // 简化：这里只给「四季通用以外按筛选季节看闲置」的提示行。
    final offSeason = _items.where((it) {
      final s = it['season'] as String;
      if (s == 'all' || s == _recSeason) return false;
      return it['status'] == WardrobeDatabase.statusClean;
    }).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Card(
        key: const Key('wardrobe_season_card'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: <Widget>[
              const Icon(Icons.sync_alt, size: 18, color: Colors.teal),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: const Key('wardrobe_season_selector'),
                  initialValue: _recSeason,
                  decoration: const InputDecoration(
                    labelText: '当前季节',
                    border: InputBorder.none,
                    isDense: true,
                  ),
                  items: <String>['spring', 'summer', 'autumn', 'winter']
                      .map((s) => DropdownMenuItem<String>(
                          value: s,
                          child: Text(WardrobeCatalog.seasonLabels[s] ?? s)))
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      final from = _recSeason;
                      _recSeason = v;
                      _seasonHint = WardrobeRecommender.seasonSwitchHint(
                        fromSeason: from,
                        toSeason: v,
                        offSeasonCleanCount: offSeason,
                      );
                      _showSeasonHint = true;
                    });
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String? _seasonHint;
  bool _showSeasonHint = false;

  Widget _buildFilterBar() {
    Widget chip(String value, String label) => ChoiceChip(
          label: Text(label, style: const TextStyle(fontSize: 12)),
          selected: _filterGroup == value,
          onSelected: (_) => setState(() => _filterGroup = value),
        );
    Widget seasonChip(String value, String label) => ChoiceChip(
          label: Text(label, style: const TextStyle(fontSize: 12)),
          selected: _filterSeason == value,
          onSelected: (_) => setState(() => _filterSeason = value),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            key: const Key('wardrobe_filter_group'),
            spacing: 6,
            children: <Widget>[
              chip('all', '全部'),
              // +44 五类平级直选（含帽子）。
              for (final c in WardrobeCatalog.mainCategories)
                chip(c, WardrobeCatalog.categoryLabels[c] ?? c),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            key: const Key('wardrobe_filter_season'),
            spacing: 6,
            children: <Widget>[
              seasonChip('all_seasons', '季节不限'),
              seasonChip('spring', '春'),
              seasonChip('summer', '夏'),
              seasonChip('autumn', '秋'),
              seasonChip('winter', '冬'),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            key: const Key('wardrobe_filter_occasion'),
            spacing: 6,
            children: <Widget>[
              _occasionChip('all_occasions', '场合不限'),
              for (final o in WardrobeDatabase.occasions)
                _occasionChip(
                    o, WardrobeCatalog.occasionLabels[o] ?? o),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            key: const Key('wardrobe_filter_status'),
            spacing: 6,
            children: <Widget>[
              _statusChip('all_status', '状态不限'),
              _statusChip(WardrobeDatabase.statusClean, '干净'),
              _statusChip(WardrobeDatabase.statusCare, '待处理'),
              _statusChip(WardrobeDatabase.statusWashed, '已洗未收'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _occasionChip(String value, String label) => ChoiceChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: _filterOccasion == value,
        onSelected: (_) => setState(() => _filterOccasion = value),
      );

  Widget _statusChip(String value, String label) => ChoiceChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: _filterStatus == value,
        onSelected: (_) => setState(() => _filterStatus = value),
      );

  Widget _itemCard(Map<String, Object?> it, int nowMs) {
    final id = it['id'] as int;
    final category = it['category'] as String;
    final status = it['status'] as String;
    return Card(
      key: Key('wardrobe_item_card_$id'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        leading: Builder(builder: (context) {
          final photo = _photoFile(it['photo_path'] as String?);
          if (photo != null && photo.existsSync()) {
            return ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.file(photo,
                  width: 72, height: 72, fit: BoxFit.cover),
            );
          }
          return const Icon(Icons.checkroom, size: 40, color: Colors.grey);
        }),
        onLongPress: () => _confirmDeleteItem(it),
        // +43 返工②：点卡片进详情（此前只能删除不能编辑——PM 验收口径）。
        onTap: () => _showItemDetail(it),
        title: Text(
          '${it['name']}',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '${WardrobeCatalog.displayLabel(category)}'
          ' · ${WardrobeCatalog.seasonLabels[it['season']] ?? it['season']}'
          ' · ${WardrobeCatalog.occasionLabels[it['occasion']] ?? it['occasion']}'
          '${(it['color'] as String).isEmpty ? '' : ' · ${it['color']}'}'
          '${(it['style'] as String).isEmpty ? '' : ' · ${it['style']}'}'
          ' · ${WardrobeCatalog.unusedLabel(
              (it['last_used_at'] as num?)?.toInt(),
              (it['created_at'] as num?)?.toInt() ?? 0,
              nowMs: nowMs)}',
          style: const TextStyle(fontSize: 12),
        ),
        trailing: PopupMenuButton<String>(
          key: Key('wardrobe_status_button_$id'),
          tooltip: '改状态',
          onSelected: (s) async {
            await widget.store.setItemStatus(id, s);
            await _reload();
          },
          itemBuilder: (context) => <PopupMenuEntry<String>>[
            PopupMenuItem<String>(
              value: WardrobeDatabase.statusClean,
              child: Text(
                  '${_statusMark(status, WardrobeDatabase.statusClean)} 干净'),
            ),
            PopupMenuItem<String>(
              value: WardrobeDatabase.statusCare,
              child: Text(
                  '${_statusMark(status, WardrobeDatabase.statusCare)} ${WardrobeCatalog.careLabelOfCategory[WardrobeCatalog.normalizeCategory(category)] ?? '待处理'}'),
            ),
            PopupMenuItem<String>(
              value: WardrobeDatabase.statusWashed,
              child: Text(
                  '${_statusMark(status, WardrobeDatabase.statusWashed)} 已洗未收'),
            ),
          ],
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: _statusColor(status).withAlpha(30),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              WardrobeCatalog.statusLabel(status, category),
              style: TextStyle(fontSize: 12, color: _statusColor(status)),
            ),
          ),
        ),
      ),
    );
  }

  String _statusMark(String current, String target) =>
      current == target ? '✓ ' : '';

  Color _statusColor(String status) {
    switch (status) {
      case WardrobeDatabase.statusClean:
        return Colors.green;
      case WardrobeDatabase.statusCare:
        return Colors.orange;
      case WardrobeDatabase.statusWashed:
        return Colors.blue;
      default:
        return Colors.grey;
    }
  }

  Future<void> _confirmDeleteItem(Map<String, Object?> it) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除物品'),
        content: Text('「${it['name']}」将软删进回收站，可恢复。确定删除？'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              key: const Key('wardrobe_delete_confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.store.deleteItem(it['id'] as int);
    await _reload();
  }

  // ---------- 详情弹窗（+43 返工②：编辑入口） ----------

  /// 详情弹窗：全字段展示 +「编辑」入口。编辑保存后列表同步（_reload）；
  /// 编辑只改基础字段不碰状态（updateItem 不写 status/status_changed_at），
  /// **流转记录不丢**（PM 验收口径）。
  Future<void> _showItemDetail(Map<String, Object?> it) async {
    final id = it['id'] as int;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final category = it['category'] as String;
    final photo = _photoFile(it['photo_path'] as String?);
    final hasPhoto = photo != null && photo.existsSync();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('物品详情',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              Center(
                child: hasPhoto
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.file(photo,
                            width: 120, height: 120, fit: BoxFit.cover),
                      )
                    : Container(
                        width: 120,
                        height: 120,
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.checkroom,
                            size: 40, color: Colors.grey),
                      ),
              ),
              const SizedBox(height: 10),
              _detailRow('名称', '${it['name']}'),
              _detailRow('品类', WardrobeCatalog.displayLabel(category)),
              _detailRow('季节',
                  WardrobeCatalog.seasonLabels[it['season']] ?? '${it['season']}'),
              _detailRow('场合',
                  WardrobeCatalog.occasionLabels[it['occasion']] ??
                      '${it['occasion']}'),
              if ((it['color'] as String).isNotEmpty)
                _detailRow('颜色', '${it['color']}'),
              if ((it['style'] as String).isNotEmpty)
                _detailRow('风格', '${it['style']}'),
              _detailRow(
                  '状态', WardrobeCatalog.statusLabel(it['status'] as String, category)),
              _detailRow('最近使用',
                  WardrobeCatalog.unusedLabel(
                      (it['last_used_at'] as num?)?.toInt(),
                      (it['created_at'] as num?)?.toInt() ?? 0,
                      nowMs: nowMs)),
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
                    key: Key('wardrobe_detail_edit_$id'),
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
              width: 64,
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 13, color: Colors.grey)),
            ),
            Expanded(
              child: Text(value,
                  style: const TextStyle(fontSize: 14)),
            ),
          ],
        ),
      );

  // ---------- 添加/编辑表单 ----------

  Future<void> _showItemForm([Map<String, Object?>? existing]) async {
    final nameC = TextEditingController(text: existing?['name'] as String? ?? '');
    final colorC = TextEditingController(text: existing?['color'] as String? ?? '');
    final styleC = TextEditingController(text: existing?['style'] as String? ?? '');
    final rawCategory = existing?['category'] as String? ?? 'clothes';
    String category = existing != null
        // 归一为五类值（大类 chips 回填用）。
        ? WardrobeCatalog.normalizeCategory(rawCategory)
        : WardrobeCatalog.catClothes;
    // V4.4.8（+47 PM 拍板恢复两级录入）：旧细类值回填子类
    //（数据从未迁移，恢复后旧记录自动显示回原子类）。
    String? subCategory =
        WardrobeCatalog.isClothesSub(rawCategory) ? rawCategory : null;
    String season = existing?['season'] as String? ?? 'all';
    String occasion = existing?['occasion'] as String? ?? 'daily';
    int? locationId = (existing?['location_id'] as num?)?.toInt();
    // V4.5.2（+51）：一级/二级下拉（都从「位置」页签的数据带过来）。
    // 回填时把已有落点拆成「顶层柜 + 其下节点」；没有就都空（选填）。
    int? topLocationId;
    int? subLocationId;
    if (locationId != null) {
      final root = _rootLocationId(locationId);
      if (root != null) {
        topLocationId = root;
        if (root != locationId) subLocationId = locationId;
      }
    }
    String? photoName = existing?['photo_path'] as String?;
    if (photoName != null && photoName.isEmpty) photoName = null;

    final saved = await showModalBottomSheet<bool>(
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
                Text(existing == null ? '添加衣物' : '编辑衣物',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    // 照片（可选）：相册选图 → 应用内档；无则不占位。
                    GestureDetector(
                      key: const Key('wardrobe_photo_pick'),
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
                TextField(
                  key: const Key('wardrobe_name_field'),
                  controller: nameC,
                  decoration: const InputDecoration(labelText: '名称'),
                ),
                const SizedBox(height: 6),
                // 品类**五类平级直选**（+44 返工③，帽子入列）。
                Wrap(
                  key: const Key('wardrobe_category_chips'),
                  spacing: 6,
                  children: <Widget>[
                    for (final c in WardrobeCatalog.mainCategories)
                      ChoiceChip(
                        label: Text(
                            WardrobeCatalog.categoryLabels[c] ?? c,
                            style: const TextStyle(fontSize: 12)),
                        selected: category == c,
                        onSelected: (_) => setSheetState(() {
                          category = c;
                          // 切走衣服大类 → 子类清空。
                          if (c != WardrobeCatalog.catClothes) {
                            subCategory = null;
                          }
                        }),
                      ),
                  ],
                ),
                // V4.4.8（+47 PM 拍板恢复两级录入）：衣服大类下的子类
                // （上装/下装/外套/连衣裙/套装）；其它四类无子类；
                // 不选 = 普通「衣服」。
                if (category == WardrobeCatalog.catClothes) ...<Widget>[
                  const SizedBox(height: 6),
                  Wrap(
                    key: const Key('wardrobe_subcategory_chips'),
                    spacing: 6,
                    children: <Widget>[
                      for (final s in WardrobeCatalog.clothesSubCategories)
                        ChoiceChip(
                          label: Text(
                              WardrobeCatalog.subCategoryLabels[s] ?? s,
                              style: const TextStyle(fontSize: 12)),
                          selected: subCategory == s,
                          onSelected: (_) => setSheetState(() =>
                              subCategory = subCategory == s ? null : s),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 6),
                // 季节。
                Wrap(
                  spacing: 6,
                  children: <Widget>[
                    for (final s in WardrobeDatabase.seasons)
                      ChoiceChip(
                        label: Text(
                            WardrobeCatalog.seasonLabels[s] ?? s,
                            style: const TextStyle(fontSize: 12)),
                        selected: season == s,
                        onSelected: (_) => setSheetState(() => season = s),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                // 场合。
                Wrap(
                  spacing: 6,
                  children: <Widget>[
                    for (final o in WardrobeDatabase.occasions)
                      ChoiceChip(
                        label: Text(
                            WardrobeCatalog.occasionLabels[o] ?? o,
                            style: const TextStyle(fontSize: 12)),
                        selected: occasion == o,
                        onSelected: (_) => setSheetState(() => occasion = o),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: colorC,
                        decoration:
                            const InputDecoration(labelText: '颜色（如 黑色）'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: styleC,
                        decoration:
                            const InputDecoration(labelText: '风格（如 通勤简约）'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                // V4.5.2（+51）：一级/二级选框——选项全部来自「位置」页签
                // 维护的位置树；新建/改名/删除只在位置页签做，表单不再外挂新建入口。
                // 落点取最深选中项（二级选了用二级，否则一级），可空=不指定。
                DropdownButtonFormField<int?>(
                  key: const Key('wardrobe_location_top'),
                  initialValue: topLocationId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '一级位置（柜）'),
                  items: <DropdownMenuItem<int?>>[
                    const DropdownMenuItem<int?>(
                        value: null, child: Text('不指定')),
                    for (final l in _locations.where((x) => x['parent_id'] == null))
                      DropdownMenuItem<int?>(
                        value: l['id'] as int,
                        child: Text(l['name'] as String),
                      ),
                  ],
                  onChanged: (v) => setSheetState(() {
                    topLocationId = v;
                    subLocationId = null;
                    locationId = v;
                  }),
                ),
                DropdownButtonFormField<int?>(
                  key: const Key('wardrobe_location_sub'),
                  initialValue: subLocationId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '二级位置（层/格，选填）'),
                  items: <DropdownMenuItem<int?>>[
                    const DropdownMenuItem<int?>(
                        value: null, child: Text('不指定')),
                    for (final l in _locations.where((x) =>
                        topLocationId != null &&
                        (x['parent_id'] as num?)?.toInt() == topLocationId))
                      DropdownMenuItem<int?>(
                        value: l['id'] as int,
                        child: Text(l['name'] as String),
                      ),
                  ],
                  onChanged: (v) => setSheetState(() {
                    subLocationId = v;
                    locationId = v ?? topLocationId;
                  }),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    TextButton(
                        onPressed: () => Navigator.pop(sheetContext, false),
                        child: const Text('取消')),
                    FilledButton(
                      key: const Key('wardrobe_save_button'),
                      onPressed: () async {
                        try {
                          // V4.4.8（+47）：选了衣服子类 → 落细类值
                          //（筛选/概况/推荐照旧归一聚合，不受影响）；
                          // 不选子类 = 普通「衣服」。
                          final String savedCategory =
                              (category == WardrobeCatalog.catClothes &&
                                      subCategory != null)
                                  ? subCategory!
                                  : category;
                          if (existing == null) {
                            await widget.store.addItem(
                              name: nameC.text,
                              category: savedCategory,
                              season: season,
                              occasion: occasion,
                              color: colorC.text,
                              style: styleC.text,
                              photoPath: photoName,
                              locationId: locationId,
                            );
                          } else {
                            await widget.store.updateItem(
                              existing['id'] as int,
                              name: nameC.text,
                              category: savedCategory,
                              season: season,
                              occasion: occasion,
                              color: colorC.text,
                              style: styleC.text,
                              photoPath: photoName,
                              locationId: locationId,
                            );
                          }
                          if (sheetContext.mounted) {
                            Navigator.pop(sheetContext, true);
                          }
                        } on ArgumentError catch (e) {
                          if (sheetContext.mounted) {
                            ScaffoldMessenger.of(sheetContext).showSnackBar(
                                SnackBar(content: Text('${e.message}')));
                          }
                        }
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
    if (saved == true) await _reload();
  }

  /// 沿 parent_id 链找最顶层（一级柜）的 id。
  int? _rootLocationId(int id) {
    final byId = <int, Map<String, Object?>>{
      for (final l in _locations) l['id'] as int: l,
    };
    var cur = byId[id];
    var depth = 0;
    while (cur != null && depth < 4) {
      final parent = (cur['parent_id'] as num?)?.toInt();
      if (parent == null) return cur['id'] as int;
      cur = byId[parent];
      depth++;
    }
    return null;
  }

  // ---------- 位置签（V4.5.2 +51：一级=柜；点一级加二级层/格） ----------

  Widget _buildLocationsTab() {
    // V4.5.2（+51）：列表只列一级（柜）；二级（层/格）点一级进管理弹层。
    final tops = _locations.where((l) => l['parent_id'] == null).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              const Expanded(
                child: Text('衣橱位置（先加一级，点一级加二级）',
                    style: TextStyle(fontSize: 13, color: Colors.grey)),
              ),
              FilledButton.tonalIcon(
                key: const Key('wardrobe_location_tab_add'),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('加一级'),
                onPressed: () => _showLocationForm(null, parentId: null),
              ),
            ],
          ),
        ),
        Expanded(
          child: tops.isEmpty
              ? Center(
                  key: const Key('wardrobe_location_empty'),
                  child: Text('还没有一级位置，加一个吧',
                      style: TextStyle(color: Colors.grey)))
              : ListView.builder(
                  key: const Key('wardrobe_location_list'),
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 80),
                  itemCount: tops.length,
                  itemBuilder: (context, index) {
                    final l = tops[index];
                    final subCount = _locations
                        .where((x) =>
                            (x['parent_id'] as num?)?.toInt() == l['id'])
                        .length;
                    return Card(
                      key: Key('wardrobe_location_${l['id']}'),
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      child: ListTile(
                        title: Text(l['name'] as String),
                        subtitle: Text('二级位置 $subCount 个 · 点此管理'),
                        onTap: () => _showSubLocations(l),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            IconButton(
                              key: Key('wardrobe_location_edit_${l['id']}'),
                              icon: const Icon(Icons.edit, size: 20),
                              onPressed: () => _showLocationForm(l),
                            ),
                            IconButton(
                              key: Key('wardrobe_location_del_${l['id']}'),
                              icon: const Icon(Icons.delete_outline, size: 20),
                              onPressed: () => _confirmDeleteLocation(l),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// 二级位置管理弹层：列出该一级下的层/格，可加/改名/删除。
  Future<void> _showSubLocations(Map<String, Object?> top) async {
    final topId = top['id'] as int;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text('${top['name']} · 二级位置',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              ..._locations
                  .where((x) => (x['parent_id'] as num?)?.toInt() == topId)
                  .map((sub) => ListTile(
                        key: Key('wardrobe_sub_location_${sub['id']}'),
                        title: Text(sub['name'] as String),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            IconButton(
                              key: Key('wardrobe_sub_edit_${sub['id']}'),
                              icon: const Icon(Icons.edit, size: 20),
                              onPressed: () => _showLocationForm(sub),
                            ),
                            IconButton(
                              key: Key('wardrobe_sub_del_${sub['id']}'),
                              icon: const Icon(Icons.delete_outline, size: 20),
                              onPressed: () => _confirmDeleteLocation(sub),
                            ),
                          ],
                        ),
                      )),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                key: const Key('wardrobe_sub_location_add'),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('加二级位置（层/格）'),
                onPressed: () => _showLocationForm(null, parentId: topId),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// V4.5.2（+51）：位置新建/改名对话框。
  /// 新建一律由调用方给定层级——一级 parentId=null，二级 parentId=该一级 id；
  /// 弹窗只填名称，不再让用户自己挑上级（避免层级错挂）。
  Future<void> _showLocationForm(
    Map<String, Object?>? existing, {
    int? parentId,
  }) async {
    final nameC =
        TextEditingController(text: existing?['name'] as String? ?? '');
    final effectiveParent =
        existing == null ? parentId : (existing['parent_id'] as num?)?.toInt();
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(existing == null
            ? (effectiveParent == null ? '新建一级位置' : '新建二级位置')
            : '编辑位置'),
        content: TextField(
          key: const Key('wardrobe_location_name'),
          controller: nameC,
          decoration: const InputDecoration(labelText: '名称（如 主卧衣柜 / 第二层）'),
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消')),
          FilledButton(
            key: const Key('wardrobe_location_save'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (saved != true) return;
    try {
      if (existing == null) {
        await widget.store.addLocation(nameC.text, parentId: effectiveParent);
      } else {
        await widget.store
            .updateLocationName(existing['id'] as int, nameC.text);
      }
      await _reload();
    } on ArgumentError catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('${e.message}')));
    }
  }

  /// 删除位置：子位置/占用物品拦截文案走数据层 ArgumentError。
  Future<void> _confirmDeleteLocation(Map<String, Object?> l) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('删除位置「${l['name']}」'),
        content: const Text('位置下有子位置或物品时无法删除。确定删除？'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.store.deleteLocation(l['id'] as int);
      await _reload();
    } on ArgumentError catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('${e.message}')));
    }
  }

  // ---------- 搭配签 ----------

  Widget _buildOutfitsTab() {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text('搭配（衣服+鞋+包+配饰自由组合）',
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade700)),
              ),
              FilledButton.tonalIcon(
                key: const Key('wardrobe_outfit_add'),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('新建搭配'),
                onPressed: () => _showOutfitForm(),
              ),
            ],
          ),
        ),
        Expanded(
          child: _outfits.isEmpty
              ? Center(
                  key: const Key('wardrobe_outfit_empty'),
                  child: const Text('还没有搭配，建一套吧',
                      style: TextStyle(color: Colors.grey)))
              : ListView.builder(
                  key: const Key('wardrobe_outfit_list'),
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 80),
                  itemCount: _outfits.length,
                  itemBuilder: (context, index) =>
                      _outfitCard(_outfits[index]),
                ),
        ),
      ],
    );
  }

  Widget _outfitCard(Map<String, Object?> outfit) {
    final id = outfit['id'] as int;
    return FutureBuilder<List<Map<String, Object?>>>(
      future: widget.store.outfitItemsOf(id),
      builder: (context, snap) {
        final pieces = snap.data ?? const <Map<String, Object?>>[];
        return Card(
          key: Key('wardrobe_outfit_card_$id'),
          margin: const EdgeInsets.symmetric(vertical: 4),
          // 长按删除搭配（原 +42 交互保留，+43 改版不丢）。
          child: GestureDetector(
            onLongPress: () async {
              await widget.store.deleteOutfit(id);
              await _reload();
            },
            child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Expanded(
                      child: Text('${outfit['name']}',
                          style: const TextStyle(
                              fontWeight: FontWeight.w600)),
                    ),
                    FilledButton.tonal(
                      key: Key('wardrobe_outfit_wear_$id'),
                      onPressed: pieces.isEmpty
                          ? null
                          : () => _wearOutfit(id, pieces),
                      child: const Text('今天穿这套',
                          style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
                // 明细逐件带照片（+43 返工①：与推荐卡同一渲染口径）。
                if (pieces.isEmpty)
                  const Text('明细加载中…',
                      style: TextStyle(fontSize: 12, color: Colors.grey))
                else
                  for (final p in pieces) _pieceRow(p),
              ],
            ),
          ),
        ),
      );
    },
    );
  }

  /// 「今天穿这套」：套内每件 → care 状态（文案按品类：待洗/待擦/待理/待护）
  /// + 记最近使用。红线：这是用户显式动作，不是自动归类。
  Future<void> _wearOutfit(
      int outfitId, List<Map<String, Object?>> pieces) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('今天穿这套'),
        content: const Text('套内每件将转为「待洗/待擦/待理/待护」（按品类），'
            '并记录今天使用。确定？'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              key: const Key('wardrobe_wear_confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确定')),
        ],
      ),
    );
    if (confirmed != true) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final p in pieces) {
      await widget.store.setItemStatus(p['id'] as int, WardrobeDatabase.statusCare);
      await widget.store.markUsed(p['id'] as int);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            '已标记穿着（${pieces.length} 件），今日 ${DateTime.fromMillisecondsSinceEpoch(now).month}'
            '月${DateTime.fromMillisecondsSinceEpoch(now).day}日')));
    await _reload();
  }

  Future<void> _showOutfitForm() async {
    final nameC = TextEditingController();
    final selected = <int>{};
    final cleanItems =
        _items.where((i) => i['status'] == WardrobeDatabase.statusClean).toList();
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
              16, 16, 16, MediaQuery.of(sheetContext).viewInsets.bottom + 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              TextField(
                key: const Key('wardrobe_outfit_name'),
                controller: nameC,
                decoration: const InputDecoration(
                    labelText: '搭配名（如 白衬衫通勤套）'),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    children: <Widget>[
                      for (final it in cleanItems)
                        CheckboxListTile(
                          key: Key(
                              'wardrobe_outfit_item_${it['id']}'),
                          dense: true,
                          // V4.4.9（+48 PM 反馈）：选物品行带照片缩略图，
                          // 不再纯文字（没照片的显示衣架占位图标）。
                          // CheckboxListTile 无 leading 参数：secondary 放
                          // 对侧 + controlAffinity trailing = 缩略图在左、
                          // 勾选框在右。
                          secondary: _thumb(it),
                          controlAffinity: ListTileControlAffinity.trailing,
                          value: selected.contains(it['id']),
                          title: Text('${it['name']}'
                              '（${WardrobeCatalog.displayLabel(it['category'] as String)}）'),
                          onChanged: (v) => setSheetState(() {
                            final id = it['id'] as int;
                            v == true
                                ? selected.add(id)
                                : selected.remove(id);
                          }),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                      onPressed: () => Navigator.pop(sheetContext, false),
                      child: const Text('取消')),
                  FilledButton(
                    key: const Key('wardrobe_outfit_save'),
                    onPressed: () async {
                      try {
                        await widget.store
                            .addOutfit(nameC.text, selected.toList());
                        if (sheetContext.mounted) {
                          Navigator.pop(sheetContext, true);
                        }
                      } on ArgumentError catch (e) {
                        if (sheetContext.mounted) {
                          ScaffoldMessenger.of(sheetContext).showSnackBar(
                              SnackBar(content: Text('${e.message}')));
                        }
                      }
                    },
                    child: Text('保存（已选 ${selected.length} 件）'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (saved == true) await _reload();
  }

  // ---------- 推荐签 ----------

  Widget _buildRecommendTab() {
    return SingleChildScrollView(
      key: const Key('wardrobe_recommend_tab'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text('规则：每套 = 上装+下装（或套装/连衣裙）+ 上装内衣+下装内衣'
              '+鞋子+袜子；缺哪件提示哪件。内搭/配饰按需勾选才纳入，'
              '天气场合决定候选范围。',
              key: Key('wardrobe_rec_rule_hint'),
              style: TextStyle(fontSize: 12, color: Colors.teal)),
          const SizedBox(height: 8),
          const Text('手动输入天气（纯本地，不联网）',
              style: TextStyle(fontSize: 13, color: Colors.grey)),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: const Key('wardrobe_temp_field'),
                  controller: _tempController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: '温度（℃）', border: OutlineInputBorder()),
                ),
              ),
              const SizedBox(width: 8),
              SegmentedButton<bool>(
                segments: const <ButtonSegment<bool>>[
                  ButtonSegment<bool>(value: false, label: Text('晴')),
                  ButtonSegment<bool>(value: true, label: Text('雨')),
                ],
                selected: <bool>{_rainy},
                onSelectionChanged: (s) => setState(() => _rainy = s.first),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: <Widget>[
              for (final s in const <String>['spring', 'summer', 'autumn', 'winter'])
                ChoiceChip(
                  key: Key('wardrobe_rec_season_$s'),
                  label: Text(WardrobeCatalog.seasonLabels[s] ?? s,
                      style: const TextStyle(fontSize: 12)),
                  selected: _recSeason == s,
                  onSelected: (_) => setState(() => _recSeason = s),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: <Widget>[
              for (final o in WardrobeDatabase.occasions)
                ChoiceChip(
                  key: Key('wardrobe_rec_occasion_$o'),
                  label: Text(WardrobeCatalog.occasionLabels[o] ?? o,
                      style: const TextStyle(fontSize: 12)),
                  selected: _recOccasion == o,
                  onSelected: (_) => setState(() => _recOccasion = o),
                ),
            ],
          ),
          const SizedBox(height: 6),
          // V4.5.2（+51）：内搭/配饰「需要才推」——默认不勾，勾了才纳入。
          Wrap(
            spacing: 4,
            children: <Widget>[
              FilterChip(
                key: const Key('wardrobe_rec_include_inner'),
                label: const Text('加内搭', style: TextStyle(fontSize: 12)),
                selected: _includeInner,
                onSelected: (v) => setState(() => _includeInner = v),
              ),
              FilterChip(
                key: const Key('wardrobe_rec_include_accessories'),
                label: const Text('加配饰', style: TextStyle(fontSize: 12)),
                selected: _includeAccessories,
                onSelected: (v) => setState(() => _includeAccessories = v),
              ),
            ],
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            key: const Key('wardrobe_recommend_button'),
            icon: const Icon(Icons.auto_awesome, size: 16),
            label: const Text('推荐穿搭'),
            onPressed: _recommend,
          ),
          const SizedBox(height: 12),
          if (_rainy)
            const Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: Text(' rainy：雨天提示——建议少配浅色鞋包（提示文案，不筛物品）',
                  style: TextStyle(fontSize: 12, color: Colors.grey)),
            ),
          if (_recLoaded && _recSets.isEmpty)
            const Text('没有可匹配的穿搭：需上装+下装（或套装/连衣裙），'
                '且干净在柜。内衣/鞋袜缺项会提示但不砍套。'
                '没分上/下装的衣服不算主体，点编辑补个子类。',
                key: Key('wardrobe_rec_empty'),
                style: TextStyle(color: Colors.grey)),
          for (var i = 0; i < _recSets.length; i++)
            _recSetCard(i, _recSets[i]),
        ],
      ),
    );
  }

  Future<void> _recommend() async {
    final temp =
        double.tryParse(_tempController.text.trim()) ?? 20;
    // 温度给默认季节建议（用户可用 chip 改）——纯函数可解释，不做魔法。
    final suggested = WardrobeRecommender.suggestedSeason(temp);
    final season = _recSeason;
    // 筛季节 → 筛场合 → 筛干净（组合器前两步在这里，组合器只管组合）。
    final candidates = _items
        .where((it) =>
            it['status'] == WardrobeDatabase.statusClean &&
            ((it['season'] as String) == season ||
                (it['season'] as String) == 'all') &&
            (it['occasion'] as String) == _recOccasion)
        .toList();
    final sets = WardrobeRecommender.recommend(
      candidates,
      includeInner: _includeInner,
      includeAccessories: _includeAccessories,
    );
    if (!mounted) return;
    setState(() {
      if (season != suggested && _recSeason != suggested) {
        // 用户自己选了季节，尊重用户；只在初次点推荐时提示。
      }
      _recSets = sets;
      _recLoaded = true;
    });
  }

  /// 缩略图共用渲染器（V4.4.9）：有照片显示 Image.file，没照片 Icon 占位
  /// 兜底（PM 口径「不是纯文字」）。搭配表单选物品列表也用它（+48 第二条：
  /// PM 反馈「搭配选物品只显示名称没有图片」）。
  Widget _thumb(Map<String, Object?> it, {double size = 44}) {
    final photo = _photoFile(it['photo_path'] as String?);
    final hasPhoto = photo != null && photo.existsSync();
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: hasPhoto
          ? Image.file(photo, width: size, height: size,
              fit: BoxFit.cover,
              key: Key('wardrobe_photo_img_${it['id']}'))
          : Container(
              width: size,
              height: size,
              color: Colors.grey.withAlpha(40),
              child: Icon(Icons.checkroom,
                  size: size * 0.5, color: Colors.grey),
            ),
    );
  }

  /// 位置中文标签（一级柜 → 二级层/格，沿 parent_id 拼路径）。
  /// V4.5.4（+53）：推荐/搭配里的每件物品都带「收在哪里」，
  /// 不再让用户看完推荐还得回物品页翻位置。
  String? _pieceLocationLabel(Map<String, Object?> piece) {
    final id = (piece['location_id'] as num?)?.toInt();
    if (id == null) return null;
    final byId = <int, Map<String, Object?>>{
      for (final l in _locations) l['id'] as int: l,
    };
    final names = <String>[];
    var cur = byId[id];
    var depth = 0;
    while (cur != null && depth < 4) {
      names.insert(0, '${cur['name']}');
      final parent = (cur['parent_id'] as num?)?.toInt();
      if (parent == null) break;
      cur = byId[parent];
      depth++;
    }
    return names.isEmpty ? null : names.join(' · ');
  }

  /// 单件物品行（+43 返工①）：照片缩略图 + 名称/品类——渲染统一走 [_thumb]。
  /// +53：补一行「收在：<位置>」，推荐和搭配选物品共用同一渲染器。
  Widget _pieceRow(Map<String, Object?> piece, {double size = 40}) {
    final location = _pieceLocationLabel(piece);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          _thumb(piece, size: size),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${piece['name']}'
                  '（${WardrobeCatalog.displayLabel(piece['category'] as String)}）',
                  style: const TextStyle(fontSize: 13),
                ),
                if (location != null)
                  Text(
                    '收在：$location',
                    key: const Key('wardrobe_piece_location'),
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _recSetCard(int index, List<Map<String, Object?>> set) {
    return Card(
      key: Key('wardrobe_rec_set_$index'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text('第 ${index + 1} 套',
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 14)),
                FilledButton.tonal(
                  key: Key('wardrobe_rec_wear_$index'),
                  onPressed: () => _wearOutfit(-1, set),
                  child: const Text('今天穿这套', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            // 每件物品带照片（+43 返工①：photo_path 已随推荐数据带出）。
            for (final p in set) _pieceRow(p),
            // +50 补充口径：缺项不砍套——照常推荐主体，提示缺什么。
            if (WardrobeRecommender.missingHint(set) != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('⚠ ${WardrobeRecommender.missingHint(set)}',
                    key: const Key('wardrobe_rec_missing_hint'),
                    style: const TextStyle(fontSize: 12, color: Colors.orange)),
              ),
          ],
        ),
      ),
    );
  }

  // ---------- 页面骨架 ----------

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        key: const Key('wardrobe_page'),
        backgroundColor: Colors.transparent,
        floatingActionButton: FloatingActionButton(
          key: const Key('wardrobe_add_button'),
          heroTag: 'wardrobe_add',
          onPressed: () => _showItemForm(),
          child: const Icon(Icons.add),
        ),
        body: Column(
          children: <Widget>[
            if (_showSeasonHint && _seasonHint != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                child: Text(_seasonHint!,
                    key: const Key('wardrobe_season_hint'),
                    style: const TextStyle(fontSize: 12, color: Colors.teal)),
              ),
            TabBar(
              tabs: const <Tab>[
                Tab(text: '物品'),
                Tab(text: '位置'),
                Tab(text: '搭配'),
                Tab(text: '穿搭推荐'),
              ],
              onTap: (_) {},
            ),
            Expanded(
              child: TabBarView(
                children: <Widget>[
                  _buildItemsTab(),
                  _buildLocationsTab(),
                  _buildOutfitsTab(),
                  _buildRecommendTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

