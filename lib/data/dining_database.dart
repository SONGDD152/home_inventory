import 'package:sqflite/sqflite.dart';

/// V4.4.5（+44 餐饮模块）：餐饮数据库（`dining.db`）。
///
/// **独立物理分库、独立表集**——与衣橱/床品/仓储账/知识库完全隔离
/// （PM 第三部分红线：「独立库不进仓储，不跨域混写」）。
///
/// ## schema（dining.db 专用，schemaVersion=1，四表）
///
/// * `dining_recipes` —— 菜谱（**静态数据，无状态流转**）：菜名/照片/
///   食材清单 JSON（[{名称,用量}]）/做法步骤/口味/难度/耗时/菜系/
///   所需厨具 id JSON（从厨具管理勾选）。
/// * `dining_ingredients` —— 食材库：名称/照片/品类八类/数量+单位/
///   过期日期（**手动录**）/存放位置（自由文本）。状态：`ample`（充足）/
///   `out`（已用完）；**临期=过期日期 3 天内（由手动日期推导展示，
///   催办走 DiningReminderSource），不是第三种存储状态**（红线：不自动
///   归类——临期是可解释的日期比较，不是系统改状态）。
///   「加量必须改过期日期」→ [updateItemStock] 强制带 expireAt。
/// * `dining_tools` —— 厨具：名称/品类五类/位置（自由文本，常用
///   厨房-柜-层/灶台/抽屉/挂钩）/状态五态（干净/待洗/已洗未收/
///   损坏待修/待采买）+ status_changed_at（催办计时起点）。
/// * `dining_meals` —— 今日饮食记录（**餐次随手记，不限顿数**）：
///   日期（本地日 0 点 ms）/餐次（早/午/晚/加餐，自由记）/
///   菜谱 id（可空）+ 菜名快照/份量/照片/备注/状态（待做/已吃）。
///
/// ## 软删口径（沿用 V4.1.7）
///
/// 删除 = 软删（is_deleted=1 + deleted_at）；软删条目不进列表/统计/
/// 推荐/催办；全系统备份照常带走；恢复 = 完整还原。
class DiningDatabase {
  DiningDatabase({DatabaseFactory? injectedFactory, String? injectedPath})
      : _injectedFactory = injectedFactory,
        _injectedPath = injectedPath;

  final DatabaseFactory? _injectedFactory;
  final String? _injectedPath;

  /// dining.db 专用 schema 版本（分域版本号独立演进）。
  /// V4.4.9（+48）：v2 = 位置表（dining_locations）+ 食材/厨具 location_id。
  /// V4.5.4（+53）：v2→v3 给厨具表加 photo_path（菜谱/食材早有列，
  /// 但五个录入表单只有餐次有照片入口；本版把四个表单补齐）。
  static const int version = 3;

  /// 库文件名（dining 域不入 [InventoryDomain] 枚举、不注册 hub，
  /// 与 wardrobe/bedding 同口径）。
  static const String fileName = 'dining.db';

  // ---------- 品类/状态 常量 ----------

  /// 食材品类八类（PM 口径）。
  static const List<String> ingredientCategories = <String>[
    'vegetable', 'fruit', 'meat', 'seafood', 'dairy', 'condiment',
    'dried', 'other',
  ];

  /// 食材状态（存储两态；临期由过期日期推导展示+催办）。
  static const String ingAmple = 'ample';
  static const String ingOut = 'out';

  /// 厨具品类五类（PM 口径）。
  static const List<String> toolCategories = <String>[
    'pot', 'knife', 'appliance', 'tableware', 'other',
  ];

  /// 厨具状态五态（PM 口径）。
  static const String toolClean = 'clean';
  static const String toolWashing = 'washing';
  static const String toolWashed = 'washed';
  static const String toolBroken = 'broken';
  static const String toolBuy = 'buy';

