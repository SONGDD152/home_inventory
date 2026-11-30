import 'package:sqflite/sqflite.dart';

/// V4.4.5（+44 衣寝返工）：床品数据库（`bedding.db`）。
///
/// **独立物理分库、独立表集、独立位置体系**（床/储物箱/阳台等，三层
/// 自引用树）——与衣橱（wardrobe.db）、生活/工作仓储账、知识库完全
/// 隔离（PM 四条合并回执第四条：「衣橱和床品各自独立库、独立位置、
/// 独立备份」）。
///
/// ## schema（bedding.db 专用，schemaVersion=1）
///
/// 首次建库直接建到 1（参照 WardrobeDatabase 先例：全新库不做历史
/// 迁移链）。本版只建两表（床品无搭配、无照片——PM 回执未要求）。
///
/// * `bedding_locations` —— 独立位置树（自引用 parent_id，三层封顶）。
/// * `bedding_items` —— 床品条目：名称/品类（被子/褥子/床垫/床单被套）/
///   季节（换季提醒用）/位置/状态。
///
/// ## 状态口径（四态，PM 口径）
///
/// `clean`（干净）/ `drying`（晾晒中）/ `care`（待洗）/ `washed`
/// （已洗未收）。状态变更记 `status_changed_at`。**催办 = 待洗
/// （care）超 3 天**进生活区概览（与衣橱催办**合并显示**，同一区块）。
///
/// ## 软删口径（沿用 V4.1.7）
///
/// 删除 = 软删（is_deleted=1 + deleted_at），不物理清除；软删条目不进
/// 列表/统计/催办；全系统备份照常带走；恢复 = 完整还原。
class BeddingDatabase {
  BeddingDatabase({DatabaseFactory? injectedFactory, String? injectedPath})
      : _injectedFactory = injectedFactory,
        _injectedPath = injectedPath;

  final DatabaseFactory? _injectedFactory;
  final String? _injectedPath;

  /// bedding.db 专用 schema 版本（分域版本号独立演进）。
  static const int version = 2;

  /// 库文件名（bedding 域不入 [InventoryDomain] 枚举、不注册 hub，
  /// 与 wardrobe 同口径：独立大模块「衣寝」的子库）。
  static const String fileName = 'bedding.db';

  // ---------- 品类/季节/状态 常量 ----------

  /// 品类四类（PM 口径）：被子/褥子/床垫/床单被套。
  static const List<String> categories = <String>[
    'quilt', 'pad', 'mattress', 'bedding_set',
  ];

  /// 季节：春/夏/秋/冬/四季通用（换季提醒用）。
  static const List<String> seasons = <String>[
    'spring', 'summer', 'autumn', 'winter', 'all',
  ];

  /// 状态底层值（四态，PM 口径）：干净/晾晒中/待洗/已洗未收。
  static const String statusClean = 'clean';
  static const String statusDrying = 'drying';
  static const String statusCare = 'care';
  static const String statusWashed = 'washed';

  /// 催办阈值（天）：待洗（care）状态超过 3 天进生活区概览催办
  /// （与衣橱同阈值；晾晒中是正常过程不催）。
  static const int careUrgeDays = 3;

  Database? _db;

  DatabaseFactory get _factory => _injectedFactory ?? databaseFactory;

  Future<String> _resolvePath() async {
    final injected = _injectedPath;
    if (injected != null) return injected;
    return _joinPath(await getDatabasesPath(), fileName);
  }

  static String _joinPath(String a, String b) {
    if (a.endsWith('/')) return '$a$b';
    return '$a/$b';
  }

