import 'dart:async';

import 'package:sqflite/sqflite.dart';

import '../domain/storage_catalog.dart';
import 'domain.dart';
import 'item.dart';

/// V4.5.4（+53）仓储改造：每域一份独立扩展库（life_storage.db /
/// work_storage.db，两库同构），**home/work 主库一个字段不动**。
///
/// 三张表：
///  * storage_item_meta：状态覆盖 / 分类 / 规格 / 照片 / 备注 / 语音原文；
///  * storage_location_nodes：一级·二级位置树 + 旧库 location id 映射；
///  * storage_ledger：记账明细流水（只增不改，删除物品后照常保留）。
///
/// 老数据状态映射（PM 拍板）：未还借出→借出，回收站/废弃→已处理，
/// 其余→在库；待修/待处理由用户在物品页手动标，扩展库只存**覆盖值**，
/// 派生基准仍回主库取，恢复备份后状态不会漂。
class StorageExtensionDatabase {
  StorageExtensionDatabase({
    required this.domain,
    DatabaseFactory? injectedFactory,
    String? injectedPath,
  })  : _factory = injectedFactory,
        _injectedPath = injectedPath;

  final InventoryDomain domain;
  final DatabaseFactory? _factory;
  final String? _injectedPath;

  static const int version = 1;
  static const String tableMeta = 'storage_item_meta';
  static const String tableNodes = 'storage_location_nodes';
  static const String tableLedger = 'storage_ledger';

  static const List<String> tableNames = <String>[
    tableMeta, tableNodes, tableLedger,
  ];

  String get fileName => '${domain.id}_storage.db';

  DatabaseFactory get _effectiveFactory => _factory ?? databaseFactory;
  Database? _db;

  Future<String> _resolvePath() async {
    final injected = _injectedPath;
    if (injected != null) return injected;
    final base = await getDatabasesPath();
    return base.endsWith('/') ? '$base$fileName' : '$base/$fileName';
  }

  Future<Database> open() async {
    final existing = _db;
    if (existing != null && existing.isOpen) return existing;
    final db = await _effectiveFactory.openDatabase(
      await _resolvePath(),
      options: OpenDatabaseOptions(
        version: version,
        onCreate: (db, _) async {
          await db.execute('CREATE TABLE IF NOT EXISTS $tableMeta ('
              'item_id INTEGER PRIMARY KEY, '
              'status TEXT, '
              'category TEXT, '
              'spec TEXT, '
              'photo_path TEXT, '
              'remark TEXT, '
              'raw_text TEXT, '
              'base_status TEXT, '
              'created_at INTEGER NOT NULL, '
              'updated_at INTEGER NOT NULL)');
          await db.execute('CREATE TABLE IF NOT EXISTS $tableNodes ('
              'id INTEGER PRIMARY KEY AUTOINCREMENT, '
              'parent_id INTEGER, '
              'name TEXT NOT NULL, '
              'legacy_id INTEGER, '
              'remark TEXT, '
              'is_deleted INTEGER NOT NULL DEFAULT 0, '
              'created_at INTEGER NOT NULL, '
              'updated_at INTEGER NOT NULL)');
          await db.execute('CREATE TABLE IF NOT EXISTS $tableLedger ('
              'id INTEGER PRIMARY KEY AUTOINCREMENT, '
              'at_ms INTEGER NOT NULL, '
              'action TEXT NOT NULL, '
              'item_id INTEGER, '
              'item_name TEXT, '
              'raw_text TEXT, '
              'before_value TEXT, '
              'after_value TEXT, '
              'note TEXT)');
        },
        onUpgrade: (db, _, __) async {},
      ),
    );
    _db = db;
    return db;
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    if (db != null && db.isOpen) await db.close();
  }

  // ---------- 物品扩展信息 ----------

  Future<Map<String, Object?>?> metaOf(int itemId) async {
    final db = await open();
    final rows = await db.query(tableMeta, where: 'item_id = ?', whereArgs: <Object?>[itemId]);
    return rows.isEmpty ? null : rows.first;
  }

  Future<List<Map<String, Object?>>> allMeta() async {
    final db = await open();
    return db.query(tableMeta, orderBy: 'item_id ASC');
  }

