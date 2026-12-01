// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../data/domain.dart';
import '../data/excel_exporter.dart';
import '../data/inventory_repository.dart';
import '../data/item.dart';
import '../data/storage_extension_database.dart';
import '../domain/storage_catalog.dart';
import 'loan_list_page.dart';
import 'trash_page.dart';

/// V4.5.4（+53）仓储改造：生活区/工作区同构的四个顶页签。
///
/// 查询 / 物品 / 位置 / 记账明细。全局 ☰ 抽屉里的仓储业务项已撤，
/// 这里的四个页签就是仓储的全部入口；备份仍在概览，不入仓储。
class StorageHubPage extends StatefulWidget {
  const StorageHubPage({
    super.key,
    required this.repository,
    required this.extensionStore,
    required this.queryTab,
    required this.domain,
    this.initialTab = 0,
    this.queryResult,
    this.queryLoans = const <Loan>[],
    this.queryQty,
    this.onTabChanged,
    this.onCalibrate,
  });

  final InventoryRepository repository;
  final StorageExtensionDatabase? extensionStore;
  final InventoryDomain domain;

  /// 原「说一句」查询区（语音/文本同入口）——原样嵌入查询页首屏。
  final Widget queryTab;

  final int initialTab;
  final ItemWithLocations? queryResult;
  final List<Loan> queryLoans;
  final QuantityInfo? queryQty;
  final ValueChanged<int>? onTabChanged;

  /// 「校准数量」从抽屉挪进物品页底部（业务入口不丢）。
  final VoidCallback? onCalibrate;

  @override
  State<StorageHubPage> createState() => _StorageHubPageState();
}

