import 'package:sqflite/sqflite.dart';

/// V4.4.3（+42 衣橱模块）：衣橱数据库（`wardrobe.db`）。
///
/// **独立物理分库、独立表集**——与生活/工作仓储账（`InventoryDatabase`）、
/// 知识库（`KnowledgeDatabase`）完全不同的领域：衣橱四类（衣服/鞋/包/配饰）、
/// **独立位置体系**（衣柜/鞋柜/包柜-层-格，不跟仓储共用位置数据）、
/// 状态管理（干净/待洗·待擦·待理·待护/已洗未收）、搭配组合。
/// PM 回执红线：「独立模块，数据不进仓储」——所以单独一类、单独一库。
///
/// ## schema（wardrobe.db 专用，schemaVersion=1）
///
/// **首次建库直接建到 1**（参照 KnowledgeDatabase 先例：全新库不做历史
/// 迁移链，onCreate 直建最新版）。生活/工作两库维持 v14、知识库维持 v16，
/// 本版不动它们任何表。
///
/// ## 表（4 张）
///
/// * `wardrobe_locations` —— 独立位置树（自引用 parent_id，三层封顶：
///   柜 → 层 → 格），**与仓储 locations 完全隔离**。
/// * `wardrobe_items` —— 衣橱物品（名称/照片路径可空/品类/季节/颜色/
///   风格/场合/位置/状态/最近使用）。`category` 存细类
///   （top/bottom/outer/dress/shoes/bag/accessory），展示按
///   `WardrobeCatalog` 映射大类（衣服/鞋/包/配饰）。
/// * `wardrobe_outfits` / `wardrobe_outfit_items` —— 搭配与明细（多对多）。
///   明细行不软删，随搭配软删；查询 JOIN outfits 过滤 is_deleted=0，
///   恢复搭配后明细自动接回（knowledge_links 同款口径）。
///
/// ## 状态口径（底层统一存、展示按品类映射）
///
/// `status` 只有三个底层值：`clean`（干净）/ `care`（待洗·待擦·待理·
/// 待护，按品类映射文案）/ `washed`（已洗未收）。状态变更记录
/// `status_changed_at`——催办（生活区概览）= care 状态且距今超 3 天，
/// 纯本地计算。「标记今天穿这套」= 套内每件转 care + 记 last_used_at。
///
/// ## 软删口径（沿用 V4.1.7）
///
/// 删除 = 软删（is_deleted=1 + deleted_at），不物理清除；软删条目不进
/// 列表/统计/推荐/催办；全系统备份照常带走（可回溯）；恢复 = 完整还原。
class WardrobeDatabase {
  WardrobeDatabase({DatabaseFactory? injectedFactory, String? injectedPath})
      : _injectedFactory = injectedFactory,
        _injectedPath = injectedPath;

  final DatabaseFactory? _injectedFactory;
  final String? _injectedPath;

  /// wardrobe.db 专用 schema 版本（分域版本号独立演进）。
  static const int version = 1;

  /// 库文件名（ wardrobe 域不入 [InventoryDomain] 枚举——顶栏分段是
  /// `InventoryDomain.values` 注册表驱动，加枚举值会自动多出第五栏；
  /// 衣橱入口定案=生活区底栏占位转正，所以库文件名在此常量声明）。
  static const String fileName = 'wardrobe.db';

  // ---------- 品类/季节/场合/状态 常量（底层统一存） ----------

  /// 品类**五类平级**（+44 返工，PM 口径）：衣服/鞋/帽子/包/配饰，
  /// 无二级子类（推翻 +43 两级录入与「套装」细类口径）。新录入只写五类值。
  static const List<String> categories = <String>[
    'clothes', 'shoes', 'hat', 'bag', 'accessory',
  ];

