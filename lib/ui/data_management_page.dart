// ignore_for_file: deprecated_member_use
// Flutter 3.50 将 material.dart 标记为 deprecated，Material 组件本版本仍可用。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/backup_gateway.dart';
import '../data/domain.dart';
import '../data/excel_export_kit.dart';
import '../data/excel_exporter.dart';
import '../data/inventory_repository.dart';
import '../data/item_docx_exporter.dart';
import '../data/knowledge_database.dart';
import '../data/library_database.dart';
import '../data/photo_attachment.dart';
import '../data/bedding_database.dart';
import '../data/dining_database.dart';
import '../data/wardrobe_database.dart';
import '../domain/backup_archiver.dart';
import '../domain/full_system_backup.dart';
import 'backup_page.dart';
import 'backup_size_hint.dart';
import 'full_system_backup_panel.dart';

/// V4.2.3（+36 终审边界）：数据管理签内容——**整页纵向滚动，四区模块**。
///
/// PM 终审边界（2026-11-28 拍板）：
/// - 概览页「日程」签右侧新增「数据管理」签，为数据导入导出的**唯一集散入口**；
/// - 签内布局**整页纵向滚动**：四区模块（系统区/生活区/工作区/知识区）
///   从上到下依次排列，**不做横向切页、不做顶部 tab 切换、不弹新页**；
/// - 抽屉「数据管理」入口撤掉（不再双入口），原「数据备份与恢复」入口
///   改为跳转到本签；
/// - 物品明细页底部「导出 Excel」按钮撤掉（Excel 导出收归生活/工作区）；
/// - 系统区 = 全系统备份/恢复（**三域 JSON：生活+工作+知识**，+34 行为
///   一字不改：校验前置、长按分享、逐域分行提示、误装互拒指路）；
/// - 生活/工作区 = 分区备份/恢复 + Excel 导出 + Word 文档导出；
/// - 知识区 = 备份/恢复**通道**（+35 不建库不接 Writer，按钮置灰提示，
///   知识库功能版建库后启用）；
///   V4.3.1（+38 补丁二）：组合根注入 knowledgeStore 后按钮解锁，
///   走知识库自己的导出/恢复接口；未注入时保持置灰提示（单测形态）；
/// - 日报导出**不归本签**（日报走自己的导出按钮）。
/// - V4.4.9（+48）：知识/衣橱/床品/餐饮四区备份按钮从「分享」单通道
///   升级为生活/工作区同款双通道（点击=保存到手机 SAF / 长按=分享）。
///
/// 写边界：本视图由组合根构建并注入概览页（概览只收 Widget 不持仓储），
/// 全部写操作走各区块既有链路（BackupActions/FullSystemBackupPanel），
/// 逻辑一行没重写。
class DataManagementView extends StatefulWidget {
  const DataManagementView({
    super.key,
    required this.lifeRepository,
    this.workRepository,
    this.gateway,
    this.onRestored,
    this.fullSystem,
    this.excelExporter,
    this.wordFileWriter,
    this.knowledgeStore,
    this.wardrobeStore,
    this.beddingStore,
    this.diningStore,
    this.libraryStore,
  });

  /// 生活区仓储（生活区备份/恢复/Excel/Word 的对象）。
  final InventoryRepository lifeRepository;

  /// 工作区仓储；null = 工作区未启用（单域模式，工作区显示提示）。
  final InventoryRepository? workRepository;

  /// 备份交互网关；生产默认系统实现，测试注入假网关。
  final BackupGateway? gateway;

  /// 恢复成功后的回调（V4.1.7 铁律：恢复=清空重灌，首页必须刷新）。
  final Future<void> Function()? onRestored;

  /// V4.2.1（+34）：全系统备份服务；null = 系统区显示提示
  /// （单域注入时的行为，与旧 BackupPage 同口径）。
  final FullSystemBackup? fullSystem;

  /// Excel 导出器；生产默认按域构建，测试注入临时目录实现。
  final ExcelExporter? excelExporter;

  /// Word 落盘注入（长按分享用，与 excelExporter 同构）。
  final Future<String> Function(Uint8List bytes)? wordFileWriter;

  /// V4.3.1（+38 补丁二）：知识库实例；null = 知识区按钮保持置灰
  /// （未建库形态）。非空 = 知识备份/恢复接真库。
  final KnowledgeDatabase? knowledgeStore;