class _StorageHubPageState extends State<StorageHubPage>
    with SingleTickerProviderStateMixin {
  late final TabController _controller =
      TabController(length: 4, vsync: this, initialIndex: widget.initialTab);

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      if (!_controller.indexIsChanging) {
        widget.onTabChanged?.call(_controller.index);
      }
    });
  }

  @override
  void didUpdateWidget(covariant StorageHubPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab &&
        widget.initialTab != _controller.index) {
      _controller.animateTo(widget.initialTab);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        TabBar(
          key: const Key('storage_tabs'),
          controller: _controller,
          labelStyle: const TextStyle(fontSize: 13),
          unselectedLabelStyle: const TextStyle(fontSize: 13),
          tabs: const <Widget>[
            Tab(key: Key('storage_tab_query'), text: '查询'),
            Tab(key: Key('storage_tab_items'), text: '物品'),
            Tab(key: Key('storage_tab_locations'), text: '位置'),
            Tab(key: Key('storage_tab_ledger'), text: '记账明细'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _controller,
            children: <Widget>[
              _QueryTab(
                queryTab: widget.queryTab,
                result: widget.queryResult,
                loans: widget.queryLoans,
                qty: widget.queryQty,
                repository: widget.repository,
                extensionStore: widget.extensionStore,
              ),
              _ItemsTab(
                repository: widget.repository,
                extensionStore: widget.extensionStore,
                domain: widget.domain,
                onCalibrate: widget.onCalibrate,
              ),
              _LocationsTab(
                repository: widget.repository,
                extensionStore: widget.extensionStore,
              ),
              _LedgerTab(
                repository: widget.repository,
                extensionStore: widget.extensionStore,
                domain: widget.domain,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ==================== 查询页 ====================

class _QueryTab extends StatelessWidget {
  const _QueryTab({
    required this.queryTab,
    required this.result,
    required this.loans,
    required this.qty,
    required this.repository,
    required this.extensionStore,
  });

  final Widget queryTab;
  final ItemWithLocations? result;
  final List<Loan> loans;
  final QuantityInfo? qty;
  final InventoryRepository repository;
  final StorageExtensionDatabase? extensionStore;

  @override
  Widget build(BuildContext context) {
    // 原语音区自带 SingleChildScrollView，给它有界高度（Expanded）——
    // 否则外层再套一层滚动视图会把「确定」按钮顶出首屏（旧测试/真机都点不到）。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(child: queryTab),
        if (result != null)
          SizedBox(
            height: 132,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: _ResultCard(
                item: result!,
                loans: loans,
                qty: qty,
                repository: repository,
                extensionStore: extensionStore,
              ),
            ),
          ),
      ],
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.item,
    required this.loans,
    required this.qty,
    required this.repository,
    required this.extensionStore,
  });

  final ItemWithLocations item;
  final List<Loan> loans;
  final QuantityInfo? qty;
  final InventoryRepository repository;
  final StorageExtensionDatabase? extensionStore;

  @override
  Widget build(BuildContext context) {
    final place = item.locations.isEmpty
        ? '还没记位置'
        : item.locations.map((l) => l.name).join('、');
    final status = _deriveStatus(item, loans, qty, null, false);
    return Card(
      key: Key('storage_query_result_${item.item.id}'),
      child: ListTile(
        leading: _PhotoThumb(itemId: item.item.id!, store: extensionStore, size: 48),
        title: Text(item.item.name,
            key: Key('storage_query_name_${item.item.id}')),
        subtitle: Text('收在：$place',
            key: Key('storage_query_place_${item.item.id}')),
        trailing: _StatusPill(status),
        onTap: () async {
          // 查询页只负责定位：先弹位置卡片（路径+备注），
          // 用户再决定要不要跳物品档案详情，绝不在这里编辑/记账。
          final openDetail = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              key: const Key('storage_query_location_card'),
              title: Text(item.item.name),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('收在：$place',
                      style: const TextStyle(fontSize: 18),
                      key: const Key('storage_query_location_path')),
                  const SizedBox(height: 8),
                  for (final location in item.locations)
                    Text('备注：${location.remark ?? '无'}',
                        key: Key('storage_query_location_remark_${location.id}')),
                ],
              ),
              actions: <Widget>[
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('关闭')),
                FilledButton(
                    key: const Key('storage_query_open_detail'),
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('看物品档案')),
              ],
            ),
          );
          if (openDetail == true && context.mounted) {
            await showItemDetail(
              context,
              item: item,
              repository: repository,
              extensionStore: extensionStore,
            );
          }
        },
      ),
    );
  }
}

// ==================== 物品页 ====================

class _ItemsTab extends StatefulWidget {
  const _ItemsTab({
    required this.repository,
    required this.extensionStore,
    required this.domain,
    this.onCalibrate,
  });

  final InventoryRepository repository;
  final StorageExtensionDatabase? extensionStore;
  final InventoryDomain domain;
  final VoidCallback? onCalibrate;

  @override
  State<_ItemsTab> createState() => _ItemsTabState();
}