  /// 只覆盖显式给出的字段；传空字符串可清掉照片/备注。
  Future<void> upsertMeta(
    int itemId, {
    String? status,
    String? category,
    String? spec,
    String? photoPath,
    String? remark,
    String? rawText,
    String? baseStatus,
  }) async {
    final db = await open();
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = await metaOf(itemId);
    final row = <String, Object?>{
      if (status != null) 'status': status,
      if (category != null) 'category': category,
      if (spec != null) 'spec': spec,
      if (photoPath != null) 'photo_path': photoPath,
      if (remark != null) 'remark': remark,
      if (rawText != null) 'raw_text': rawText,
      if (baseStatus != null) 'base_status': baseStatus,
      'updated_at': now,
    };
    if (existing == null) {
      await db.insert(tableMeta, <String, Object?>{
        'item_id': itemId,
        'status': status,
        'category': category,
        'spec': spec,
        'photo_path': photoPath,
        'remark': remark,
        'raw_text': rawText,
        'base_status': baseStatus,
        'created_at': now,
        'updated_at': now,
      });
      return;
    }
    await db.update(tableMeta, row,
        where: 'item_id = ?', whereArgs: <Object?>[itemId]);
  }

  /// 清掉一条物品的全部扩展信息（彻底删除时用；软删不动，流水也不动）。
  Future<void> purgeMeta(int itemId) async {
    final db = await open();
    await db.delete(tableMeta, where: 'item_id = ?', whereArgs: <Object?>[itemId]);
  }

  // ---------- 一级·二级位置树 ----------

  Future<List<Map<String, Object?>>> allNodes({bool includeDeleted = false}) async {
    final db = await open();
    return db.query(
      tableNodes,
      where: includeDeleted ? null : 'is_deleted = 0',
      orderBy: 'id ASC',
    );
  }

  /// 首次使用把主库已有位置原样种成一级节点（legacy_id 指回主库 id），
  /// 老位置关系零迁移、旧语音「放阳台」继续写主库同一行。
  Future<void> seedLegacyLocations(List<Location> locations) async {
    final db = await open();
    final existing = await db.query(tableNodes, limit: 1);
    if (existing.isNotEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final location in locations) {
      if (location.id == null) continue;
      await db.insert(tableNodes, <String, Object?>{
        'parent_id': null,
        'name': location.name,
        'legacy_id': location.id,
        'remark': location.remark,
        'is_deleted': location.isDeleted ? 1 : 0,
        'created_at': now,
        'updated_at': now,
      });
    }
  }

  Future<int> addNode({
    int? parentId,
    required String name,
    String? remark,
    int? legacyId,
  }) async {
    if (name.trim().isEmpty) throw ArgumentError.value(name, 'name', '位置名不能为空');
    final db = await open();
    final now = DateTime.now().millisecondsSinceEpoch;
    return db.insert(tableNodes, <String, Object?>{
      'parent_id': parentId,
      'name': name.trim(),
      'legacy_id': legacyId,
      'remark': remark,
      'is_deleted': 0,
      'created_at': now,
      'updated_at': now,
    });
  }