  /// V4.4.3（+42 衣橱）：衣橱库实例；null = 衣橱区按钮保持置灰。
  final WardrobeDatabase? wardrobeStore;

  /// V4.4.5（+44 衣寝返工）：床品库实例；null = 床品区按钮保持置灰。
  final BeddingDatabase? beddingStore;

  /// V4.4.5（+44 餐饮）：餐饮库实例；null = 餐饮区按钮保持置灰。
  final DiningDatabase? diningStore;

  /// V4.5.4（+53）：图书馆读写口（null = 图书馆备份区隐藏）。
  final LibraryDatabase? libraryStore;

  @override
  State<DataManagementView> createState() => _DataManagementViewState();
}

class _DataManagementViewState extends State<DataManagementView> {
  bool _busy = false;

  BackupGateway get _gateway => widget.gateway ?? SystemBackupGateway();

  // ---- 生活区 / 工作区：Excel 与 Word 导出（点击=保存，长按=分享） ----

  Future<void> _saveExcel(InventoryRepository repository,
      InventoryDomain domain) async {
    setState(() => _busy = true);
    try {
      final kit = ExcelExportKit(domain: domain, exporter: widget.excelExporter);
      final bytes = await kit.buildWorkbookBytes(repository: repository);
      final fileName = kit.fileName(DateTime.now());
      final saved = await _gateway.saveBytesToDevice(fileName, bytes);
      if (!mounted) return;
      if (saved == null) {
        setState(() => _busy = false);
        return; // 用户取消：静默。
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已保存：$fileName')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法保存，请改用分享（长按导出按钮）')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  Future<void> _shareExcel(InventoryRepository repository,
      InventoryDomain domain) async {
    setState(() => _busy = true);
    try {
      final kit = ExcelExportKit(domain: domain, exporter: widget.excelExporter);
      final path = await kit.writeWorkbookFile(repository: repository);
      await _gateway.shareFile(path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Excel 已生成：${path.split('/').last}')),
      );
    } on Exception catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出失败：$e')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  Future<void> _saveWord(
      InventoryRepository repository, InventoryDomain domain) async {
    setState(() => _busy = true);
    try {
      final exporter = ItemDocxExporter(domain: domain);
      final bytes = await exporter.build(repository: repository);
      final fileName = exporter.fileName(DateTime.now());
      final saved = await _gateway.saveBytesToDevice(fileName, bytes);
      if (!mounted) return;
      if (saved == null) {
        setState(() => _busy = false);
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已保存：$fileName')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法保存，请改用分享（长按导出按钮）')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  Future<void> _shareWord(
      InventoryRepository repository, InventoryDomain domain) async {
    setState(() => _busy = true);
    try {
      final exporter = ItemDocxExporter(
        domain: domain,
        fileWriter: widget.wordFileWriter,
      );
      final path = await exporter.writeDocxFile(repository: repository);
      await _gateway.shareFile(path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('文档已生成：${path.split('/').last}')),
      );
    } on Exception catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出失败：$e')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  // ---- 四库区（知识/衣橱/床品/餐饮）：备份保存到手机（V4.4.9） ----
  // PM 真机反馈（2026-11-30）：四区备份只能分享、不能导出到手机——
  // 与生活/工作区分区备份对齐：点击=保存到手机（SAF），长按=分享给好友。

  /// 四库区备份文件名（与 BackupActions._backupFileName 同款：带区名，
  /// 分库后一份备份就是一个区，文件名必须能分清是哪本账）。
  String _moduleBackupFileName(String label, DateTime now) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '小本本-$label-'
        '${now.year}${two(now.month)}${two(now.day)}_'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}.json';
  }

  /// 四库区备份保存到手机（点击备份按钮）：导出 JSON → 系统保存对话框。
  /// 用户取消（SAF 自带取消）静默；失败明确提示并指路长按分享。
  Future<void> _saveModuleBackup(
      String label, Future<Map<String, Object?>> Function() export) async {
    setState(() => _busy = true);
    try {
      final backup = await export();
      final backupJson = jsonEncode(backup);
      final bytes = Uint8List.fromList(utf8.encode(backupJson));
      final fileName = _moduleBackupFileName(label, DateTime.now());
      final saved = await _gateway.saveBytesToDevice(fileName, bytes);
      if (!mounted) return;
      if (saved == null) {
        setState(() => _busy = false);
        return; // 用户取消：静默。
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text('已保存：$fileName · ${backupSizeHint(bytes.length)}'),
        ),
      );
    } catch (_) {
      // 兜住 Error + Exception（口径同分区导出：失败必须明确提示）。
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法保存，请改用分享（长按备份按钮）')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  Future<void> _saveKnowledgeBackup() async {
    final store = widget.knowledgeStore;
    if (store == null) return;
    await _saveModuleBackup('知识', store.exportBackup);
  }

  Future<void> _saveWardrobeBackup() async {
    final store = widget.wardrobeStore;
    if (store == null) return;
    await _saveModuleBackup('衣橱', store.exportBackup);
  }

  Future<void> _saveBeddingBackup() async {
    final store = widget.beddingStore;
    if (store == null) return;
    await _saveModuleBackup('床品', store.exportBackup);
  }

  Future<void> _saveDiningBackup() async {
    final store = widget.diningStore;
    if (store == null) return;
    await _saveModuleBackup('餐饮', store.exportBackup);
  }

  // ---- V4.5.4（+53 图书馆）：独立备份/恢复区（封面随包打包由网关统一处理） ----

  Future<void> _saveLibraryBackup() async {
    final store = widget.libraryStore;
    if (store == null) return;
    await _saveModuleBackup('图书馆', store.exportBackup);
  }

  Future<void> _shareLibraryBackup() async {
    final store = widget.libraryStore;
    if (store == null) return;
    setState(() => _busy = true);
    try {
      final backup = await store.exportBackup();
      final backupJson = jsonEncode(backup);
      final path = await _gateway.writeBackupFile(backupJson);
      await _gateway.shareFile(path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('图书馆备份已生成：${path.split('/').last} · '
            '${backupSizeHint(utf8.encode(backupJson).length)}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出失败：$e')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  Future<void> _restoreLibrary() async {
    final store = widget.libraryStore;
    if (store == null) return;
    final path = await _gateway.pickBackupFile();
    if (!mounted || path == null) return;
    setState(() => _busy = true);
    try {
      final content = await _gateway.readBackupFile(path);
      final data = jsonDecode(content) as Map<String, Object?>;
      await store.restoreBackup(data);
      if (!mounted) return;
      final b = await store.exportBackup();
      final rows = <String>[
        LibraryDatabase.tableBooks,
        LibraryDatabase.tableReadings,
        LibraryDatabase.tableEntries,
      ].fold<int>(0, (a, t) => a + ((b[t] as List<Object?>?) ?? const <Object?>[]).length);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('图书馆已恢复：$rows 行')),
      );
    } on ArgumentError catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message is String ? e.message : '恢复被拒绝')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('恢复失败：$e')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  // ---- 区块构建 ----

  Widget _sectionHeader(String title, {String? note}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        if (note != null) ...<Widget>[
          const SizedBox(height: 6),
          Text(note,
              style: const TextStyle(fontSize: 13, color: Colors.grey)),
        ],
        const SizedBox(height: 8),
      ],
    );
  }

  /// 生活/工作区通用区块：分区备份/恢复（BackupPageBody 原样复用）
  /// + Excel 导出 + Word 文档导出。
  Widget _domainSection({
    required InventoryDomain domain,
    required InventoryRepository repository,
  }) {
    final tag = domain.id;
    return Container(
      key: Key('data_section_$tag'),
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // label 已含「区」字（生活区/工作区），直接用，不再拼。
          _sectionHeader(domain.label,
              note: '本区账本的备份/恢复，以及 Excel、Word 文档导出。'),
          // 分区备份主体：与旧 BackupPage 分区形态一字不差（fullSystem=null）。
          BackupPageBody(
            repository: repository,
            gateway: widget.gateway,
            domain: domain,
            onRestored: widget.onRestored,
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: GestureDetector(
                  key: Key('data_${tag}_excel_export'),
                  onLongPress:
                      _busy ? null : () => _shareExcel(repository, domain),
                  child: FilledButton.tonalIcon(
                    onPressed:
                        _busy ? null : () => _saveExcel(repository, domain),
                    icon: const Icon(Icons.table_view),
                    label: const Text('导出 Excel'),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: GestureDetector(
                  key: Key('data_${tag}_word_export'),
                  onLongPress:
                      _busy ? null : () => _shareWord(repository, domain),
                  child: FilledButton.tonalIcon(
                    onPressed:
                        _busy ? null : () => _saveWord(repository, domain),
                    icon: const Icon(Icons.description_outlined),
                    label: const Text('导出 Word'),
                  ),
                ),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              '长按导出按钮可分享给好友',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
        ],
      ),
    );
  }

  // ---- 区④：知识区（V4.3.1 补丁二：建库后解锁） ----

  /// 知识备份：导出 knowledge 库 JSON → 系统分享（与分区备份同 UX）。
  Future<void> _shareKnowledgeBackup() async {
    final store = widget.knowledgeStore;
    if (store == null) return;
    setState(() => _busy = true);
    try {
      final backup = await store.exportBackup();
      final backupJson = jsonEncode(backup);
      final path = await _gateway.writeBackupFile(backupJson);
      await _gateway.shareFile(path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('知识备份已生成：${path.split('/').last} · '
            '${backupSizeHint(utf8.encode(backupJson).length)}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出失败：$e')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  /// 知识恢复：文件选择器挑 JSON → 强校验（归属/版本在 KnowledgeDatabase
  /// 内部）→ 清空重灌 → SnackBar 报「N 学科 / M 条目」。
  Future<void> _restoreKnowledge() async {
    final store = widget.knowledgeStore;
    if (store == null) return;
    final path = await _gateway.pickBackupFile();
    if (!mounted) return;
    if (path == null) return; // 用户取消：静默。
    setState(() => _busy = true);
    try {
      final content = await _gateway.readBackupFile(path);
      final data = jsonDecode(content) as Map<String, Object?>;
      await store.restoreBackup(data);
      if (!mounted) return;
      final summary = await store.countSummary();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('知识库已恢复：$summary')),
      );
    } on ArgumentError catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message is String ? e.message : '恢复被拒绝')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('恢复失败：$e')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  // ---- 区⑤：衣橱区（V4.4.3 +42：注入 wardrobeStore 即解锁） ----

  /// 衣橱备份：导出 wardrobe 库 JSON → 系统分享（知识区同 UX）。
  Future<void> _shareWardrobeBackup() async {
    final store = widget.wardrobeStore;
    if (store == null) return;
    setState(() => _busy = true);
    try {
      final backup = await store.exportBackup();
      final backupJson = jsonEncode(backup);
      final path = await _gateway.writeBackupFile(backupJson);
      await _gateway.shareFile(path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('衣橱备份已生成：${path.split('/').last} · '
            '${backupSizeHint(utf8.encode(backupJson).length)}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出失败：$e')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  /// 衣橱恢复：文件选择器挑 JSON → 强校验（归属/版本在 WardrobeDatabase
  /// 内部）→ 清空重灌 → SnackBar 报件数。
  Future<void> _restoreWardrobe() async {
    final store = widget.wardrobeStore;
    if (store == null) return;
    final path = await _gateway.pickBackupFile();
    if (!mounted) return;
    if (path == null) return; // 用户取消：静默。
    setState(() => _busy = true);
    try {
      final content = await _gateway.readBackupFile(path);
      final data = jsonDecode(content) as Map<String, Object?>;
      await store.restoreBackup(data);
      if (!mounted) return;
      final total = await store.totalCount();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('衣橱已恢复：$total 件物品')),
      );
    } on ArgumentError catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message is String ? e.message : '恢复被拒绝')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('恢复失败：$e')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  // ---- 区⑥：床品区（V4.4.5 +44：注入 beddingStore 即解锁） ----

  /// 床品备份：导出 bedding 库 JSON → 系统分享（衣橱区同 UX）。
  Future<void> _shareBeddingBackup() async {
    final store = widget.beddingStore;
    if (store == null) return;
    setState(() => _busy = true);
    try {
      final backup = await store.exportBackup();
      final backupJson = jsonEncode(backup);
      final path = await _gateway.writeBackupFile(backupJson);
      await _gateway.shareFile(path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('床品备份已生成：${path.split('/').last} · '
            '${backupSizeHint(utf8.encode(backupJson).length)}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出失败：$e')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  /// 床品恢复：文件选择器挑 JSON → 强校验 → 清空重灌 → SnackBar 报件数。
  Future<void> _restoreBedding() async {
    final store = widget.beddingStore;
    if (store == null) return;
    final path = await _gateway.pickBackupFile();
    if (!mounted) return;
    if (path == null) return; // 用户取消：静默。
    setState(() => _busy = true);
    try {
      final content = await _gateway.readBackupFile(path);
      final data = jsonDecode(content) as Map<String, Object?>;
      await store.restoreBackup(data);
      if (!mounted) return;
      final total = await store.totalCount();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('床品已恢复：$total 件')),
      );
    } on ArgumentError catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message is String ? e.message : '恢复被拒绝')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('恢复失败：$e')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  // ---- 区⑦：餐饮区（V4.4.5 +44：注入 diningStore 即解锁） ----

  /// 餐饮备份：导出 dining 库 JSON → 系统分享（床品区同 UX）。
  Future<void> _shareDiningBackup() async {
    final store = widget.diningStore;
    if (store == null) return;
    setState(() => _busy = true);
    try {
      final backup = await store.exportBackup();
      final backupJson = jsonEncode(backup);
      final path = await _gateway.writeBackupFile(backupJson);
      await _gateway.shareFile(path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('餐饮备份已生成：${path.split('/').last} · '
            '${backupSizeHint(utf8.encode(backupJson).length)}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出失败：$e')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  /// 餐饮恢复：文件选择器挑 JSON → 强校验 → 清空重灌 → SnackBar 报行数。
  Future<void> _restoreDining() async {
    final store = widget.diningStore;
    if (store == null) return;
    final path = await _gateway.pickBackupFile();
    if (!mounted) return;
    if (path == null) return; // 用户取消：静默。
    setState(() => _busy = true);
    try {
      final content = await _gateway.readBackupFile(path);
      final data = jsonDecode(content) as Map<String, Object?>;
      await store.restoreBackup(data);
      if (!mounted) return;
      final b = await store.exportBackup();
      final rows = DiningDatabase.tablesInBackupOrder
          .fold<int>(0, (a, t) => a + ((b[t] as List<Object?>?) ?? const <Object?>[]).length);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('餐饮已恢复：$rows 行')),
      );
    } on ArgumentError catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message is String ? e.message : '恢复被拒绝')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('恢复失败：$e')),
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final fullSystem = widget.fullSystem;
    final workRepo = widget.workRepository;    return SingleChildScrollView(
      key: const Key('data_management_scroll'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // ---- 区①：系统区（全系统备份，推荐）----
          Container(
            key: Key('data_section_system'),
            padding: const EdgeInsets.only(bottom: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _sectionHeader('系统区 · 全系统备份（推荐）',
                    note: '生活+工作+知识三域一份 JSON：一次导出、一次恢复，'
                        '迁移/换机不用来回切区域。'),
                if (fullSystem != null)
                  FullSystemBackupPanel(
                    service: fullSystem,
                    gateway: widget.gateway,
                    onRestored: widget.onRestored,
                    // V4.5.0（+49）：内档也带照片（内档恢复不再丢图）。
                    archiver: BackupArchiver(
                        photoAttachment: PhotoAttachment()),
                  )
                else
                  const Text(
                    '当前未提供全系统备份（需生活区+工作区双域一起启用）。'
                    '分区备份请用下方各区入口。',
                    style: TextStyle(fontSize: 13, color: Colors.grey),
                  ),
              ],
            ),
          ),
          const Divider(),
          // ---- 区②：生活区 ----
          _domainSection(
              domain: InventoryDomain.life,
              repository: widget.lifeRepository),
          const Divider(),
          // ---- 区③：工作区 ----
          if (workRepo != null)
            _domainSection(
                domain: InventoryDomain.work, repository: workRepo)
          else
            Container(
              key: Key('data_section_work'),
              padding: const EdgeInsets.only(bottom: 24),
              child: _sectionHeader('工作区', note: '工作区未启用（单域模式）。'),
            ),
          const Divider(),
          // ---- 区④：知识区（V4.3.1 补丁二：注入 knowledgeStore 即解锁）----
          Container(
            key: Key('data_section_knowledge'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _sectionHeader('知识区',
                    note: widget.knowledgeStore != null
                        ? '知识库数据的备份/恢复；全系统备份文件也包含知识分区。'
                        : '知识库建库后，这里的备份/恢复自动生效；'
                            '全系统备份文件已预留知识分区，不会丢数据。'),
                Row(
                  children: <Widget>[
                    Expanded(
                      // V4.3.2（+39 真机打回）：PM 反馈「知识区备份按钮颜色不对」
                      // ——与分区「导出备份」口径对齐（FilledButton.tonalIcon
                      // 浅绿填充）；恢复按钮仍与其他区「恢复备份」同款描边。
                      // V4.4.9：点击=保存到手机，长按=分享（生活/工作区同款双通道）。
                      child: GestureDetector(
                        onLongPress: (widget.knowledgeStore != null && !_busy)
                            ? _shareKnowledgeBackup
                            : null,
                        child: FilledButton.tonalIcon(
                          key: Key(widget.knowledgeStore != null
                              ? 'data_knowledge_backup'
                              : 'data_knowledge_backup_disabled'),
                          onPressed: (widget.knowledgeStore != null && !_busy)
                              ? _saveKnowledgeBackup
                              : null,
                          icon: const Icon(Icons.ios_share),
                          label: const Text('知识备份'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: Key(widget.knowledgeStore != null
                            ? 'data_knowledge_restore'
                            : 'data_knowledge_restore_disabled'),
                        onPressed: (widget.knowledgeStore != null && !_busy)
                            ? _restoreKnowledge
                            : null,
                        icon: const Icon(Icons.restore),
                        label: const Text('知识恢复'),
                      ),
                    ),
                  ],
                ),
                if (widget.knowledgeStore == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      '知识库建库后开放（当前仅通道，未建库不接写入口）',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  )
                else
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      '点击备份=保存到手机 · 长按=分享给好友',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(),
          // ---- 区⑤：衣橱区（V4.4.3 +42：注入 wardrobeStore 即解锁）----
          Container(
            key: Key('data_section_wardrobe'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _sectionHeader('衣橱区',
                    note: widget.wardrobeStore != null
                        ? '衣橱数据的备份/恢复；全系统备份文件也包含衣橱分区。'
                        : '衣橱模块启用后，这里的备份/恢复自动生效；'
                            '全系统备份文件已预留衣橱分区，不会丢数据。'),
                Row(
                  children: <Widget>[
                    Expanded(
                      // V4.4.9：点击=保存到手机，长按=分享（生活/工作区同款双通道）。
                      child: GestureDetector(
                        onLongPress: (widget.wardrobeStore != null && !_busy)
                            ? _shareWardrobeBackup
                            : null,
                        child: FilledButton.tonalIcon(
                          key: Key(widget.wardrobeStore != null
                              ? 'data_wardrobe_backup'
                              : 'data_wardrobe_backup_disabled'),
                          onPressed: (widget.wardrobeStore != null && !_busy)
                              ? _saveWardrobeBackup
                              : null,
                          icon: const Icon(Icons.ios_share),
                          label: const Text('衣橱备份'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: Key(widget.wardrobeStore != null
                            ? 'data_wardrobe_restore'
                            : 'data_wardrobe_restore_disabled'),
                        onPressed: (widget.wardrobeStore != null && !_busy)
                            ? _restoreWardrobe
                            : null,
                        icon: const Icon(Icons.restore),
                        label: const Text('衣橱恢复'),
                      ),
                    ),
                  ],
                ),
                if (widget.wardrobeStore == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      '衣橱模块启用后开放',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  )
                else
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      '点击备份=保存到手机 · 长按=分享给好友',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(),
          // ---- 区⑥：床品区（V4.4.5 +44：注入 beddingStore 即解锁）----
          Container(
            key: const Key('data_section_bedding'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _sectionHeader('床品区',
                    note: widget.beddingStore != null
                        ? '床品数据的备份/恢复（独立 bedding.db）；全系统备份文件也包含床品分区。'
                        : '床品模块启用后，这里的备份/恢复自动生效；'
                            '全系统备份文件已预留床品分区，不会丢数据。'),
                Row(
                  children: <Widget>[
                    Expanded(
                      // V4.4.9：点击=保存到手机，长按=分享（生活/工作区同款双通道）。
                      child: GestureDetector(
                        onLongPress: (widget.beddingStore != null && !_busy)
                            ? _shareBeddingBackup
                            : null,
                        child: FilledButton.tonalIcon(
                          key: Key(widget.beddingStore != null
                              ? 'data_bedding_backup'
                              : 'data_bedding_backup_disabled'),
                          onPressed: (widget.beddingStore != null && !_busy)
                              ? _saveBeddingBackup
                              : null,
                          icon: const Icon(Icons.ios_share),
                          label: const Text('床品备份'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: Key(widget.beddingStore != null
                            ? 'data_bedding_restore'
                            : 'data_bedding_restore_disabled'),
                        onPressed: (widget.beddingStore != null && !_busy)
                            ? _restoreBedding
                            : null,
                        icon: const Icon(Icons.restore),
                        label: const Text('床品恢复'),
                      ),
                    ),
                  ],
                ),
                if (widget.beddingStore == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      '床品模块启用后开放',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  )
                else
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      '点击备份=保存到手机 · 长按=分享给好友',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(),
          // ---- 区⑦：餐饮区（V4.4.5 +44：注入 diningStore 即解锁）----
          Container(
            key: const Key('data_section_dining'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _sectionHeader('餐饮区',
                    note: widget.diningStore != null
                        ? '餐饮数据（菜谱/食材/厨具/餐食记录）的备份/恢复（独立 dining.db）；全系统备份文件也包含餐饮分区。'
                        : '餐饮模块启用后，这里的备份/恢复自动生效；'
                            '全系统备份文件已预留餐饮分区，不会丢数据。'),
                Row(
                  children: <Widget>[
                    Expanded(
                      // V4.4.9：点击=保存到手机，长按=分享（生活/工作区同款双通道）。
                      child: GestureDetector(
                        onLongPress: (widget.diningStore != null && !_busy)
                            ? _shareDiningBackup
                            : null,
                        child: FilledButton.tonalIcon(
                          key: Key(widget.diningStore != null
                              ? 'data_dining_backup'
                              : 'data_dining_backup_disabled'),
                          onPressed: (widget.diningStore != null && !_busy)
                              ? _saveDiningBackup
                              : null,
                          icon: const Icon(Icons.ios_share),
                          label: const Text('餐饮备份'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: Key(widget.diningStore != null
                            ? 'data_dining_restore'
                            : 'data_dining_restore_disabled'),
                        onPressed: (widget.diningStore != null && !_busy)
                            ? _restoreDining
                            : null,
                        icon: const Icon(Icons.restore),
                        label: const Text('餐饮恢复'),
                      ),
                    ),
                  ],
                ),
                if (widget.diningStore == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      '餐饮模块启用后开放',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  )
                else
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      '点击备份=保存到手机 · 长按=分享给好友',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(),
          // ---- 区⑧：图书馆区（V4.5.4 +53：注入 libraryStore 即解锁）----
          Container(
            key: const Key('data_section_library'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _sectionHeader('图书馆区',
                    note: widget.libraryStore != null
                        ? '图书馆数据（图书/遍数/关联快照）的备份/恢复（独立 library.db，封面随包打包）；全系统备份文件也包含图书馆分区。'
                        : '图书馆启用后，这里的备份/恢复自动生效；全系统备份文件已预留图书馆分区。'),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: GestureDetector(
                        onLongPress: (widget.libraryStore != null && !_busy)
                            ? _shareLibraryBackup
                            : null,
                        child: FilledButton.tonalIcon(
                          key: Key(widget.libraryStore != null
                              ? 'data_library_backup'
                              : 'data_library_backup_disabled'),
                          onPressed: (widget.libraryStore != null && !_busy)
                              ? _saveLibraryBackup
                              : null,
                          icon: const Icon(Icons.ios_share),
                          label: const Text('图书馆备份'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: Key(widget.libraryStore != null
                            ? 'data_library_restore'
                            : 'data_library_restore_disabled'),
                        onPressed: (widget.libraryStore != null && !_busy)
                            ? _restoreLibrary
                            : null,
                        icon: const Icon(Icons.restore),
                        label: const Text('图书馆恢复'),
                      ),
                    ),
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    '点击备份=保存到手机 · 长按=分享给好友',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