class _ItemsTabState extends State<_ItemsTab> {
  List<ItemWithLocations> _items = const <ItemWithLocations>[];
  List<ItemWithLocations> _deleted = const <ItemWithLocations>[];
  List<Loan> _loans = const <Loan>[];
  List<Map<String, Object?>> _meta = const <Map<String, Object?>>[];
  String _filter = '全部';
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final rows = await widget.repository.getAllItemsWithLocations();
    final deleted = await widget.repository.getDeletedItems();
    final loans = await widget.repository.getAllLoans();
    final meta = await widget.extensionStore?.allMeta() ?? const <Map<String, Object?>>[];
    if (!mounted) return;
    setState(() {
      _items = rows;
      _deleted = deleted;
      _loans = loans;
      _meta = meta;
      _loaded = true;
    });
  }

  String _statusOf(ItemWithLocations item) {
    final id = item.item.id;
    if (id == null) return StorageStatus.inStock;
    for (final row in _meta) {
      if ((row['item_id'] as num?)?.toInt() == id) {
        final override = row['status'] as String?;
        if (override != null && override.isNotEmpty) return override;
      }
    }
    return _deriveStatus(item, _loans, null, null, false);
  }

  String _metaText(int id, String key) {
    for (final row in _meta) {
      if ((row['item_id'] as num?)?.toInt() == id) {
        return (row[key] as String?) ?? '';
      }
    }
    return '';
  }

  List<ItemWithLocations> get _visible {
    if (_filter == '全部') return _items;
    return _items.where((item) => _statusOf(item) == _filter).toList();
  }

  Future<void> _delete(ItemWithLocations item) async {
    final id = item.item.id;
    if (id == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('storage_delete_confirm'),
        title: const Text('确定删除？'),
        content: Text('「${item.item.name}」会进回收站，流水保留，可恢复。'),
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
    await widget.repository.deleteItem(id);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Center(key: Key('storage_items_loading'), child: CircularProgressIndicator());
    }
    return Column(
      children: <Widget>[
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: <Widget>[
              for (final status in <String>[
                '全部', ...StorageStatus.values,
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    key: Key('storage_filter_$status'),
                    label: Text(status == '全部'
                        ? '全部 · 分类不限 · 位置不限'
                        : StorageStatus.label(status)),
                    selected: _filter == status,
                    onSelected: (_) => setState(() => _filter = status),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _reload,
            child: ListView.builder(
              key: const Key('storage_items_list'),
              padding: const EdgeInsets.all(12),
              itemCount: _visible.length + 1,
              itemBuilder: (context, index) {
                if (index == _visible.length) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                      children: <Widget>[
                        OutlinedButton.icon(
                          key: const Key('storage_open_trash'),
                          icon: const Icon(Icons.restore_from_trash_outlined),
                          label: Text('回收站（${_deleted.length}）· 恢复 / 彻底删 / 全部清空'),
                          onPressed: () async {
                            await Navigator.of(context).push(MaterialPageRoute<void>(
                              builder: (_) =>
                                  TrashPage(repository: widget.repository),
                            ));
                            await _reload();
                          },
                        ),
                        // 借出管理从抽屉挪进物品页底部（业务入口不丢）。
                        OutlinedButton.icon(
                          key: const Key('storage_open_loans'),
                          icon: const Icon(Icons.swap_horiz),
                          label: const Text('借出管理'),
                          onPressed: () async {
                            await Navigator.of(context).push(MaterialPageRoute<void>(
                              builder: (_) =>
                                  LoanListPage(repository: widget.repository),
                            ));
                            await _reload();
                          },
                        ),
                        if (widget.onCalibrate != null)
                          OutlinedButton.icon(
                            key: const Key('storage_open_calibration'),
                            icon: const Icon(Icons.tune),
                            label: const Text('校准数量'),
                            onPressed: widget.onCalibrate,
                          ),
                      ],
                    ),
                  );
                }
                final item = _visible[index];
                return Dismissible(
                  key: Key('storage_item_dismiss_${item.item.id}'),
                  direction: DismissDirection.endToStart,
                  confirmDismiss: (_) async => false,
                  onDismissed: (_) => _delete(item),
                  background: Container(
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 20),
                    color: Colors.red.shade300,
                    child: const Icon(Icons.delete_outline, color: Colors.white),
                  ),
                  child: _ItemCard(
                    item: item,
                    status: _statusOf(item),
                    category: _metaText(item.item.id ?? -1, 'category'),
                    spec: _metaText(item.item.id ?? -1, 'spec'),
                    store: widget.extensionStore,
                    onTap: () => showItemDetail(
                      context,
                      item: item,
                      repository: widget.repository,
                      extensionStore: widget.extensionStore,
                      currentStatus: _statusOf(item),
                      onChanged: _reload,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _ItemCard extends StatelessWidget {
  const _ItemCard({
    required this.item,
    required this.status,
    required this.category,
    required this.spec,
    required this.store,
    required this.onTap,
  });

  final ItemWithLocations item;
  final String status;
  final String category;
  final String spec;
  final StorageExtensionDatabase? store;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final place = item.locations.isEmpty
        ? '位置不限'
        : item.locations.map((l) => l.name).join('、');
    final days = DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(item.item.createdAt))
        .inDays;
    final attrs = <String>[
      if (category.isNotEmpty) category,
      place,
      if (spec.isNotEmpty) spec,
      '已记 $days 天',
    ];
    return Card(
      key: Key('storage_item_card_${item.item.id}'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        onTap: onTap,
        leading: _PhotoThumb(itemId: item.item.id, store: store, size: 56),
        title: Text(item.item.name,
            key: Key('storage_item_name_${item.item.id}')),
        subtitle: Text(attrs.join(' · '),
            key: Key('storage_item_attrs_${item.item.id}')),
        trailing: _StatusPill(status),
      ),
    );
  }
}

/// 状态胶囊：在库绿 / 借出·待修·待处理橙 / 已处理灰。
class _StatusPill extends StatelessWidget {
  const _StatusPill(this.status);

  final String status;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      StorageStatus.inStock => Colors.green,
      StorageStatus.processed => Colors.grey,
      _ => Colors.orange,
    };
    return Container(
      key: Key('storage_status_$status'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color),
      ),
      child: Text(StorageStatus.label(status),
          style: TextStyle(color: color, fontSize: 11)),
    );
  }
}

class _PhotoThumb extends StatelessWidget {
  const _PhotoThumb({required this.itemId, required this.store, this.size = 48});

  final int? itemId;
  final StorageExtensionDatabase? store;
  final double size;

  @override
  Widget build(BuildContext context) {
    final store = this.store;
    return FutureBuilder<Map<String, Object?>?>(
      future: itemId == null || store == null
          ? Future.value(null)
          : store.metaOf(itemId!),
      builder: (context, snap) {
        final relative = snap.data?['photo_path'] as String?;
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: Colors.grey.shade200,
            borderRadius: BorderRadius.circular(8),
          ),
          clipBehavior: Clip.antiAlias,
          child: FutureBuilder<String?>(
            future: relative == null || relative.isEmpty
                ? Future.value(null)
                : getApplicationDocumentsDirectory().then((docs) {
                    final file =
                        File('${docs.path}/storage_photos/$relative');
                    return file.existsSync() ? file.path : null;
                  }),
            builder: (context, pathSnap) {
              final path = pathSnap.data;
              if (path == null) {
                return Icon(Icons.inventory_2_outlined,
                    size: size * 0.6, color: Colors.grey);
              }
              return Image.file(File(path), fit: BoxFit.cover);
            },
          ),
        );
      },
    );
  }
}