  /// 催办阈值：待洗超 1 天；损坏待修/待采买超 3 天（PM 口径）。
  static const int washingUrgeDays = 1;
  static const int brokenUrgeDays = 3;
  static const int buyUrgeDays = 3;

  /// 食材临期阈值（天）：过期日期在 3 天内（含当天）为临期。
  static const int expireSoonDays = 3;

  /// 口味固定项（+自定义手动输入）：辣/甜/咸/清淡/酸。
  static const List<String> tastes = <String>['辣', '甜', '咸', '清淡', '酸'];

  /// 餐次固定项（随手记不限顿数：早/午/晚/加餐）。
  static const List<String> mealTypes = <String>['早餐', '午餐', '晚餐', '加餐'];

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

  Future<void> reopen() async {
    await close();
    await open();
  }

  // ---------- 表名常量 ----------

  static const String tableRecipes = 'dining_recipes';
  static const String tableIngredients = 'dining_ingredients';
  static const String tableTools = 'dining_tools';
  static const String tableMeals = 'dining_meals';

  /// V4.4.9（+48）：位置表（食材/厨具共用一个位置体系）。
  static const String tableLocations = 'dining_locations';

  /// 五表固定顺序（备份/恢复/行数统计共用；外键先主后从：
  /// 位置 → 菜谱 → 食材 → 厨具 → 餐食记录）。
  static const List<String> tablesInBackupOrder = <String>[
    tableLocations,
    tableRecipes,
    tableIngredients,
    tableTools,
    tableMeals,
  ];

  // ---------- 建表 ----------

