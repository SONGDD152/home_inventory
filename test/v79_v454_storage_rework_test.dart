// V4.5.4（+53）仓储模块改造专项测试（家庭+工作同构）。
//
// PM 口径：四页签（查询/物品/位置/记账明细）、五档状态与催办阈值、
// 流水只增不改、位置两级树、语音「XX在哪」跳查询页、Excel 第五表、
// 扩展库随域独立备份恢复、六库版本不动。
import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:home_inventory/data/domain.dart';
import 'package:home_inventory/data/excel_exporter.dart';
import 'package:home_inventory/data/inventory_database.dart';
import 'package:home_inventory/data/item.dart';
import 'package:home_inventory/data/storage_extension_database.dart';
import 'package:home_inventory/data/todo_state.dart';
import 'package:home_inventory/domain/storage_catalog.dart';

Directory _tmpDir() => Directory.systemTemp.createTempSync('v79_storage_');

StorageExtensionDatabase _extension(Directory dir, InventoryDomain domain) =>
    StorageExtensionDatabase(
      domain: domain,
      injectedFactory: databaseFactoryFfi,
      injectedPath:
          '${dir.path}${Platform.pathSeparator}${domain.id}_storage_test.db',
    );

InventoryDatabase _inventory(Directory dir, InventoryDomain domain,
        StorageExtensionDatabase extension) =>
    InventoryDatabase(
      databaseFactory: databaseFactoryFfi,
      databasePath:
          '${dir.path}${Platform.pathSeparator}${domain.id}_main_test.db',
      domain: domain,
      extensionStore: extension,
    );