/// 老数据映射（PM 拍板）：未还借出→借出，软删/废弃→已处理，其余→在库。
String _deriveStatus(
  ItemWithLocations item,
  List<Loan> loans,
  QuantityInfo? qty,
  Map<String, Object?>? meta,
  bool deleted,
) {
  final override = meta?['status'] as String?;
  if (override != null && override.isNotEmpty) return override;
  if (deleted) return StorageStatus.processed;
  final name = item.item.name;
  if (loans.any((l) => l.itemName == name && !l.isReturned)) {
    return StorageStatus.lent;
  }
  return StorageStatus.inStock;
}

// ==================== 物品详情 ====================

Future<void> showItemDetail(
  BuildContext context, {
  required ItemWithLocations item,
  required InventoryRepository repository,
  required StorageExtensionDatabase? extensionStore,
  String? currentStatus,
  Future<void> Function()? onChanged,
}) async {
  final id = item.item.id;
  if (id == null) return;
  final meta = await extensionStore?.metaOf(id) ?? <String, Object?>{};
  final loans = await repository.getActiveLoansForItem(item.item.name);
  final ledger = await extensionStore?.allLedger(itemId: id) ??
      const <Map<String, Object?>>[];
  final nodes = await extensionStore?.allNodes() ??
      const <Map<String, Object?>>[];
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) => _ItemDetailDialog(
      item: item,
      repository: repository,
      extensionStore: extensionStore,
      meta: meta,
      loans: loans,
      ledger: ledger,
      nodes: nodes,
      status: currentStatus ??
          (meta['status'] as String? ??
              (loans.isNotEmpty ? StorageStatus.lent : StorageStatus.inStock)),
      onChanged: onChanged,
    ),
  );
}