  /// 衣服细类白名单（旧细类 +42/+43 + V4.5.2/+51 新增内衣/袜子/内搭）：
  /// **兼容白名单**——旧数据行不改库，展示/状态/推荐/统计前经
  /// WardrobeCatalog.normalizeCategory 归一。
  ///
  /// **V4.5.3（+52）修复漏接线**：+51 给录入 UI 加了五个新细类 chip
  /// （WardrobeCatalog.clothesSubCategories），却漏扩本白名单，导致
  /// 「下装内搭」等新增值点保存被 addItem/updateItem 以「未知品类」拒绝。
  /// 本列表字面必须与 WardrobeCatalog.clothesSubCategories **完全一致**，
  /// 两处由 v76 源码级锁钉同源；改子类时两处同改（database 不能反向
  /// import catalog——catalog 已 import database，反向会循环依赖）。
  static const List<String> legacyCategories = <String>[
    'top', 'bottom', 'outer', 'dress', 'suit',
    // +51 新增五个衣服细类（录入 UI 可产生，必须放行保存/备份校验）。
    'top_underwear', 'bottom_underwear', 'socks',
    'top_inner', 'bottom_inner',
  ];

  /// 备份完整性校验白名单 = 五类 + 旧细类（旧备份/旧数据都能过校验）。
  static List<String> get validCategoryValues =>
      <String>[...categories, ...legacyCategories];

  /// 季节：春/夏/秋/冬/四季通用。
  static const List<String> seasons = <String>[
    'spring', 'summer', 'autumn', 'winter', 'all',
  ];

  /// 场合：日常/通勤/正式/运动/居家。
  static const List<String> occasions = <String>[
    'daily', 'commute', 'formal', 'sport', 'home',
  ];

  /// 状态底层值：干净 / 待处理（待洗·待擦·待理·待护） / 已洗未收。
  static const String statusClean = 'clean';
  static const String statusCare = 'care';
  static const String statusWashed = 'washed';

  /// 催办阈值（天）：care 状态超过 3 天进生活区概览催办。
  static const int careUrgeDays = 3;

  /// 久未用阈值（天）：clean 且超 90 天未用（含从未用过且创建超 90 天）
  /// 计入「久未用件数」。数据概况页同口径。
  static const int staleDays = 90;

  Database? _db;

  DatabaseFactory get _factory => _injectedFactory ?? databaseFactory;

  Future<String> _resolvePath() async {
    final injected = _injectedPath;
    if (injected != null) return injected;
    return _joinPath(await getDatabasesPath(), fileName);
  }

  /// sqflite 的 path join（避免直接依赖 path 包，走 sqflite 自带）。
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

  static const String tableLocations = 'wardrobe_locations';
  static const String tableItems = 'wardrobe_items';
  static const String tableOutfits = 'wardrobe_outfits';
  static const String tableOutfitItems = 'wardrobe_outfit_items';

  // ---------- 建表 / 迁移 ----------

  Future<void> _onCreate(Database db, int newVersion) async {
    await db.execute('CREATE TABLE IF NOT EXISTS $tableLocations ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'name TEXT NOT NULL, '
        'parent_id INTEGER, '
        'is_deleted INTEGER NOT NULL DEFAULT 0, '
        'deleted_at INTEGER, '
        'created_at INTEGER NOT NULL)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_wloc_parent '
        'ON $tableLocations(parent_id)');
    await db.execute('CREATE TABLE IF NOT EXISTS $tableItems ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'name TEXT NOT NULL, '
        'photo_path TEXT, '
        'category TEXT NOT NULL, '
        'season TEXT NOT NULL, '
        'color TEXT NOT NULL DEFAULT \'\', '
        'style TEXT NOT NULL DEFAULT \'\', '
        'occasion TEXT NOT NULL DEFAULT \'daily\', '
        'location_id INTEGER, '
        'status TEXT NOT NULL, '
        'status_changed_at INTEGER NOT NULL, '
        'last_used_at INTEGER, '
        'is_deleted INTEGER NOT NULL DEFAULT 0, '
        'deleted_at INTEGER, '
        'created_at INTEGER NOT NULL, '
        'updated_at INTEGER NOT NULL)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_witem_category '
        'ON $tableItems(category, is_deleted)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_witem_status '
        'ON $tableItems(status, is_deleted)');
    await db.execute('CREATE TABLE IF NOT EXISTS $tableOutfits ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'name TEXT NOT NULL, '
        'is_deleted INTEGER NOT NULL DEFAULT 0, '
        'deleted_at INTEGER, '
        'created_at INTEGER NOT NULL)');
    await db.execute('CREATE TABLE IF NOT EXISTS $tableOutfitItems ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'outfit_id INTEGER NOT NULL, '
        'item_id INTEGER NOT NULL)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_woitem_outfit '
        'ON $tableOutfitItems(outfit_id)');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    // wardrobe.db 首版即 1；后续版本在此逐版追加（迁移前探表，沿用 V3.11 模式）。
  }