String codeOnly(String path) => File(path)
    .readAsLinesSync()
    .where((line) => !line.trimLeft().startsWith('//'))
    .join('\n');

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('V79-仓储改造：状态口径与扩展库', () {
    test('① 五档状态 + 催办阈值（在库/已处理不催，借出7天、待修待处理3天）', () {
      expect(StorageStatus.values, <String>[
        'in_stock', 'lent', 'to_repair', 'to_process', 'processed',
      ]);
      expect(StorageStatus.label('to_repair'), '待修');
      expect(StorageStatus.label('processed'), '已处理');
      expect(StorageStatus.reminderDays(StorageStatus.inStock), isNull);
      expect(StorageStatus.reminderDays(StorageStatus.processed), isNull);
      expect(StorageStatus.reminderDays(StorageStatus.lent), 7);
      expect(StorageStatus.reminderDays(StorageStatus.toRepair), 3);
      expect(StorageStatus.reminderDays(StorageStatus.toProcess), 3);
      expect(TodoSourceType.all, contains(TodoSourceType.storageStatus));
    });

    test('② 时间戳精确到分钟（YYYY-MM-DD HH:mm）', () {
      final ms = DateTime(2026, 3, 5, 14, 30, 47).millisecondsSinceEpoch;
      expect(storageMinuteStamp(ms), '2026-03-05 14:30');
      expect(storageLocationName('主卧衣柜', '第二层'), '主卧衣柜 · 第二层');
      expect(storageLocationName('主卧衣柜', ''), '主卧衣柜');
    });

    test('③ 两域扩展库同构：三表齐、v1、文件名按域隔离', () async {
      final dir = _tmpDir();
      for (final domain in <InventoryDomain>[
        InventoryDomain.life,
        InventoryDomain.work,
      ]) {
        final ext = _extension(dir, domain);
        final db = await ext.open();
        final tables = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name LIKE 'storage_%'",
        );
        expect(tables.map((r) => r['name']).toSet(),
            StorageExtensionDatabase.tableNames.toSet());
        expect(StorageExtensionDatabase.version, 1);
        expect(ext.fileName, '${domain.id}_storage.db');
        await ext.close();
      }
    });

    test('④ 位置两级树：旧位置种一级、二级只挂在自己一级下、软删级联', () async {
      final dir = _tmpDir();
      final main = _inventory(dir, InventoryDomain.life, _extension(dir, InventoryDomain.life));
      final ext = main.extensionStore!;
      await main.addLocation('阳台');
      await main.addLocation('书房');
      final legacy = await main.getAllLocations();
      await ext.seedLegacyLocations(legacy);
      final rootA = await ext.addNode(name: '衣柜');
      final childA = await ext.addNode(parentId: rootA, name: '第二层');
      await ext.addNode(parentId: rootA, name: '第三层');
      final rootB = await ext.addNode(name: '书柜');
      final nodes = await ext.allNodes();
      expect(nodes.where((n) => (n['parent_id'] as num?)?.toInt() == rootA).length, 2);
      expect(nodes.where((n) => (n['parent_id'] as num?)?.toInt() == rootB), isEmpty);
      final nodeA = nodes.firstWhere((n) => (n['id'] as int) == rootA);
      expect(ext.nodeLabel(nodeA, nodes), '衣柜');
      final nodeChild = nodes.firstWhere((n) => (n['id'] as int) == childA);
      expect(ext.nodeLabel(nodeChild, nodes), '衣柜 · 第二层');
      await ext.deleteNode(rootA);
      final alive = await ext.allNodes();
      expect(alive.map((n) => n['id']), isNot(contains(childA)));
      await ext.restoreNode(rootA);
      expect((await ext.allNodes()).map((n) => n['id']), contains(childA));
    });
  });

  group('V79-仓储改造：流水只增不改 + 备份', () {
    test('⑤ 语音记账两写口落流水：新增 / 改位置，原文照录', () async {
      final dir = _tmpDir();
      final main = _inventory(dir, InventoryDomain.life, _extension(dir, InventoryDomain.life));
      await main.addLocation('阳台');
      await main.addLocation('客厅');
      final first = await main.upsertItemLocation('梯子', 1, rawText: '梯子放阳台');
      expect(first.created, isTrue);
      final moved = await main.moveItemWhole('梯子', 2, rawText: '把梯子挪到客厅');
      expect(moved.previousLocations, contains('阳台'));
      final ledger = await main.extensionStore!.allLedger();
      expect(ledger.length, 2);
      expect(ledger.map((r) => r['action']), containsAll(<String>[
        StorageAction.created, StorageAction.moved,
      ]));
      expect(ledger.map((r) => r['raw_text']), containsAll(<String>[
        '梯子放阳台', '把梯子挪到客厅',
      ]));
      expect(ledger.every((r) => r['at_ms'] != null), isTrue);
    });

    test('⑥ 借出/归还落流水，删物品后流水不抹', () async {
      final dir = _tmpDir();
      final main = _inventory(dir, InventoryDomain.life, _extension(dir, InventoryDomain.life));
      await main.addLocation('书房');
      await main.upsertItemLocation('指甲刀', 1);
      await main.lendItem('指甲刀', '张三');
      final loans = await main.getAllLoans();
      await main.returnLoan(loans.first.id!);
      await main.deleteItem((await main.findByName('指甲刀'))!.item.id!);
      final ledger = await main.extensionStore!.allLedger();
      expect(ledger.map((r) => r['action']), containsAll(<String>[
        StorageAction.lent, StorageAction.returned, StorageAction.processed,
      ]));
    });

    test('⑦ 流水无改/删口：扩展库没有 update/delete ledger 方法', () {
      final src = codeOnly('lib/data/storage_extension_database.dart');
      expect(src.contains('update(tableLedger'), isFalse);
      expect(src.contains('delete(tableLedger'), isFalse);
      expect(src.contains('appendLedger'), isTrue);
    });

    test('⑧ 扩展库随域备份往返：状态/树/流水一条不丢', () async {
      final dir = _tmpDir();
      final ext = _extension(dir, InventoryDomain.life);
      await ext.addNode(name: '主卧');
      await ext.upsertMeta(7, status: StorageStatus.toRepair, category: '工具',
          spec: '大号', remark: '手摇');
      await ext.appendLedger(action: StorageAction.statusChanged,
          itemId: 7, itemName: '梯子', beforeValue: '在库', afterValue: '待修');
      final backup = await ext.exportBackup();
      expect(backup['kind'], 'storage_extension');
      expect(backup['domain'], 'life');
      final other = _extension(dir, InventoryDomain.life);
      await other.restoreBackup(backup);
      expect((await other.metaOf(7))!['status'], StorageStatus.toRepair);
      expect((await other.allNodes()).length, 1);
      expect((await other.allLedger()).length, 1);
    });

    test('⑨ 跨域恢复扩展备份被拦（家庭/工作结构同构但独立）', () async {
      final dir = _tmpDir();
      final ext = _extension(dir, InventoryDomain.work);
      expect(
        () => ext.restoreBackup(<String, Object?>{
          'app': 'home_inventory',
          'kind': 'storage_extension',
          'domain': 'life',
          'schemaVersion': 1,
        }),
        throwsArgumentError,
      );
    });
  });

  group('V79-仓储改造：Excel / 接线', () {
    test('⑩ Excel 第五张「记账明细」表 + 列头含变更前后', () async {
      final exporter = ExcelExporter();
      final bytes = exporter.buildWorkbook(
        const <ItemWithLocations>[],
        const <ItemWithLocations>[],
        ledgerRows: <Map<String, Object?>>[
          <String, Object?>{
            'at_ms': DateTime(2026, 3, 5, 14, 30).millisecondsSinceEpoch,
            'action': StorageAction.moved,
            'item_name': '梯子',
            'raw_text': '把梯子挪到客厅',
            'before_value': '阳台',
            'after_value': '客厅',
            'note': '',
          },
        ],
      );
      final excel = Excel.decodeBytes(bytes);
      final sheet = excel.tables[ExcelExporter.sheetLedger]!;
      expect(sheet.rows.first.map((c) => c?.value?.toString()),
          containsAll(<String>['时间', '动作类型', '物品', '原文', '变更前→后', '备注']));
      expect(sheet.rows[1].map((c) => c?.value?.toString()),
          contains('阳台 → 客厅'));
      expect(sheet.rows[1].map((c) => c?.value?.toString()),
          contains('2026-03-05 14:30'));
    });

    test('⑪ 四页签 + 抽屉撤仓储项 + 语音跳查询页接线源码锁', () {
      final ui = codeOnly('lib/ui/storage_hub_page.dart');
      expect(ui, contains("Tab(key: Key('storage_tab_query'), text: '查询')"));
      expect(ui, contains("Tab(key: Key('storage_tab_items'), text: '物品')"));
      expect(ui, contains("Tab(key: Key('storage_tab_locations'), text: '位置')"));
      expect(ui, contains("Tab(key: Key('storage_tab_ledger'), text: '记账明细')"));
      expect(ui, contains('storage_query_location_card'));
      expect(ui, contains('storage_item_detail'));
      final home = codeOnly('lib/ui/home_page.dart');
      expect(home.contains("Key('drawer_voice')"), isFalse);
      expect(home.contains("Key('drawer_items')"), isFalse);
      expect(home.contains("Key('drawer_locations')"), isFalse);
      expect(home.contains("Key('drawer_loans')"), isFalse);
      expect(home.contains('_storageTabIndex = 0'), isTrue);
      expect(home.contains('没记过这物件，去物品页建档'), isTrue);
    });

    test('⑫ 主库版本不动 + 扩展库注入接线锁', () {
      expect(InventoryDatabase.currentSchemaVersion, 14);
      final main = codeOnly('lib/data/inventory_database.dart');
      expect(main, contains('final StorageExtensionDatabase? extensionStore'));
      expect(main, contains('_recordStorage('));
      final wired = codeOnly('lib/main.dart');
      expect(wired, contains('StorageExtensionDatabase(domain: InventoryDomain.life)'));
      expect(wired, contains('StorageExtensionDatabase(domain: InventoryDomain.work)'));
      expect(wired, contains('StorageStatusReminderSource(life'));
      expect(wired, contains('StorageStatusReminderSource(work'));
    });
  });
}