  Future<void> _onCreate(Database db, int newVersion) async {
    // V4.4.9（+48）：位置表（结构同 bedding_locations：自由名称+可选上级）。
    await db.execute('CREATE TABLE IF NOT EXISTS $tableLocations ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'name TEXT NOT NULL, '
        'parent_id INTEGER, '
        'is_deleted INTEGER NOT NULL DEFAULT 0, '
        'deleted_at INTEGER, '
        'created_at INTEGER NOT NULL)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_dloc_parent '
        'ON $tableLocations(parent_id)');
    await db.execute('CREATE TABLE IF NOT EXISTS $tableRecipes ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'name TEXT NOT NULL, '
        'photo_path TEXT, '
        'ingredients_json TEXT NOT NULL DEFAULT \'[]\', '
        'steps TEXT NOT NULL DEFAULT \'\', '
        'taste TEXT NOT NULL DEFAULT \'\', '
        'difficulty TEXT NOT NULL DEFAULT \'\', '
        'minutes INTEGER, '
        'cuisine TEXT NOT NULL DEFAULT \'\', '
        'tool_ids_json TEXT NOT NULL DEFAULT \'[]\', '
        'is_deleted INTEGER NOT NULL DEFAULT 0, '
        'deleted_at INTEGER, '
        'created_at INTEGER NOT NULL, '
        'updated_at INTEGER NOT NULL)');
    await db.execute('CREATE TABLE IF NOT EXISTS $tableIngredients ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'name TEXT NOT NULL, '
        'photo_path TEXT, '
        'category TEXT NOT NULL, '
        'quantity REAL NOT NULL DEFAULT 0, '
        'unit TEXT NOT NULL DEFAULT \'\', '
        'expire_at INTEGER, '
        'location TEXT NOT NULL DEFAULT \'\', '
        'location_id INTEGER, '
        'status TEXT NOT NULL, '
        'is_deleted INTEGER NOT NULL DEFAULT 0, '
        'deleted_at INTEGER, '
        'created_at INTEGER NOT NULL, '
        'updated_at INTEGER NOT NULL)');
    await db.execute('CREATE TABLE IF NOT EXISTS $tableTools ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'name TEXT NOT NULL, '
        'photo_path TEXT, '
        'category TEXT NOT NULL, '
        'location TEXT NOT NULL DEFAULT \'\', '
        'location_id INTEGER, '
        'status TEXT NOT NULL, '
        'status_changed_at INTEGER NOT NULL, '
        'is_deleted INTEGER NOT NULL DEFAULT 0, '
        'deleted_at INTEGER, '
        'created_at INTEGER NOT NULL, '
        'updated_at INTEGER NOT NULL)');
    await db.execute('CREATE TABLE IF NOT EXISTS $tableMeals ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'meal_date INTEGER NOT NULL, '
        'meal_type TEXT NOT NULL, '
        'recipe_id INTEGER, '
        'recipe_name TEXT NOT NULL DEFAULT \'\', '
        'portion TEXT NOT NULL DEFAULT \'\', '
        'photo_path TEXT, '
        'note TEXT NOT NULL DEFAULT \'\', '
        'status TEXT NOT NULL, '
        'is_deleted INTEGER NOT NULL DEFAULT 0, '
        'deleted_at INTEGER, '
        'created_at INTEGER NOT NULL, '
        'updated_at INTEGER NOT NULL)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_dmeal_date '
        'ON $tableMeals(meal_date, is_deleted)');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    // V4.4.9（+48）：v1→v2 位置表 + 食材/厨具 location_id 列。
    // 迁移前探表/探列（V3.11 同款模式：手造 legacy 库不硬炸）。
    if (oldVersion < 2) {
      await db.execute('CREATE TABLE IF NOT EXISTS $tableLocations ('
          'id INTEGER PRIMARY KEY AUTOINCREMENT, '
          'name TEXT NOT NULL, '
          'parent_id INTEGER, '
          'is_deleted INTEGER NOT NULL DEFAULT 0, '
          'deleted_at INTEGER, '
          'created_at INTEGER NOT NULL)');
      for (final table in <String>[tableIngredients, tableTools]) {
        final tableInfo = await db.rawQuery('PRAGMA table_info($table)');
        final hasCol = tableInfo.any((c) => c['name'] == 'location_id');
        if (tableInfo.isNotEmpty && !hasCol) {
          await db.execute('ALTER TABLE $table ADD COLUMN location_id INTEGER');
        }
      }
    }
    // V4.5.4（+53）：v2→v3 厨具照片列（老行 photo_path=NULL，零数据改动)。
    // 迁移前探表：手造极简 legacy 库可能没有这张表，不硬炸（V3.11 同款）。
    if (oldVersion < 3) {
      final tableInfo = await db.rawQuery('PRAGMA table_info($tableTools)');
      final hasCol = tableInfo.any((c) => c['name'] == 'photo_path');
      if (tableInfo.isNotEmpty && !hasCol) {
        await db.execute('ALTER TABLE $tableTools ADD COLUMN photo_path TEXT');
      }
    }
  }