class _ItemDetailDialog extends StatefulWidget {
  const _ItemDetailDialog({
    required this.item,
    required this.repository,
    required this.extensionStore,
    required this.meta,
    required this.loans,
    required this.ledger,
    required this.nodes,
    required this.status,
    this.onChanged,
  });

  final ItemWithLocations item;
  final InventoryRepository repository;
  final StorageExtensionDatabase? extensionStore;
  final Map<String, Object?> meta;
  final List<Loan> loans;
  final List<Map<String, Object?>> ledger;
  final List<Map<String, Object?>> nodes;
  final String status;
  final Future<void> Function()? onChanged;

  @override
  State<_ItemDetailDialog> createState() => _ItemDetailDialogState();
}

class _ItemDetailDialogState extends State<_ItemDetailDialog> {
  late String _status = widget.status;
  late final TextEditingController _remark =
      TextEditingController(text: widget.meta['remark'] as String? ?? '');
  late final TextEditingController _category =
      TextEditingController(text: widget.meta['category'] as String? ?? '');
  late final TextEditingController _spec =
      TextEditingController(text: widget.meta['spec'] as String? ?? '');
  String? _photoName;

  @override
  void initState() {
    super.initState();
    _photoName = widget.meta['photo_path'] as String?;
  }

  @override
  void dispose() {
    _remark.dispose();
    _category.dispose();
    _spec.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    if (widget.extensionStore == null) return;
    try {
      final x = await ImagePicker().pickImage(
          source: ImageSource.gallery, maxWidth: 1200, imageQuality: 80);
      if (x == null) return;
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/storage_photos');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final name = 's_${DateTime.now().millisecondsSinceEpoch}.jpg';
      await File(x.path).copy('${dir.path}/$name');
      setState(() => _photoName = name);
    } catch (_) {
      // 用户取消/系统无相册 → 静默返回，不打断录入。
    }
  }