  // ---------- 位置（独立树：柜 → 层 → 格，三层封顶） ----------

  /// 新增位置节点（柜 parent_id=null；层/格挂上层）。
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

  /// 软删位置：只软删该节点自己；有子节点或挂有物品时拒绝（先清空再删），
  /// 避免「删了柜、层和物品还挂着悬空 id」。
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
      throw ArgumentError('该位置下还有物品，先移走物品再删除');
    }
    await db.update(tableLocations,
        <String, Object?>{'is_deleted': 1, 'deleted_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 全部未删位置（App 内组装树；前端按 parent_id 归层）。
  Future<List<Map<String, Object?>>> allLocations() async {
    final db = await open();
    return db.query(tableLocations,
        where: 'is_deleted = 0', orderBy: 'created_at ASC, id ASC');
  }

  // ---------- 物品 ----------

  /// 新增物品。校验：品类/季节/场合白名单、状态合法。
  Future<int> addItem({
    required String name,
    required String category,
    required String season,
    String color = '',
    String style = '',
    String occasion = 'daily',
    String? photoPath,
    int? locationId,
  }) async {
    final db = await open();
    if (name.trim().isEmpty) throw ArgumentError('名称不能为空');
    // 白名单=五类+衣服细类并集（旧细类行不改库可编辑；+52 起新录入的
    // 内衣/袜子/内搭细类也在 whitelist 内，不再误报「未知品类」）。
    if (!validCategoryValues.contains(category)) {
      throw ArgumentError('未知品类：$category');
    }
    if (!seasons.contains(season)) throw ArgumentError('未知季节：$season');
    if (!occasions.contains(occasion)) {
      throw ArgumentError('未知场合：$occasion');
    }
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
      'photo_path': photoPath,
      'category': category,
      'season': season,
      'color': color.trim(),
      'style': style.trim(),
      'occasion': occasion,
      'location_id': locationId,
      'status': statusClean,
      'status_changed_at': now,
      'last_used_at': null,
      'is_deleted': 0,
      'deleted_at': null,
      'created_at': now,
      'updated_at': now,
    });
  }

  /// 编辑物品基础信息（不改状态，改状态走 [setItemStatus]）。
  Future<void> updateItem(int id, {
    required String name,
    required String category,
    required String season,
    String color = '',
    String style = '',
    String occasion = 'daily',
    String? photoPath,
    int? locationId,
  }) async {
    final db = await open();
    if (name.trim().isEmpty) throw ArgumentError('名称不能为空');
    // +52：同 addItem，白名单=五类+衣服细类并集（含 +51 五个新细类）。
    if (!validCategoryValues.contains(category)) {
      throw ArgumentError('未知品类：$category');
    }
    if (!seasons.contains(season)) throw ArgumentError('未知季节：$season');
    if (!occasions.contains(occasion)) {
      throw ArgumentError('未知场合：$occasion');
    }
    await db.update(tableItems, <String, Object?>{
      'name': name.trim(),
      'photo_path': photoPath,
      'category': category,
      'season': season,
      'color': color.trim(),
      'style': style.trim(),
      'occasion': occasion,
      'location_id': locationId,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 状态切换（底层三态）：干净 / 待处理 / 已洗未收。
  /// 每次切换刷新 status_changed_at（催办「第 N 天」的计时起点）。
  /// 红线：不自动算状态——只在此显式写口改。
  Future<void> setItemStatus(int id, String status) async {
    if (status != statusClean && status != statusCare && status != statusWashed) {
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

  /// 记录使用（「今天穿这套」逐件调用）：last_used_at = now。
  Future<void> markUsed(int id) async {
    final db = await open();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(tableItems, <String, Object?>{
      'last_used_at': now,
      'updated_at': now,
    }, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 软删物品。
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

  /// 筛选查询（全部可选条件，AND 组合；纯本地全量，无分页截断——
  /// 衣橱量级个人衣橱几百件，一次取齐）。
  Future<List<Map<String, Object?>>> items({
    String? category,
    String? season,
    String? occasion,
    String? status,
    String? color,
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
    if (occasion != null) {
      where.add('occasion = ?');
      args.add(occasion);
    }
    if (status != null) {
      where.add('status = ?');
      args.add(status);
    }
    if (color != null && color.isNotEmpty) {
      where.add('color LIKE ?');
      args.add('%$color%');
    }
    if (keyword != null && keyword.trim().isNotEmpty) {
      where.add('(name LIKE ? OR color LIKE ? OR style LIKE ?)');
      final k = '%${keyword.trim()}%';
      args..add(k)..add(k)..add(k);
    }
    return db.query(tableItems,
        where: where.join(' AND '),
        whereArgs: args,
        orderBy: 'updated_at DESC, id DESC');
  }

  /// 催办查询：care 状态且距今超过 [days] 天（默认 3，PM 回执口径）。
  /// 返回按等待时长倒序（等最久的排最前）。
  Future<List<Map<String, Object?>>> careItemsOverDays({int days = careUrgeDays}) async {
    final db = await open();
    final threshold =
        DateTime.now().millisecondsSinceEpoch - days * 24 * 60 * 60 * 1000;
    return db.query(tableItems,
        where: 'is_deleted = 0 AND status = ? AND status_changed_at <= ?',
        whereArgs: <Object?>[statusCare, threshold],
        orderBy: 'status_changed_at ASC, id ASC');
  }

  /// 久未用查询：clean 且超过 [days] 天未使用
  /// （含从未用过且创建超 [days] 天）。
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

  /// 未删物品总数。
  Future<int> totalCount() async {
    final db = await open();
    final rows = await db.rawQuery(
        'SELECT COUNT(*) AS c FROM $tableItems WHERE is_deleted = 0');
    return (rows.first['c'] as int?) ?? 0;
  }

  // ---------- 搭配 ----------

  /// 新增搭配（含明细；明细必须≥1 件，品类任意组合）。
  Future<int> addOutfit(String name, List<int> itemIds) async {
    final db = await open();
    if (name.trim().isEmpty) throw ArgumentError('搭配名称不能为空');
    if (itemIds.isEmpty) throw ArgumentError('搭配至少要有一件物品');
    final now = DateTime.now().millisecondsSinceEpoch;
    return db.transaction<int>((txn) async {
      final outfitId = await txn.insert(tableOutfits, <String, Object?>{
        'name': name.trim(),
        'is_deleted': 0,
        'deleted_at': null,
        'created_at': now,
      });
      for (final itemId in itemIds) {
        await txn.insert(tableOutfitItems, <String, Object?>{
          'outfit_id': outfitId,
          'item_id': itemId,
        });
      }
      return outfitId;
    });
  }

  /// 编辑搭配（全量替换明细行）。
  Future<void> updateOutfit(int id, String name, List<int> itemIds) async {
    final db = await open();
    if (name.trim().isEmpty) throw ArgumentError('搭配名称不能为空');
    if (itemIds.isEmpty) throw ArgumentError('搭配至少要有一件物品');
    await db.transaction((txn) async {
      await txn.update(tableOutfits, <String, Object?>{'name': name.trim()},
          where: 'id = ?', whereArgs: <Object?>[id]);
      await txn.delete(tableOutfitItems,
          where: 'outfit_id = ?', whereArgs: <Object?>[id]);
      for (final itemId in itemIds) {
        await txn.insert(tableOutfitItems, <String, Object?>{
          'outfit_id': id,
          'item_id': itemId,
        });
      }
    });
  }

  /// 软删搭配（明细行不动，查询 JOIN 过滤，恢复后自动接回）。
  Future<void> deleteOutfit(int id) async {
    final db = await open();
    await db.update(tableOutfits,
        <String, Object?>{'is_deleted': 1, 'deleted_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 全部未删搭配（含每套明细行数，JOIN 统计）。
  Future<List<Map<String, Object?>>> outfits() async {
    final db = await open();
    return db.rawQuery(
        'SELECT o.id, o.name, o.created_at, COUNT(oi.item_id) AS piece_count '
        'FROM $tableOutfits o '
        'LEFT JOIN $tableOutfitItems oi ON oi.outfit_id = o.id '
        'WHERE o.is_deleted = 0 '
        'GROUP BY o.id ORDER BY o.created_at DESC, o.id DESC');
  }

  /// 搭配明细（JOIN items 带全字段；软删物品与**软删搭配**都不出现）。
  Future<List<Map<String, Object?>>> outfitItemsOf(int outfitId) async {
    final db = await open();
    return db.rawQuery(
        'SELECT i.* FROM $tableOutfitItems oi '
        'JOIN $tableItems i ON i.id = oi.item_id '
        'JOIN $tableOutfits o ON o.id = oi.outfit_id '
        'WHERE oi.outfit_id = ? AND o.is_deleted = 0 AND i.is_deleted = 0 '
        'ORDER BY oi.id ASC',
        <Object?>[outfitId]);
  }

  // ---------- 备份 / 恢复（全系统备份 wardrobe 分区用） ----------

  /// 导出 wardrobe 分区（四表全量行含软删，保证还原保真）。
  /// `domain` 字段与全系统备份逐分区「归属一致」校验对齐。
  Future<Map<String, Object?>> exportBackup() async {
    final db = await open();
    return <String, Object?>{
      'app': 'home_inventory',
      'domain': 'wardrobe',
      'kind': 'wardrobe',
      'schemaVersion': version,
      tableLocations: await db.query(tableLocations, orderBy: 'id ASC'),
      tableItems: await db.query(tableItems, orderBy: 'id ASC'),
      tableOutfits: await db.query(tableOutfits, orderBy: 'id ASC'),
      tableOutfitItems: await db.query(tableOutfitItems, orderBy: 'id ASC'),
    };
  }

  /// 恢复 wardrobe 分区（先整包校验、事务内全量清空重插）。
  /// 版本过高抛 ArgumentError（旧版 app 恢复新备份走「明确提示升级、不炸」链）。
  Future<void> restoreBackup(Map<String, Object?> backup) async {
    final sv = (backup['schemaVersion'] as num?)?.toInt();
    if (backup['kind'] != 'wardrobe') {
      throw ArgumentError('备份分区类型不符：${backup['kind']}');
    }
    if (sv == null || sv > version) {
      throw ArgumentError('备份版本过高（$sv），请先升级 app');
    }
    if (sv <= 0) throw ArgumentError('备份 schemaVersion 非法：$sv');
    final db = await open();
    await db.transaction((txn) async {
      // 明细先清（无外键约束环境保持插入顺序可预期）。
      await txn.delete(tableOutfitItems);
      await txn.delete(tableOutfits);
      await txn.delete(tableItems);
      await txn.delete(tableLocations);
      for (final table in <String>[
        tableLocations,
        tableItems,
        tableOutfits,
        tableOutfitItems,
      ]) {
        final rows = (backup[table] as List<Object?>?) ?? <Object?>[];
        for (final row in rows) {
          await txn.insert(table, (row as Map<Object?, Object?>)
              .map<String, Object?>((k, v) => MapEntry(k as String, v)));
        }
      }
    });
  }
}