  Future<void> updateNode(int id, {String? name, String? remark}) async {
    final db = await open();
    final patch = <String, Object?>{'updated_at': DateTime.now().millisecondsSinceEpoch};
    if (name != null) {
      if (name.trim().isEmpty) throw ArgumentError.value(name, 'name', '位置名不能为空');
      patch['name'] = name.trim();
    }
    if (remark != null) patch['remark'] = remark;
    await db.update(tableNodes, patch, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 软删节点及其全部子节点（位置关系原样留底，恢复时一并还原）。
  Future<void> deleteNode(int id) async {
    final db = await open();
    final all = await db.query(tableNodes);
    final ids = <int>{id};
    var grew = true;
    while (grew) {
      grew = false;
      for (final row in all) {
        final parent = (row['parent_id'] as num?)?.toInt();
        final nodeId = row['id'] as int;
        if (parent != null && ids.contains(parent) && !ids.contains(nodeId)) {
          ids.add(nodeId);
          grew = true;
        }
      }
    }
    await db.update(
      tableNodes,
      <String, Object?>{'is_deleted': 1, 'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id IN (${List.filled(ids.length, '?').join(',')})',
      whereArgs: ids.toList(),
    );
  }

  Future<void> restoreNode(int id) async {
    final db = await open();
    final all = await db.query(tableNodes);
    final ids = <int>{id};
    var grew = true;
    while (grew) {
      grew = false;
      for (final row in all) {
        final parent = (row['parent_id'] as num?)?.toInt();
        final nodeId = row['id'] as int;
        if (parent != null && ids.contains(parent) && !ids.contains(nodeId)) {
          ids.add(nodeId);
          grew = true;
        }
      }
    }
    await db.update(
      tableNodes,
      <String, Object?>{'is_deleted': 0, 'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id IN (${List.filled(ids.length, '?').join(',')})',
      whereArgs: ids.toList(),
    );
  }

  /// 一级·二级拼名（跨库只按 id 查本库节点，绝不猜名字）。
  String nodeLabel(Map<String, Object?> node, List<Map<String, Object?>> nodes) {
    final parentId = (node['parent_id'] as num?)?.toInt();
    final first = parentId == null
        ? node['name'] as String
        : nodes
            .where((n) => (n['id'] as int) == parentId)
            .map((n) => n['name'] as String)
            .firstOrNull;
    return first == null
        ? node['name'] as String
        : storageLocationName(first, parentId == null ? null : node['name'] as String);
  }

  // ---------- 记账明细流水（只增不改） ----------

  Future<void> appendLedger({
    required String action,
    int? itemId,
    String? itemName,
    String? rawText,
    String? beforeValue,
    String? afterValue,
    String? note,
    int? atMs,
  }) async {
    if (!StorageAction.values.contains(action)) {
      throw ArgumentError.value(action, 'action', '未知记账动作');
    }
    final db = await open();
    await db.insert(tableLedger, <String, Object?>{
      'at_ms': atMs ?? DateTime.now().millisecondsSinceEpoch,
      'action': action,
      'item_id': itemId,
      'item_name': itemName,
      'raw_text': rawText,
      'before_value': beforeValue,
      'after_value': afterValue,
      'note': note,
    });
  }

  Future<List<Map<String, Object?>>> allLedger({
    int? itemId,
    String? action,
    int? fromMs,
    int? toMs,
  }) async {
    final db = await open();
    final clauses = <String>[];
    final args = <Object?>[];
    if (itemId != null) {
      clauses.add('item_id = ?');
      args.add(itemId);
    }
    if (action != null) {
      clauses.add('action = ?');
      args.add(action);
    }
    if (fromMs != null) {
      clauses.add('at_ms >= ?');
      args.add(fromMs);
    }
    if (toMs != null) {
      clauses.add('at_ms < ?');
      args.add(toMs);
    }
    return db.query(
      tableLedger,
      where: clauses.isEmpty ? null : clauses.join(' AND '),
      whereArgs: clauses.isEmpty ? null : args,
      orderBy: 'at_ms DESC, id DESC',
    );
  }

  // ---------- 随所属域独立备份/恢复 ----------

  Future<Map<String, Object?>> exportBackup() async {
    final db = await open();
    return <String, Object?>{
      'app': 'home_inventory',
      'kind': 'storage_extension',
      'domain': domain.id,
      'schemaVersion': version,
      for (final table in tableNames)
        table: await db.query(
          table,
          orderBy: table == tableMeta ? 'item_id ASC' : 'id ASC',
        ),
    };
  }

  Future<void> restoreBackup(Map<String, Object?> data) async {
    if (data['app'] != 'home_inventory' || data['kind'] != 'storage_extension') {
      throw ArgumentError.value(data, 'data', '不是仓储扩展备份文件');
    }
    if (data['domain'] != domain.id) {
      throw ArgumentError.value(data['domain'], 'domain', '这是别的区域的仓储扩展备份');
    }
    final versionOfBackup = (data['schemaVersion'] as num?)?.toInt();
    if (versionOfBackup == null || versionOfBackup > version) {
      throw ArgumentError.value(versionOfBackup, 'schemaVersion', '备份版本高于当前应用');
    }
    final db = await open();
    await db.transaction((txn) async {
      for (final table in tableNames) {
        await txn.delete(table);
        final rows = (data[table] as List<Object?>? ?? const <Object?>[])
            .whereType<Map<Object?, Object?>>();
        for (final row in rows) {
          await txn.insert(table, <String, Object?>{
            for (final entry in row.entries) '${entry.key}': entry.value,
          });
        }
      }
    });
  }
}