  Future<void> _save() async {
    final id = widget.item.item.id!;
    final previous = widget.status;
    await widget.extensionStore?.upsertMeta(
      id,
      status: _status,
      category: _category.text.trim(),
      spec: _spec.text.trim(),
      photoPath: _photoName ?? '',
      remark: _remark.text.trim(),
      rawText: widget.meta['raw_text'] as String?,
    );
    if (previous != _status) {
      await widget.extensionStore?.appendLedger(
        action: StorageAction.statusChanged,
        itemId: id,
        itemName: widget.item.item.name,
        beforeValue: StorageStatus.label(previous),
        afterValue: StorageStatus.label(_status),
      );
    }
    await widget.extensionStore?.appendLedger(
      action: StorageAction.noteEdited,
      itemId: id,
      itemName: widget.item.item.name,
      afterValue: _remark.text.trim(),
    );
    await widget.onChanged?.call();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final place = widget.item.locations.isEmpty
        ? '未记位置'
        : widget.item.locations
            .map((l) => extensionNodeLabel(l.name, widget.nodes))
            .join('、');
    return AlertDialog(
      key: const Key('storage_item_detail'),
      title: Text(widget.item.item.name),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              GestureDetector(
                onTap: _pickPhoto,
                child: Container(
                  key: const Key('storage_detail_photo'),
                  height: 140,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade200,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: _photoName == null
                      ? const Icon(Icons.add_a_photo_outlined, size: 40)
                      : FutureBuilder<String?>(
                          future: getApplicationDocumentsDirectory().then((d) {
                            final f = File('${d.path}/storage_photos/$_photoName');
                            return f.existsSync() ? f.path : null;
                          }),
                          builder: (context, snap) => snap.data == null
                              ? const Icon(Icons.add_a_photo_outlined, size: 40)
                              : Image.file(File(snap.data!),
                                  fit: BoxFit.cover, height: 140),
                        ),
                ),
              ),
              const SizedBox(height: 8),
              Text('收在：$place',
                  key: const Key('storage_detail_location')),
              if (widget.loans.isNotEmpty)
                Text('借给：${widget.loans.map((l) => l.borrowerName).join('、')}',
                    key: const Key('storage_detail_borrower')),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                key: const Key('storage_detail_status'),
                initialValue: _status,
                decoration: const InputDecoration(
                    labelText: '状态', border: OutlineInputBorder()),
                items: <DropdownMenuItem<String>>[
                  for (final s in StorageStatus.values)
                    DropdownMenuItem(value: s, child: Text(StorageStatus.label(s))),
                ],
                onChanged: (v) => setState(() => _status = v ?? _status),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('storage_detail_category'),
                controller: _category,
                decoration: const InputDecoration(
                    labelText: '分类', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('storage_detail_spec'),
                controller: _spec,
                decoration: const InputDecoration(
                    labelText: '规格', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('storage_detail_remark'),
                controller: _remark,
                decoration: const InputDecoration(
                    labelText: '备注', border: OutlineInputBorder()),
              ),
              if ((widget.meta['raw_text'] as String?)?.isNotEmpty ?? false) ...<Widget>[
                const SizedBox(height: 8),
                Text('语音原文：${widget.meta['raw_text']}',
                    key: const Key('storage_detail_raw')),
              ],
              const SizedBox(height: 12),
              const Text('本品流水',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              for (final row in widget.ledger.take(20))
                ListTile(
                  dense: true,
                  key: Key('storage_detail_ledger_${row['id']}'),
                  title: Text(
                      '${storageMinuteStamp((row['at_ms'] as num).toInt())} '
                      '${row['action']} ${row['after_value'] ?? ''}'),
                  subtitle: (row['raw_text'] as String?)?.isNotEmpty ?? false
                      ? Text('原文：${row['raw_text']}')
                      : null,
                ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
            key: const Key('storage_detail_save'),
            onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}

String extensionNodeLabel(String legacyName, List<Map<String, Object?>> nodes) {
  final match = nodes.where((n) => n['name'] == legacyName).firstOrNull;
  if (match == null) return legacyName;
  final parentId = (match['parent_id'] as num?)?.toInt();
  if (parentId == null) return legacyName;
  final parent = nodes.where((n) => (n['id'] as int) == parentId).firstOrNull;
  return parent == null
      ? legacyName
      : storageLocationName(parent['name'] as String, legacyName);
}

// ==================== 位置页 ====================

class _LocationsTab extends StatefulWidget {
  const _LocationsTab({
    required this.repository,
    required this.extensionStore,
  });

  final InventoryRepository repository;
  final StorageExtensionDatabase? extensionStore;

  @override
  State<_LocationsTab> createState() => _LocationsTabState();
}

class _LocationsTabState extends State<_LocationsTab> {
  List<Map<String, Object?>> _nodes = const <Map<String, Object?>>[];
  List<Location> _legacy = const <Location>[];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final legacy = await widget.repository.getAllLocations();
    final store = widget.extensionStore;
    if (store == null) {
      if (!mounted) return;
      setState(() => _legacy = legacy);
      return;
    }
    await store.seedLegacyLocations(legacy);
    final nodes = await store.allNodes();
    if (!mounted) return;
    setState(() {
      _legacy = legacy;
      _nodes = nodes;
    });
  }

  Future<void> _add({int? parentId}) async {
    final store = widget.extensionStore;
    final nameC = TextEditingController();
    final remarkC = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('storage_location_form'),
        title: Text(parentId == null ? '新增一级位置' : '新增二级位置'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
                key: const Key('storage_location_name'),
                controller: nameC,
                decoration: const InputDecoration(labelText: '位置名')),
            TextField(
                controller: remarkC,
                decoration: const InputDecoration(labelText: '备注（选填）')),
          ],
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              key: const Key('storage_location_save'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('保存')),
        ],
      ),
    );
    if (ok != true) return;
    if (nameC.text.trim().isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            key: Key('storage_location_name_error'),
            content: Text('位置名称不能为空。'),
          ),
        );
      }
      return;
    }
    // 主库仍记一行（旧语音「放阳台」写主库同一行）：一级新建主库位置，
    // 二级沿用父级 legacy_id，树层级只在扩展库表达。
    final parent = parentId == null
        ? null
        : _nodes.where((n) => (n['id'] as int) == parentId).firstOrNull;
    final legacyId = parent?['legacy_id'] as int? ??
        (parentId == null
            ? await widget.repository.addLocation(nameC.text.trim(),
                remark: remarkC.text.trim())
            : null);
    // 扩展库未注入（单测/降级）时仍可写主库位置，只是不建树节点。
    await store?.addNode(
      parentId: parentId,
      name: nameC.text.trim(),
      remark: remarkC.text.trim(),
      legacyId: legacyId,
    );
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final roots = _nodes.where((n) => (n['parent_id'] as num?) == null).toList();
    return RefreshIndicator(
      key: const Key('storage_locations_list'),
      onRefresh: _reload,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: <Widget>[
          const Text('一级位置（点「+」只在该一级下加二级位置）',
              style: TextStyle(fontSize: 13, color: Colors.grey)),
          const SizedBox(height: 8),
          for (final root in roots) ...<Widget>[
            Card(
              key: Key('storage_location_root_${root['id']}'),
              child: ListTile(
                title: Text(root['name'] as String),
                subtitle: (root['remark'] as String?)?.isNotEmpty ?? false
                    ? Text(root['remark'] as String)
                    : null,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    IconButton(
                      key: Key('storage_location_add_child_${root['id']}'),
                      icon: const Icon(Icons.add),
                      onPressed: () => _add(parentId: root['id'] as int),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        await widget.extensionStore?.deleteNode(root['id'] as int);
                        final legacyId = (root['legacy_id'] as num?)?.toInt();
                        if (legacyId != null) {
                          await widget.repository.deleteLocation(legacyId);
                        }
                        await _reload();
                      },
                    ),
                  ],
                ),
              ),
            ),
            for (final child in _nodes.where(
                (n) => (n['parent_id'] as num?)?.toInt() == root['id']))
              Padding(
                padding: const EdgeInsets.only(left: 36),
                child: ListTile(
                  key: Key('storage_location_child_${child['id']}'),
                  title: Text(
                      '${root['name']} · ${child['name']}',
                      key: Key('storage_location_label_${child['id']}')),
                  subtitle: Text('收在这里的物品按这个路径显示'),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      await widget.extensionStore
                          ?.deleteNode(child['id'] as int);
                      await _reload();
                    },
                  ),
                ),
              ),
          ],
          FilledButton.icon(
            key: const Key('storage_location_add_root'),
            icon: const Icon(Icons.add),
            label: const Text('新增一级位置'),
            onPressed: () => _add(),
          ),
          const SizedBox(height: 12),
          const Text('主库已有位置（只读镜像，不能在这里新建）',
              style: TextStyle(fontSize: 12, color: Colors.grey)),
          for (final location in _legacy)
            ListTile(
              dense: true,
              title: Text(location.name),
              trailing: Text('id=${location.id}',
                  style: const TextStyle(fontSize: 11, color: Colors.grey)),
            ),
        ],
      ),
    );
  }
}