  Future<Database> open() async {
    final existing = _db;
    if (existing != null && existing.isOpen) return existing;
    final db = await _factory.openDatabase(
      await _resolvePath(),
      options: OpenDatabaseOptions(
        version: version,
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
    _db = db;
    return db;
  }

  bool get isOpen => _db?.isOpen ?? false;

  Future<void> close() async {
    final db = _db;
    _db = null;
    if (db != null && db.isOpen) await db.close();
  }

  /// 脏连接自愈：关掉重开，schema 与数据不动。
  Future<void> reopen() async {
    await close();
    await open();
  }

  // ---------- 表名常量 ----------

  static const String tableLocations = 'bedding_locations';
  static const String tableItems = 'bedding_items';

  // ---------- 建表 / 迁移 ----------

  Future<void> _onCreate(Database db, int newVersion) async {
    await db.execute('CREATE TABLE IF NOT EXISTS $tableLocations ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'name TEXT NOT NULL, '
        'parent_id INTEGER, '
        'is_deleted INTEGER NOT NULL DEFAULT 0, '
        'deleted_at INTEGER, '
        'created_at INTEGER NOT NULL)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_bloc_parent '
        'ON $tableLocations(parent_id)');
    await db.execute('CREATE TABLE IF NOT EXISTS $tableItems ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'name TEXT NOT NULL, '
        'category TEXT NOT NULL, '
        'season TEXT NOT NULL, '
        'location_id INTEGER, '
        'photo_path TEXT, '
        'status TEXT NOT NULL, '
        'status_changed_at INTEGER NOT NULL, '
        'last_used_at INTEGER, '
        'is_deleted INTEGER NOT NULL DEFAULT 0, '
        'deleted_at INTEGER, '
        'created_at INTEGER NOT NULL, '
        'updated_at INTEGER NOT NULL)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_bitem_category '
        'ON $tableItems(category, is_deleted)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_bitem_status '
        'ON $tableItems(status, is_deleted)');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    // V4.4.9（+48）：v1→v2 床品照片列。ALTER 前探表（V3.11 同款模式：
    // 测试手造极简 legacy 库可能没有这张表/这列，探过再改，不硬炸）。
    if (oldVersion < 2) {
      final tableInfo = await db.rawQuery('PRAGMA table_info($tableItems)');
      final hasPhoto =
          tableInfo.any((c) => c['name'] == 'photo_path');
      if (tableInfo.isNotEmpty && !hasPhoto) {
        await db.execute('ALTER TABLE $tableItems ADD COLUMN photo_path TEXT');
      }
    }
  }

  // ---------- 位置（独立树，三层封顶：如 床 → 第二层 → 左格） ----------

  /// 新增位置节点（顶 parent_id=null；下层挂上层）。
  Future<int> addLocation(String name, {int? parentId}) async {
    final db = await open();
    if (name.trim().isEmpty) {
      throw ArgumentError('位置名称不能为空');
    }
    if (parentId != null) {
      final parent = await db.query(tableLocations,
          where: 'id = ?', whereArgs: <Object?>[parentId], limit: 1);
      if (parent.isEmpty || (parent.first['is_deleted'] as int) == 1) {
        throw ArgumentError('上级位置不存在或已删除');
      }
    }
    return db.insert(tableLocations, <String, Object?>{
      'name': name.trim(),
      'parent_id': parentId,
      'is_deleted': 0,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// 编辑位置名称。
  Future<void> updateLocationName(int id, String name) async {
    final db = await open();
    if (name.trim().isEmpty) {
      throw ArgumentError('位置名称不能为空');
    }
    await db.update(tableLocations, <String, Object?>{'name': name.trim()},
        where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 软删位置：有子节点或挂有床品时拒绝（先清空再删）。
  Future<void> deleteLocation(int id) async {
    final db = await open();
    final children = await db.query(tableLocations,
        where: 'parent_id = ? AND is_deleted = 0',
        whereArgs: <Object?>[id], limit: 1);
    if (children.isNotEmpty) {
      throw ArgumentError('该位置下还有子位置，先处理子位置再删除');
    }
    final items = await db.query(tableItems,
        where: 'location_id = ? AND is_deleted = 0',
        whereArgs: <Object?>[id], limit: 1);
    if (items.isNotEmpty) {
      throw ArgumentError('该位置下还有床品，先移走床品再删除');
    }
    await db.update(tableLocations,
        <String, Object?>{'is_deleted': 1, 'deleted_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 全部未删位置。
  Future<List<Map<String, Object?>>> allLocations() async {
    final db = await open();
    return db.query(tableLocations,
        where: 'is_deleted = 0', orderBy: 'created_at ASC, id ASC');
  }

  // ---------- 床品条目 ----------

  /// 新增床品。校验：品类/季节白名单、位置存在。照片可选（相对文件名）。
  Future<int> addItem({
    required String name,
    required String category,
    required String season,
    int? locationId,
    String? photoPath,
  }) async {
    final db = await open();
    if (name.trim().isEmpty) throw ArgumentError('名称不能为空');
    if (!categories.contains(category)) {
      throw ArgumentError('未知品类：$category');
    }
    if (!seasons.contains(season)) throw ArgumentError('未知季节：$season');
    if (locationId != null) {
      final loc = await db.query(tableLocations,
          where: 'id = ?', whereArgs: <Object?>[locationId], limit: 1);
      if (loc.isEmpty || (loc.first['is_deleted'] as int) == 1) {
        throw ArgumentError('位置不存在或已删除');
      }
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    return db.insert(tableItems, <String, Object?>{
      'name': name.trim(),
      'category': category,
      'season': season,
      'location_id': locationId,
      'photo_path': photoPath,
      'status': statusClean,
      'status_changed_at': now,
      'last_used_at': null,
      'is_deleted': 0,
      'deleted_at': null,
      'created_at': now,
      'updated_at': now,
    });
  }

  /// 编辑床品（+44 返工②同款教训：建完必须能改，不留孤儿方法）。
  /// 不改状态，改状态走 [setItemStatus]——流转记录不丢。
  /// photoPath 一并写入（表单恒传当前值：没选=清空，选了=落新值）。
  Future<void> updateItem(int id, {
    required String name,
    required String category,
    required String season,
    int? locationId,
    String? photoPath,
  }) async {
    final db = await open();
    if (name.trim().isEmpty) throw ArgumentError('名称不能为空');
    if (!categories.contains(category)) {
      throw ArgumentError('未知品类：$category');
    }
    if (!seasons.contains(season)) throw ArgumentError('未知季节：$season');
    await db.update(tableItems, <String, Object?>{
      'name': name.trim(),
      'category': category,
      'season': season,
      'location_id': locationId,
      'photo_path': photoPath,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 状态切换（底层四态）。每次切换刷新 status_changed_at（催办计时起点）。
  /// 红线：不自动算状态——只在此显式写口改。
  Future<void> setItemStatus(int id, String status) async {
    if (status != statusClean &&
        status != statusDrying &&
        status != statusCare &&
        status != statusWashed) {
      throw ArgumentError('未知状态：$status');
    }
    final db = await open();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(tableItems, <String, Object?>{
      'status': status,
      'status_changed_at': now,
      'updated_at': now,
    }, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 软删床品。
  Future<void> deleteItem(int id) async {
    final db = await open();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(tableItems,
        <String, Object?>{'is_deleted': 1, 'deleted_at': now, 'updated_at': now},
        where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 单件查询（详情/编辑回填）。
  Future<Map<String, Object?>?> itemById(int id) async {
    final db = await open();
    final rows = await db.query(tableItems,
        where: 'id = ? AND is_deleted = 0', whereArgs: <Object?>[id], limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  /// 筛选查询（AND 组合；纯本地全量）。
  Future<List<Map<String, Object?>>> items({
    String? category,
    String? season,
    String? status,
    String? keyword,
  }) async {
    final db = await open();
    final where = <String>['is_deleted = 0'];
    final args = <Object?>[];
    if (category != null) {
      where.add('category = ?');
      args.add(category);
    }
    if (season != null) {
      where.add('(season = ? OR season = ?)');
      args..add(season)..add('all');
    }
    if (status != null) {
      where.add('status = ?');
      args.add(status);
    }
    if (keyword != null && keyword.trim().isNotEmpty) {
      where.add('name LIKE ?');
      args.add('%${keyword.trim()}%');
    }
    return db.query(tableItems,
        where: where.join(' AND '),
        whereArgs: args,
        orderBy: 'updated_at DESC, id DESC');
  }

  /// 记录使用（显式动作，PM 第五条口径「久未用按床品最近一次使用日期
  /// 算」）：晾晒完铺回床上/换洗完点「记一次使用」→ last_used_at = now。
  /// **不自动算**（红线：使用时间是用户显式动作，不是系统归类）。
  Future<void> markUsed(int id) async {
    final db = await open();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(tableItems, <String, Object?>{
      'last_used_at': now,
      'updated_at': now,
    }, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 久未用查询（PM 第五条口径：按最近一次使用日期算，90 天）：
  /// clean 且超过 [days] 天未使用（含从未用过且创建超 [days] 天）。
  Future<List<Map<String, Object?>>> staleItems({int days = staleDays}) async {
    final db = await open();
    final threshold =
        DateTime.now().millisecondsSinceEpoch - days * 24 * 60 * 60 * 1000;
    return db.query(tableItems,
        where: 'is_deleted = 0 AND status = ? AND '
            '((last_used_at IS NOT NULL AND last_used_at <= ?) OR '
            ' (last_used_at IS NULL AND created_at <= ?))',
        whereArgs: <Object?>[statusClean, threshold, threshold],
        orderBy: 'last_used_at ASC, id ASC');
  }

  /// 久未用阈值（天）：clean 且超 90 天未用（含从未用且创建超 90 天）
  /// 计入「久未用件数」。数据概况床品段同口径（PM 第五条）。
  static const int staleDays = 90;

  /// 催办查询：待洗（care）且距今超过 [days] 天（默认 3，PM 口径）。
  /// 按等待时长正序（等最久的排最前）。
  Future<List<Map<String, Object?>>> careItemsOverDays({int days = careUrgeDays}) async {
    final db = await open();
    final threshold =
        DateTime.now().millisecondsSinceEpoch - days * 24 * 60 * 60 * 1000;
    return db.query(tableItems,
        where: 'is_deleted = 0 AND status = ? AND status_changed_at <= ?',
        whereArgs: <Object?>[statusCare, threshold],
        orderBy: 'status_changed_at ASC, id ASC');
  }

  /// 换季提醒查询：非当季且干净在柜的件数（只提醒，不动数据）。
  Future<int> offSeasonCleanCount(String season) async {
    final db = await open();
    final rows = await db.rawQuery(
        'SELECT COUNT(*) AS c FROM $tableItems '
        'WHERE is_deleted = 0 AND status = ? AND season = ? AND season != ?',
        <Object?>[statusClean, season, 'all']);
    return (rows.first['c'] as int?) ?? 0;
  }

  /// 按品类统计（未删条目数）。
  Future<Map<String, int>> countByCategory() async {
    final db = await open();
    final rows = await db.rawQuery(
        'SELECT category, COUNT(*) AS c FROM $tableItems '
        'WHERE is_deleted = 0 GROUP BY category');
    return <String, int>{
      for (final r in rows) r['category'] as String: r['c'] as int,
    };
  }

  /// 按季节统计（未删条目数）。
  Future<Map<String, int>> countBySeason() async {
    final db = await open();
    final rows = await db.rawQuery(
        'SELECT season, COUNT(*) AS c FROM $tableItems '
        'WHERE is_deleted = 0 GROUP BY season');
    return <String, int>{
      for (final r in rows) r['season'] as String: r['c'] as int,
    };
  }

  /// 未删床品总数。
  Future<int> totalCount() async {
    final db = await open();
    final rows = await db.rawQuery(
        'SELECT COUNT(*) AS c FROM $tableItems WHERE is_deleted = 0');
    return (rows.first['c'] as int?) ?? 0;
  }

  // ---------- 备份 / 恢复（全系统备份 bedding 分区用） ----------

  /// 导出 bedding 分区（两表全量行含软删，保证还原保真）。
  Future<Map<String, Object?>> exportBackup() async {
    final db = await open();
    return <String, Object?>{
      'app': 'home_inventory',
      'domain': 'bedding',
      'kind': 'bedding',
      'schemaVersion': version,
      tableLocations: await db.query(tableLocations, orderBy: 'id ASC'),
      tableItems: await db.query(tableItems, orderBy: 'id ASC'),
    };
  }

  /// 恢复 bedding 分区（先校验、事务内全量清空重插）。
  /// 版本过高抛 ArgumentError（旧版 app 恢复新备份走「明确提示升级、不炸」链）。
  Future<void> restoreBackup(Map<String, Object?> backup) async {
    final sv = (backup['schemaVersion'] as num?)?.toInt();
    if (backup['kind'] != 'bedding') {
      throw ArgumentError('备份分区类型不符：${backup['kind']}');
    }
    if (sv == null || sv > version) {
      throw ArgumentError('备份版本过高（$sv），请先升级 app');
    }
    if (sv <= 0) throw ArgumentError('备份 schemaVersion 非法：$sv');
    final db = await open();
    await db.transaction((txn) async {
      await txn.delete(tableItems);
      await txn.delete(tableLocations);
      for (final table in <String>[tableLocations, tableItems]) {
        final rows = (backup[table] as List<Object?>?) ?? <Object?>[];
        for (final row in rows) {
          await txn.insert(table, (row as Map<Object?, Object?>)
              .map<String, Object?>((k, v) => MapEntry(k as String, v)));
        }
      }
    });
  }
}