  /// 本地日 0 点（「今日饮食」的日期基准，与产品口径同源）。
  static int todayStart() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day)
        .millisecondsSinceEpoch;
  }

  // ---------- 菜谱（静态数据，无状态流转） ----------

  /// 新增/编辑菜谱共用校验。食材清单/所需厨具以 JSON 串存储（个人量级，
  /// 不做关联表——查询按 LIKE 也能凑合，量小无性能问题）。
  Future<int> addRecipe({
    required String name,
    required List<Map<String, String>> ingredients,
    required List<String> steps,
    String taste = '',
    String difficulty = '',
    int? minutes,
    String cuisine = '',
    String? photoPath,
    List<int> toolIds = const <int>[],
  }) async {
    final db = await open();
    if (name.trim().isEmpty) throw ArgumentError('菜名不能为空');
    final now = DateTime.now().millisecondsSinceEpoch;
    return db.insert(tableRecipes, <String, Object?>{
      'name': name.trim(),
      'photo_path': photoPath,
      'ingredients_json': _encodeIngredients(ingredients),
      'steps': steps.join('\n'),
      'taste': taste,
      'difficulty': difficulty,
      'minutes': minutes,
      'cuisine': cuisine,
      'tool_ids_json': toolIds.join(','),
      'is_deleted': 0,
      'deleted_at': null,
      'created_at': now,
      'updated_at': now,
    });
  }

  /// 编辑菜谱（全字段；静态数据无状态字段，全量更新）。
  Future<void> updateRecipe(int id, {
    required String name,
    required List<Map<String, String>> ingredients,
    required List<String> steps,
    String taste = '',
    String difficulty = '',
    int? minutes,
    String cuisine = '',
    String? photoPath,
    List<int> toolIds = const <int>[],
  }) async {
    final db = await open();
    if (name.trim().isEmpty) throw ArgumentError('菜名不能为空');
    await db.update(tableRecipes, <String, Object?>{
      'name': name.trim(),
      'photo_path': photoPath,
      'ingredients_json': _encodeIngredients(ingredients),
      'steps': steps.join('\n'),
      'taste': taste,
      'difficulty': difficulty,
      'minutes': minutes,
      'cuisine': cuisine,
      'tool_ids_json': toolIds.join(','),
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  Future<void> deleteRecipe(int id) async {
    final db = await open();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(tableRecipes,
        <String, Object?>{'is_deleted': 1, 'deleted_at': now, 'updated_at': now},
        where: 'id = ?', whereArgs: <Object?>[id]);
  }

  Future<Map<String, Object?>?> recipeById(int id) async {
    final db = await open();
    final rows = await db.query(tableRecipes,
        where: 'id = ? AND is_deleted = 0',
        whereArgs: <Object?>[id], limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  /// 全部未删菜谱（纯本地全量）。
  Future<List<Map<String, Object?>>> recipes({String? taste}) async {
    final db = await open();
    final where = <String>['is_deleted = 0'];
    final args = <Object?>[];
    if (taste != null && taste.isNotEmpty) {
      where.add('taste = ?');
      args.add(taste);
    }
    return db.query(tableRecipes,
        where: where.join(' AND '),
        whereArgs: args,
        orderBy: 'updated_at DESC, id DESC');
  }

  Future<int> recipeCount() async {
    final db = await open();
    final rows = await db.rawQuery(
        'SELECT COUNT(*) AS c FROM $tableRecipes WHERE is_deleted = 0');
    return (rows.first['c'] as int?) ?? 0;
  }

  static String _encodeIngredients(
      List<Map<String, String>> ingredients) {
    // 简单稳定编码：名称|用量 组用换行分隔、字段用 | 分隔（不用 JSON
    // 库依赖；名称里禁 | 与换行——录入时替换掉）。
    return ingredients
        .map((m) =>
            '${(m['name'] ?? '').replaceAll('|', '/').replaceAll('\n', ' ')}'
            '|${(m['amount'] ?? '').replaceAll('|', '/').replaceAll('\n', ' ')}')
        .join('\n');
  }

  /// 食材清单解码（存 >0 行即合法）。
  static List<Map<String, String>> decodeIngredients(String raw) {
    if (raw.trim().isEmpty) return <Map<String, String>>[];
    return raw.split('\n').where((l) => l.trim().isNotEmpty).map((l) {
      final parts = l.split('|');
      return <String, String>{
        'name': parts.isNotEmpty ? parts[0] : '',
        'amount': parts.length > 1 ? parts[1] : '',
      };
    }).toList();
  }

  /// 所需厨具 id 解码。
  static List<int> decodeToolIds(String raw) {
    if (raw.trim().isEmpty) return <int>[];
    return raw
        .split(',')
        .map((s) => int.tryParse(s.trim()))
        .whereType<int>()
        .toList();
  }

  // ---------- 位置（V4.4.9 +48：食材/厨具共用；自由名称+可选上级） ----------

  /// 新增位置。名称自由填写（PM 口径「不要限制，自己建名称」）。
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

  /// 软删位置：有子位置或挂有食材/厨具时拒绝（先清空再删）。
  Future<void> deleteLocation(int id) async {
    final db = await open();
    final children = await db.query(tableLocations,
        where: 'parent_id = ? AND is_deleted = 0',
        whereArgs: <Object?>[id], limit: 1);
    if (children.isNotEmpty) {
      throw ArgumentError('该位置下还有子位置，先处理子位置再删除');
    }
    final ings = await db.query(tableIngredients,
        where: 'location_id = ? AND is_deleted = 0',
        whereArgs: <Object?>[id], limit: 1);
    if (ings.isNotEmpty) {
      throw ArgumentError('该位置下还有食材，先移走食材再删除');
    }
    final tools = await db.query(tableTools,
        where: 'location_id = ? AND is_deleted = 0',
        whereArgs: <Object?>[id], limit: 1);
    if (tools.isNotEmpty) {
      throw ArgumentError('该位置下还有厨具，先移走厨具再删除');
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

  // ---------- 食材库 ----------

  /// 新增食材。校验：品类白名单、数量≥0；有数量时过期日期必填
  ///（PM 口径「加量必须改过期日期」）。
  /// V4.4.9：locationId 挂位置表（选填）；location 文本双写快照（旧显示口径不变）。
  Future<int> addIngredient({
    required String name,
    required String category,
    required double quantity,
    String unit = '',
    int? expireAt,
    String location = '',
    int? locationId,
    String? photoPath,
  }) async {
    final db = await open();
    if (name.trim().isEmpty) throw ArgumentError('食材名称不能为空');
    if (!ingredientCategories.contains(category)) {
      throw ArgumentError('未知品类：$category');
    }
    if (quantity < 0) throw ArgumentError('数量不能为负');
    if (quantity > 0 && expireAt == null) {
      throw ArgumentError('有数量必须填过期日期');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    return db.insert(tableIngredients, <String, Object?>{
      'name': name.trim(),
      'photo_path': photoPath,
      'category': category,
      'quantity': quantity,
      'unit': unit.trim(),
      'expire_at': expireAt,
      'location': location.trim(),
      'location_id': locationId,
      'status': quantity > 0 ? ingAmple : ingOut,
      'is_deleted': 0,
      'deleted_at': null,
      'created_at': now,
      'updated_at': now,
    });
  }

  /// 加量/改数（**必须带过期日期**——PM 口径「加量必须改过期日期」）。
  Future<void> updateIngredientStock(int id, {
    required double quantity,
    required int? expireAt,
    String unit = '',
    String location = '',
    int? locationId,
  }) async {
    final db = await open();
    if (quantity < 0) throw ArgumentError('数量不能为负');
    // PM 口径「加量必须改过期日期」：数量比库存里现值**增加**时，
    // 过期日期必须一并更新（不早于原值）——光带上不够，得真改。
    if (quantity > 0) {
      if (expireAt == null) {
        throw ArgumentError('加量必须改过期日期');
      }
      final old = await ingredientById(id);
      final oldQty = (old?['quantity'] as num?)?.toDouble() ?? 0;
      final oldExpire = (old?['expire_at'] as num?)?.toInt();
      if (quantity > oldQty && oldExpire != null && expireAt <= oldExpire) {
        throw ArgumentError('加量必须改过期日期（新日期要晚于原日期）');
      }
    }
    await db.update(tableIngredients, <String, Object?>{
      'quantity': quantity,
      'unit': unit.trim(),
      'location': location.trim(),
      'location_id': locationId,
      'expire_at': expireAt,
      'status': quantity > 0 ? ingAmple : ingOut,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 编辑食材名称/品类（元数据；数量/过期日期走 [updateIngredientStock]
  /// ——「加量必须改过期日期」的强制在那里）。
  Future<void> updateIngredientMeta(int id, {
    required String name,
    required String category,
    String? photoPath,
  }) async {
    final db = await open();
    if (name.trim().isEmpty) throw ArgumentError('食材名称不能为空');
    if (!ingredientCategories.contains(category)) {
      throw ArgumentError('未知品类：$category');
    }
    await db.update(tableIngredients, <String, Object?>{
      'name': name.trim(),
      'category': category,
      'photo_path': photoPath,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 标记已用完。**返回值 = 用户在弹窗里的选择**：
  /// `'keep'` 留着等采买（status=out 保留行）；调用方对「删除」分支
  /// 自行调 [deleteIngredient]（弹窗交互在 UI 层）。
  Future<void> markIngredientOut(int id) async {
    final db = await open();
    await db.update(tableIngredients, <String, Object?>{
      'status': ingOut,
      'quantity': 0,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 软删食材（「用完弹窗自选删除」分支 + 常规删除）。
  Future<void> deleteIngredient(int id) async {
    final db = await open();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(tableIngredients,
        <String, Object?>{'is_deleted': 1, 'deleted_at': now, 'updated_at': now},
        where: 'id = ?', whereArgs: <Object?>[id]);
  }

  Future<Map<String, Object?>?> ingredientById(int id) async {
    final db = await open();
    final rows = await db.query(tableIngredients,
        where: 'id = ? AND is_deleted = 0',
        whereArgs: <Object?>[id], limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  Future<List<Map<String, Object?>>> ingredients({
    String? category,
    String? status,
  }) async {
    final db = await open();
    final where = <String>['is_deleted = 0'];
    final args = <Object?>[];
    if (category != null) {
      where.add('category = ?');
      args.add(category);
    }
    if (status != null) {
      where.add('status = ?');
      args.add(status);
    }
    return db.query(tableIngredients,
        where: where.join(' AND '),
        whereArgs: args,
        orderBy: 'updated_at DESC, id DESC');
  }

  /// 统计：充足/临期/已用完（临期=ample 且过期日期 ≤ 3 天内，PM 口径）。
  Future<Map<String, int>> ingredientStatusCounts({required int nowMs}) async {
    final rows = await ingredients();
    var ample = 0;
    var soon = 0;
    var out = 0;
    final soonDeadline =
        nowMs + expireSoonDays * 24 * 60 * 60 * 1000;
    for (final r in rows) {
      final status = r['status'] as String;
      if (status == ingOut) {
        out++;
      } else {
        final expireAt = (r['expire_at'] as num?)?.toInt();
        if (expireAt != null && expireAt <= soonDeadline) {
          soon++;
        } else {
          ample++;
        }
      }
    }
    return <String, int>{'ample': ample, 'soon': soon, 'out': out};
  }

  /// 临期催办：ample 且过期日期在 [days] 天内（含已过期，更急）。
  Future<List<Map<String, Object?>>> expiringIngredients(
      {int days = expireSoonDays, required int nowMs}) async {
    final db = await open();
    final deadline = nowMs + days * 24 * 60 * 60 * 1000;
    return db.query(tableIngredients,
        where: 'is_deleted = 0 AND status = ? AND expire_at IS NOT NULL '
            'AND expire_at <= ?',
        whereArgs: <Object?>[ingAmple, deadline],
        orderBy: 'expire_at ASC, id ASC');
  }

  // ---------- 厨具 ----------

  /// 新增厨具。校验：品类白名单、状态五态白名单。
  /// V4.4.9：locationId 挂位置表（选填）；location 文本双写快照。
  Future<int> addTool({
    required String name,
    required String category,
    String location = '',
    int? locationId,
    String status = toolClean,
    String? photoPath,
  }) async {
    final db = await open();
    if (name.trim().isEmpty) throw ArgumentError('厨具名称不能为空');
    if (!toolCategories.contains(category)) {
      throw ArgumentError('未知品类：$category');
    }
    if (!_validToolStatus(status)) throw ArgumentError('未知状态：$status');
    final now = DateTime.now().millisecondsSinceEpoch;
    return db.insert(tableTools, <String, Object?>{
      'name': name.trim(),
      'photo_path': photoPath,
      'category': category,
      'location': location.trim(),
      'location_id': locationId,
      'status': status,
      'status_changed_at': now,
      'is_deleted': 0,
      'deleted_at': null,
      'created_at': now,
      'updated_at': now,
    });
  }

  /// 编辑厨具基础字段（不碰状态）。
  Future<void> updateTool(int id, {
    required String name,
    required String category,
    String location = '',
    int? locationId,
    String? photoPath,
  }) async {
    final db = await open();
    if (name.trim().isEmpty) throw ArgumentError('厨具名称不能为空');
    if (!toolCategories.contains(category)) {
      throw ArgumentError('未知品类：$category');
    }
    await db.update(tableTools, <String, Object?>{
      'name': name.trim(),
      'photo_path': photoPath,
      'category': category,
      'location': location.trim(),
      'location_id': locationId,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 厨具状态切换（五态白名单；刷新 status_changed_at——催办计时起点）。
  Future<void> setToolStatus(int id, String status) async {
    if (!_validToolStatus(status)) throw ArgumentError('未知状态：$status');
    final db = await open();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(tableTools, <String, Object?>{
      'status': status,
      'status_changed_at': now,
      'updated_at': now,
    }, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  static bool _validToolStatus(String status) =>
      status == toolClean ||
      status == toolWashing ||
      status == toolWashed ||
      status == toolBroken ||
      status == toolBuy;

  Future<void> deleteTool(int id) async {
    final db = await open();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(tableTools,
        <String, Object?>{'is_deleted': 1, 'deleted_at': now, 'updated_at': now},
        where: 'id = ?', whereArgs: <Object?>[id]);
  }

  Future<Map<String, Object?>?> toolById(int id) async {
    final db = await open();
    final rows = await db.query(tableTools,
        where: 'id = ? AND is_deleted = 0',
        whereArgs: <Object?>[id], limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  Future<List<Map<String, Object?>>> tools({String? status}) async {
    final db = await open();
    final where = <String>['is_deleted = 0'];
    final args = <Object?>[];
    if (status != null) {
      where.add('status = ?');
      args.add(status);
    }
    return db.query(tableTools,
        where: where.join(' AND '),
        whereArgs: args,
        orderBy: 'updated_at DESC, id DESC');
  }

  /// 催办查询（PM 口径）：待洗超 1 天 / 损坏待修超 3 天 / 待采买超 3 天。
  Future<List<Map<String, Object?>>> urgeTools({required int nowMs}) async {
    final db = await open();
    final washDeadline = nowMs - washingUrgeDays * 24 * 60 * 60 * 1000;
    final threeDaysDeadline = nowMs - 3 * 24 * 60 * 60 * 1000;
    return db.query(tableTools,
        where: 'is_deleted = 0 AND ('
            '(status = ? AND status_changed_at <= ?) OR '
            '(status = ? AND status_changed_at <= ?) OR '
            '(status = ? AND status_changed_at <= ?))',
        whereArgs: <Object?>[
          toolWashing, washDeadline,
          toolBroken, threeDaysDeadline,
          toolBuy, threeDaysDeadline,
        ],
        orderBy: 'status_changed_at ASC, id ASC');
  }

  /// 各状态分布（概况段）。
  Future<Map<String, int>> toolStatusCounts() async {
    final db = await open();
    final rows = await db.rawQuery(
        'SELECT status, COUNT(*) AS c FROM $tableTools '
        'WHERE is_deleted = 0 GROUP BY status');
    return <String, int>{
      for (final r in rows) r['status'] as String: r['c'] as int,
    };
  }

  Future<int> toolCount() async {
    final db = await open();
    final rows = await db.rawQuery(
        'SELECT COUNT(*) AS c FROM $tableTools WHERE is_deleted = 0');
    return (rows.first['c'] as int?) ?? 0;
  }

  // ---------- 今日饮食（餐次随手记，不限顿数） ----------

  /// 「今天吃这个」：落待做记录（recipe 可空=手记）。
  Future<int> addMeal({
    required int mealDate,
    required String mealType,
    int? recipeId,
    String recipeName = '',
    String portion = '',
    String note = '',
    String? photoPath,
  }) async {
    final db = await open();
    if (recipeName.trim().isEmpty && recipeId == null) {
      throw ArgumentError('随手记也要有菜名');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    return db.insert(tableMeals, <String, Object?>{
      'meal_date': mealDate,
      'meal_type': mealType,
      'recipe_id': recipeId,
      'recipe_name': recipeName.trim(),
      'portion': portion,
      'photo_path': photoPath,
      'note': note,
      'status': mealTodo,
      'is_deleted': 0,
      'deleted_at': null,
      'created_at': now,
      'updated_at': now,
    });
  }

  static const String mealTodo = 'todo';
  static const String mealEaten = 'eaten';

  /// 编辑餐次记录（份量/照片/备注/餐次；不改状态——改吃没吃走
  /// [setMealStatus]，+44 返工②教训：编辑不碰状态字段）。
  Future<void> updateMeal(int id, {
    required String mealType,
    required String portion,
    required String note,
    String? photoPath,
  }) async {
    final db = await open();
    await db.update(tableMeals, <String, Object?>{
      'meal_type': mealType,
      'portion': portion,
      'note': note,
      'photo_path': photoPath,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 待做 ↔ 已吃（PM 口径：吃了改「已吃」）。
  Future<void> setMealStatus(int id, String status) async {
    if (status != mealTodo && status != mealEaten) {
      throw ArgumentError('未知状态：$status');
    }
    final db = await open();
    await db.update(tableMeals, <String, Object?>{
      'status': status,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  Future<void> deleteMeal(int id) async {
    final db = await open();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(tableMeals,
        <String, Object?>{'is_deleted': 1, 'deleted_at': now, 'updated_at': now},
        where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 某天的餐次记录（按创建序；不限顿数）。
  Future<List<Map<String, Object?>>> mealsOfDay(int mealDate) async {
    final db = await open();
    return db.query(tableMeals,
        where: 'meal_date = ? AND is_deleted = 0',
        whereArgs: <Object?>[mealDate],
        orderBy: 'created_at ASC, id ASC');
  }

  // ---------- 备份 / 恢复 ----------

  /// 导出 dining 分区（五表全量行含软删；v2 起含位置表）。
  Future<Map<String, Object?>> exportBackup() async {
    final db = await open();
    return <String, Object?>{
      'app': 'home_inventory',
      'domain': 'dining',
      'kind': 'dining',
      'schemaVersion': version,
      tableLocations: await db.query(tableLocations, orderBy: 'id ASC'),
      tableRecipes: await db.query(tableRecipes, orderBy: 'id ASC'),
      tableIngredients:
          await db.query(tableIngredients, orderBy: 'id ASC'),
      tableTools: await db.query(tableTools, orderBy: 'id ASC'),
      tableMeals: await db.query(tableMeals, orderBy: 'id ASC'),
    };
  }

  /// 恢复 dining 分区（先校验、事务内全量清空重插）。
  Future<void> restoreBackup(Map<String, Object?> backup) async {
    final sv = (backup['schemaVersion'] as num?)?.toInt();
    if (backup['kind'] != 'dining') {
      throw ArgumentError('备份分区类型不符：${backup['kind']}');
    }
    if (sv == null || sv > version) {
      throw ArgumentError('备份版本过高（$sv），请先升级 app');
    }
    if (sv <= 0) throw ArgumentError('备份 schemaVersion 非法：$sv');
    final db = await open();
    await db.transaction((txn) async {
      for (final table in tablesInBackupOrder) {
        await txn.delete(table);
      }
      for (final table in tablesInBackupOrder) {
        final rows = (backup[table] as List<Object?>?) ?? <Object?>[];
        for (final row in rows) {
          await txn.insert(table, (row as Map<Object?, Object?>)
              .map<String, Object?>((k, v) => MapEntry(k as String, v)));
        }
      }
    });
  }
}