// ==================== 记账明细页 ====================

class _LedgerTab extends StatefulWidget {
  const _LedgerTab({
    required this.repository,
    required this.extensionStore,
    required this.domain,
  });

  final InventoryRepository repository;
  final StorageExtensionDatabase? extensionStore;
  final InventoryDomain domain;

  @override
  State<_LedgerTab> createState() => _LedgerTabState();
}

class _LedgerTabState extends State<_LedgerTab> {
  List<Map<String, Object?>> _rows = const <Map<String, Object?>>[];
  String? _action;
  String _keyword = '';
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final rows = await widget.extensionStore?.allLedger(action: _action) ??
        const <Map<String, Object?>>[];
    if (!mounted) return;
    setState(() {
      _rows = rows;
      _loaded = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Center(child: CircularProgressIndicator());
    }
    final visible = _rows.where((row) {
      if (_keyword.isEmpty) return true;
      final text = '${row['item_name'] ?? ''}${row['raw_text'] ?? ''}';
      return text.contains(_keyword);
    }).toList();
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: const Key('storage_ledger_search'),
                  decoration: const InputDecoration(
                      labelText: '按物品/原文筛选',
                      border: OutlineInputBorder(),
                      isDense: true),
                  onChanged: (v) => setState(() => _keyword = v.trim()),
                ),
              ),
              const SizedBox(width: 8),
              DropdownButton<String>(
                key: const Key('storage_ledger_action_filter'),
                value: _action,
                hint: const Text('动作'),
                items: <DropdownMenuItem<String>>[
                  const DropdownMenuItem<String>(value: null, child: Text('全部')),
                  for (final a in StorageAction.values)
                    DropdownMenuItem<String>(value: a, child: Text(a)),
                ],
                onChanged: (v) async {
                  setState(() => _action = v);
                  await _reload();
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            key: const Key('storage_ledger_list'),
            padding: const EdgeInsets.all(12),
            itemCount: visible.length,
            itemBuilder: (context, index) {
              final row = visible[index];
              final before = row['before_value'] as String? ?? '';
              final after = row['after_value'] as String? ?? '';
              return Card(
                key: Key('storage_ledger_row_${row['id']}'),
                child: ListTile(
                  title: Text(
                    '${storageMinuteStamp((row['at_ms'] as num).toInt())} · '
                    '${row['action']} · ${row['item_name'] ?? ''}',
                    key: Key('storage_ledger_title_${row['id']}'),
                  ),
                  subtitle: Text([
                    if (before.isNotEmpty) '$before → $after' else after,
                    if ((row['raw_text'] as String?)?.isNotEmpty ?? false)
                      '原文：${row['raw_text']}',
                    if ((row['note'] as String?)?.isNotEmpty ?? false)
                      '备注：${row['note']}',
                  ].join('\n')),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: OutlinedButton.icon(
            key: const Key('storage_ledger_export'),
            icon: const Icon(Icons.file_download_outlined),
            label: const Text('导出 Excel（含记账明细表）'),
            onPressed: () => _exportExcel(context),
          ),
        ),
      ],
    );
  }

  Future<void> _exportExcel(BuildContext context) async {
    final items = await widget.repository.getAllItemsWithLocations();
    final deleted = await widget.repository.getDeletedItems();
    final exporter = ExcelExporter(domain: widget.domain);
    final ledgerRows = _rows
        .map((r) => <String, Object?>{for (final e in r.entries) '${e.key}': e.value})
        .toList();
    final bytes = exporter.buildWorkbook(
      items,
      deleted,
      ledgerRows: ledgerRows,
    );
    final path = await exporter.writeExcelFile(
      items,
      deleted,
      ledgerRows: ledgerRows,
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(key: const Key('storage_ledger_export_done'), content: Text('已导出：${path.split('/').last}（${bytes.length} 字节）')),
    );
  }
}
