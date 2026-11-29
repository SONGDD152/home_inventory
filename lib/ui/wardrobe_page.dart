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

  // 物品签筛选（内存过滤；品类按**大类**筛：衣服=四细类 anyOf）。
  String _filterGroup = 'all';
  String _filterSeason = 'all_seasons';
  String _filterOccasion = 'all_occasions';
  String _filterStatus = 'all_status';

  // 推荐签输入。
  final TextEditingController _tempController = TextEditingController(text: '20');
  bool _rainy = false;
  String _recSeason = 'autumn';
  String _recOccasion = 'daily';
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

  /// 大类 → 细类集合（衣服 = 上装/下装/外套/连衣裙）。
  List<String> _categoriesOfGroup(String group) {
    switch (group) {
      case WardrobeCatalog.groupClothes:
        return const <String>['top', 'bottom', 'outer', 'dress'];
      case WardrobeCatalog.groupShoes:
        return const <String>['shoes'];
      case WardrobeCatalog.groupBag:
        return const <String>['bag'];
      case WardrobeCatalog.groupAccessory:
        return const <String>['accessory'];
      default:
        return WardrobeDatabase.categories;
    }
  }

  List<Map<String, Object?>> get _filteredItems {
    final cats = _filterGroup == 'all'
        ? WardrobeDatabase.categories
        : _categoriesOfGroup(_filterGroup);
    return _items.where((it) {
      if (!cats.contains(it['category'])) return false;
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
        _buildSeasonCard(nowMs),
        _buildFilterBar(),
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
              chip(WardrobeCatalog.groupClothes, '衣服'),
              chip(WardrobeCatalog.groupShoes, '鞋'),
              chip(WardrobeCatalog.groupBag, '包'),
              chip(WardrobeCatalog.groupAccessory, '配饰'),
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
                  width: 48, height: 48, fit: BoxFit.cover),
            );
          }
          return const Icon(Icons.checkroom, color: Colors.grey);
        }),
        onLongPress: () => _confirmDeleteItem(it),
        title: Text(
          '${it['name']}',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '${WardrobeCatalog.categoryLabels[category] ?? category}'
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
                  '${_statusMark(status, WardrobeDatabase.statusCare)} ${WardrobeCatalog.careLabelOfGroup[WardrobeCatalog.groupOfCategory[category]] ?? '待处理'}'),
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

  // ---------- 添加/编辑表单 ----------

  Future<void> _showItemForm([Map<String, Object?>? existing]) async {
    final nameC = TextEditingController(text: existing?['name'] as String? ?? '');
    final colorC = TextEditingController(text: existing?['color'] as String? ?? '');
    final styleC = TextEditingController(text: existing?['style'] as String? ?? '');
    String category = existing?['category'] as String? ?? 'top';
    String season = existing?['season'] as String? ?? 'all';
    String occasion = existing?['occasion'] as String? ?? 'daily';
    int? locationId = (existing?['location_id'] as num?)?.toInt();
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
                // 品类（细类直选：上装/下装/外套/连衣裙/鞋/包/配饰）。
                Wrap(
                  key: const Key('wardrobe_category_chips'),
                  spacing: 6,
                  children: <Widget>[
                    for (final c in WardrobeDatabase.categories)
                      ChoiceChip(
                        label: Text(
                            WardrobeCatalog.categoryLabels[c] ?? c,
                            style: const TextStyle(fontSize: 12)),
                        selected: category == c,
                        onSelected: (_) => setSheetState(() => category = c),
                      ),
                  ],
                ),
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
                // 独立位置树（柜/层/格 平铺下拉；与仓储位置完全隔离）。
                DropdownButtonFormField<int?>(
                  initialValue: locationId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '收在哪里（衣柜/鞋柜/包柜）'),
                  items: <DropdownMenuItem<int?>>[
                    const DropdownMenuItem<int?>(
                        value: null, child: Text('不指定')),
                    for (final l in _locations)
                      DropdownMenuItem<int?>(
                        value: l['id'] as int,
                        child: Text(_locationPathLabel(l)),
                      ),
                  ],
                  onChanged: (v) => setSheetState(() => locationId = v),
                ),
                TextButton.icon(
                  key: const Key('wardrobe_location_add'),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('新建位置（柜/层/格）'),
                  onPressed: () => _addLocation(sheetContext, setSheetState,
                      (id) => setSheetState(() => locationId = id)),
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
                          if (existing == null) {
                            await widget.store.addItem(
                              name: nameC.text,
                              category: category,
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
                              category: category,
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

  String _locationPathLabel(Map<String, Object?> loc) {
    // 拼「柜/层/格」路径（parent_id 链向上找，最多三层）。
    final byId = <int, Map<String, Object?>>{
      for (final l in _locations) l['id'] as int: l,
    };
    final parts = <String>[loc['name'] as String];
    var parent = (loc['parent_id'] as num?)?.toInt();
    var depth = 0;
    while (parent != null && depth < 3) {
      final p = byId[parent];
      if (p == null) break;
      parts.insert(0, p['name'] as String);
      parent = (p['parent_id'] as num?)?.toInt();
      depth++;
    }
    return parts.join(' / ');
  }

  Future<void> _addLocation(
    BuildContext sheetContext,
    StateSetter setSheetState,
    ValueChanged<int> onCreated,
  ) async {
    final nameC = TextEditingController();
    int? parentId;
    final created = await showDialog<int>(
      context: sheetContext,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('新建位置'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                key: const Key('wardrobe_location_name'),
                controller: nameC,
                decoration: const InputDecoration(labelText: '名称（如 主卧衣柜）'),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<int?>(
                initialValue: parentId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '挂在哪层（柜→层→格）'),
                items: <DropdownMenuItem<int?>>[
                  const DropdownMenuItem<int?>(
                      value: null, child: Text('顶级（柜）')),
                  for (final l in _locations)
                    DropdownMenuItem<int?>(
                      value: l['id'] as int,
                      child: Text(_locationPathLabel(l)),
                    ),
                ],
                onChanged: (v) => setDialogState(() => parentId = v),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('取消')),
            FilledButton(
              key: const Key('wardrobe_location_save'),
              onPressed: () async {
                try {
                  final id = await widget.store
                      .addLocation(nameC.text, parentId: parentId);
                  if (dialogContext.mounted) Navigator.pop(dialogContext, id);
                } on ArgumentError catch (e) {
                  if (dialogContext.mounted) {
                    ScaffoldMessenger.of(dialogContext)
                        .showSnackBar(SnackBar(content: Text('${e.message}')));
                  }
                }
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (created != null) {
      onCreated(created);
      setSheetState(() {});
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
        final names = pieces
            .map((p) =>
                '${p['name']}(${WardrobeCatalog.categoryLabels[p['category']] ?? ''})')
            .join(' + ');
        return Card(
          key: Key('wardrobe_outfit_card_$id'),
          margin: const EdgeInsets.symmetric(vertical: 4),
          child: ListTile(
            onLongPress: () async {
              await widget.store.deleteOutfit(id);
              await _reload();
            },
            title: Text('${outfit['name']}',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              names.isEmpty ? '明细加载中…' : names,
              style: const TextStyle(fontSize: 12),
            ),
            trailing: FilledButton.tonal(
              key: Key('wardrobe_outfit_wear_$id'),
              onPressed: pieces.isEmpty ? null : () => _wearOutfit(id, pieces),
              child: const Text('今天穿这套', style: TextStyle(fontSize: 12)),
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
                          value: selected.contains(it['id']),
                          title: Text('${it['name']}'
                              '（${WardrobeCatalog.categoryLabels[it['category']] ?? ''}）'),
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
            const Text('当前条件下凑不出一套干净穿搭（缺主体件或全在洗）。',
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
    final sets = WardrobeRecommender.recommend(candidates);
    if (!mounted) return;
    setState(() {
      if (season != suggested && _recSeason != suggested) {
        // 用户自己选了季节，尊重用户；只在初次点推荐时提示。
      }
      _recSets = sets;
      _recLoaded = true;
    });
  }

  Widget _recSetCard(int index, List<Map<String, Object?>> set) {
    final names = set
        .map((p) =>
            '${p['name']}(${WardrobeCatalog.categoryLabels[p['category']] ?? ''})')
        .join(' + ');
    return Card(
      key: Key('wardrobe_rec_set_$index'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        title: Text('第 ${index + 1} 套',
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(names, style: const TextStyle(fontSize: 12)),
        trailing: FilledButton.tonal(
          key: Key('wardrobe_rec_wear_$index'),
          onPressed: () => _wearOutfit(-1, set),
          child: const Text('今天穿这套', style: TextStyle(fontSize: 12)),
        ),
      ),
    );
  }

  // ---------- 页面骨架 ----------

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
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
                Tab(text: '搭配'),
                Tab(text: '穿搭推荐'),
              ],
              onTap: (_) {},
            ),
            Expanded(
              child: TabBarView(
                children: <Widget>[
                  _buildItemsTab(),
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

