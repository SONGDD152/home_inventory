// ignore_for_file: deprecated_member_use
import '../data/bedding_database.dart';
import '../data/dining_database.dart';
import '../data/library_database.dart';
import '../data/wardrobe_database.dart';
import '../domain/library_catalog.dart';

/// V4.3.1（+38 P0-2）备份导出前完整性校验。
///
/// PM 口径：导出 JSON 前先扫一遍——关键字段非空、外键指向存在；
/// 校验不通过 → 不生成备份文件，提示「数据异常，暂不备份，请联系排查」。
/// 绝不让坏数据进备份文件。
///
/// 校验范围按本仓**真实表清单**执行（元宝原单里的「日程/餐饮/衣橱」
/// 不在本仓表内，按台账口径修正）：
///  * 仓储域：items / locations / item_locations / borrowers / loans /
///    item_discards / reminders（生活+工作两库同构）；
///  * 知识域：knowledge_nodes（parent_id 指向存在）+ knowledge_entries
///    （node_id 指向存在、一句话核心非空）。
///
/// 只读不改：校验只扫备份 Map，不动库、不动文件。
class BackupIntegrity {
  BackupIntegrity._();

  /// 仓储域备份校验（生活/工作分区与全系统分区内共用）。
  /// 返回问题清单（空 = 通过）。
  static List<String> validateInventoryBackup(Map<String, Object?> backup) {
    final issues = <String>[];
    List<Map<String, Object?>> rowsOf(String table) =>
        (backup[table] as List<Object?>? ?? const <Object?>[])
            .whereType<Map<Object?, Object?>>()
            .map((r) => <String, Object?>{
                  for (final e in r.entries) '${e.key}': e.value,
                })
            .toList();

    final items = rowsOf('items');
    final locations = rowsOf('locations');
    final assocs = rowsOf('item_locations');
    final loans = rowsOf('loans');
    final borrowers = rowsOf('borrowers');
    final discards = rowsOf('item_discards');
    final reminders = rowsOf('reminders');

    final itemIds = items.map((r) => r['id']).toSet();
    final locationIds = locations.map((r) => r['id']).toSet();

    for (var i = 0; i < items.length; i++) {
      final r = items[i];
      if (r['id'] == null) issues.add('items[$i] 缺 id');
      if ((r['name'] as String? ?? '').trim().isEmpty) {
        issues.add('items[$i]（id=${r['id']}）物品名为空');
      }
      final qty = (r['quantity'] as num?)?.toInt();
      if (qty != null && qty < 0) {
        issues.add('items[$i]（id=${r['id']}）数量为负（$qty）');
      }
    }
    for (var i = 0; i < locations.length; i++) {
      final r = locations[i];
      if (r['id'] == null) issues.add('locations[$i] 缺 id');
      if ((r['name'] as String? ?? '').trim().isEmpty) {
        issues.add('locations[$i]（id=${r['id']}）位置名为空');
      }
    }
    for (var i = 0; i < assocs.length; i++) {
      final r = assocs[i];
      final itemId = r['item_id'];
      final locationId = r['location_id'];
      if (!itemIds.contains(itemId)) {
        issues.add('item_locations[$i] 的 item_id=$itemId 指向不存在的物品');
      }
      if (!locationIds.contains(locationId)) {
        issues.add('item_locations[$i] 的 location_id=$locationId 指向不存在的位置');
      }
      final qty = (r['quantity'] as num?)?.toInt();
      if (qty != null && qty < 0) {
        issues.add('item_locations[$i] 数量为负（$qty）');
      }
    }
    for (var i = 0; i < loans.length; i++) {
      final r = loans[i];
      if (!itemIds.contains(r['item_id'])) {
        issues.add('loans[$i]（${r['item_name']}）的 item_id=${r['item_id']} 指向不存在的物品');
      }
      final qty = (r['quantity'] as num?)?.toInt() ?? 0;
      final returned = (r['returned_qty'] as num?)?.toInt() ?? 0;
      if (qty < 1) issues.add('loans[$i]（${r['item_name']}）借出数量 < 1');
      if (returned < 0 || returned > qty) {
        issues.add('loans[$i]（${r['item_name']}）已还数 $returned 超出借出数 $qty');
      }
      if ((r['borrower_name'] as String? ?? '').trim().isEmpty) {
        issues.add('loans[$i]（id=${r['id']}）借阅人为空');
      }
    }
    for (var i = 0; i < borrowers.length; i++) {
      if ((borrowers[i]['name'] as String? ?? '').trim().isEmpty) {
        issues.add('borrowers[$i] 借阅人名为空');
      }
    }
    for (var i = 0; i < discards.length; i++) {
      final r = discards[i];
      if ((r['item_name'] as String? ?? '').trim().isEmpty) {
        issues.add('item_discards[$i] 物品名快照为空');
      }
      final qty = (r['quantity'] as num?)?.toInt();
      if (qty != null && qty < 1) {
        issues.add('item_discards[$i] 废弃数量 < 1');
      }
    }
    for (var i = 0; i < reminders.length; i++) {
      if ((reminders[i]['title'] as String? ?? '').trim().isEmpty) {
        issues.add('reminders[$i] 提醒标题为空');
      }
    }
    return issues;
  }

  /// 知识域备份校验。
  static List<String> validateKnowledgeBackup(Map<String, Object?> backup) {
    final issues = <String>[];
    final nodeRows = (backup['knowledge_nodes'] as List<Object?>? ?? const [])
        .whereType<Map<Object?, Object?>>()
        .map((r) => <String, Object?>{
              for (final e in r.entries) '${e.key}': e.value,
            })
        .toList();
    final entryRows = (backup['knowledge_entries'] as List<Object?>? ?? const [])
        .whereType<Map<Object?, Object?>>()
        .map((r) => <String, Object?>{
              for (final e in r.entries) '${e.key}': e.value,
            })
        .toList();

    final nodeIds = nodeRows.map((r) => r['id']).toSet();
    for (var i = 0; i < nodeRows.length; i++) {
      final r = nodeRows[i];
      if (r['id'] == null) issues.add('knowledge_nodes[$i] 缺 id');
      if ((r['title'] as String? ?? '').trim().isEmpty) {
        issues.add('knowledge_nodes[$i]（id=${r['id']}）标题为空');
      }
      final type = r['node_type'];
      if (type != 'subject' && type != 'topic' && type != 'entry') {
        issues.add('knowledge_nodes[$i]（id=${r['id']}）node_type 异常（$type）');
      }
      final parent = r['parent_id'];
      if (parent != null && !nodeIds.contains(parent)) {
        issues.add('knowledge_nodes[$i]（${r['title']}）parent_id=$parent 指向不存在的节点');
      }
    }
    for (var i = 0; i < entryRows.length; i++) {
      final r = entryRows[i];
      if (!nodeIds.contains(r['node_id'])) {
        issues.add('knowledge_entries[$i] 的 node_id=${r['node_id']} 指向不存在的节点');
      }
    }
    // V4.4.1（+40）：批注表外键校验（悬空 node_id = 坏数据，不落盘）。
    final annotationRows =
        (backup['knowledge_annotations'] as List<Object?>? ?? const [])
            .whereType<Map<Object?, Object?>>()
            .map((r) => <String, Object?>{
                  for (final e in r.entries) '${e.key}': e.value,
                })
            .toList();
    for (var i = 0; i < annotationRows.length; i++) {
      final r = annotationRows[i];
      if (!nodeIds.contains(r['node_id'])) {
        issues.add('knowledge_annotations[$i] 的 node_id=${r['node_id']} 指向不存在的节点');
      }
      if ((r['content'] as String? ?? '').trim().isEmpty) {
        issues.add('knowledge_annotations[$i] 批注内容为空');
      }
    }
    // V4.4.2（+41 P1-1）：回顾记录外键 + 空内容校验。
    final reviewRows =
        (backup['knowledge_reviews'] as List<Object?>? ?? const [])
            .whereType<Map<Object?, Object?>>()
            .map((r) => <String, Object?>{
                  for (final e in r.entries) '${e.key}': e.value,
                })
            .toList();
    for (var i = 0; i < reviewRows.length; i++) {
      final r = reviewRows[i];
      if (!nodeIds.contains(r['node_id'])) {
        issues.add('knowledge_reviews[$i] 的 node_id=${r['node_id']} 指向不存在的节点');
      }
      if ((r['content'] as String? ?? '').trim().isEmpty) {
        issues.add('knowledge_reviews[$i] 回顾内容为空');
      }
    }
    // V4.4.2（+41 P2-2）：跨域引用外键 + 域合法性校验。
    final refRows =
        (backup['knowledge_refs'] as List<Object?>? ?? const [])
            .whereType<Map<Object?, Object?>>()
            .map((r) => <String, Object?>{
                  for (final e in r.entries) '${e.key}': e.value,
                })
            .toList();
    for (var i = 0; i < refRows.length; i++) {
      final r = refRows[i];
      if (!nodeIds.contains(r['from_node_id'])) {
        issues.add('knowledge_refs[$i] 的 from_node_id=${r['from_node_id']} 指向不存在的节点');
      }
      final domain = r['ref_domain'];
      if (domain != 'life' && domain != 'work') {
        issues.add('knowledge_refs[$i] 的 ref_domain=$domain 非法');
      }
      if ((r['ref_title'] as String? ?? '').trim().isEmpty) {
        issues.add('knowledge_refs[$i] 引用目标名称为空');
      }
    }
    return issues;
  }

  /// V4.4.3（+42 衣橱）：衣橱备份校验——外键/空内容/枚举合法性。
  static List<String> validateWardrobeBackup(Map<String, Object?> backup) {
    final issues = <String>[];
    Map<String, Object?> norm(Map<Object?, Object?> r) =>
        <String, Object?>{for (final e in r.entries) '${e.key}': e.value};
    List<Map<String, Object?>> rows(String key) =>
        (backup[key] as List<Object?>? ?? const [])
            .whereType<Map<Object?, Object?>>()
            .map(norm)
            .toList();

    final locationRows = rows('wardrobe_locations');
    final itemRows = rows('wardrobe_items');
    final outfitRows = rows('wardrobe_outfits');
    final outfitItemRows = rows('wardrobe_outfit_items');

    final locationIds = locationRows.map((r) => r['id']).toSet();
    final itemIds = itemRows.map((r) => r['id']).toSet();
    final outfitIds = outfitRows.map((r) => r['id']).toSet();

    for (var i = 0; i < locationRows.length; i++) {
      final r = locationRows[i];
      if (r['id'] == null) issues.add('wardrobe_locations[$i] 缺 id');
      if ((r['name'] as String? ?? '').trim().isEmpty) {
        issues.add('wardrobe_locations[$i]（id=${r['id']}）名称为空');
      }
      final parent = r['parent_id'];
      if (parent != null && !locationIds.contains(parent)) {
        issues.add('wardrobe_locations[$i] 的 parent_id=$parent 指向不存在的位置');
      }
    }
    for (var i = 0; i < itemRows.length; i++) {
      final r = itemRows[i];
      if ((r['name'] as String? ?? '').trim().isEmpty) {
        issues.add('wardrobe_items[$i]（id=${r['id']}）名称为空');
      }
      // +52：白名单=五类平级+衣服细类（含 +51 五个新细类；同源 database）。
      if (!WardrobeDatabase.validCategoryValues.contains(r['category'])) {
        issues.add('wardrobe_items[$i] 品类异常（${r['category']}）');
      }
      if (!WardrobeDatabase.seasons.contains(r['season'])) {
        issues.add('wardrobe_items[$i] 季节异常（${r['season']}）');
      }
      if (!WardrobeDatabase.occasions.contains(r['occasion'])) {
        issues.add('wardrobe_items[$i] 场合异常（${r['occasion']}）');
      }
      final status = r['status'];
      if (status != WardrobeDatabase.statusClean &&
          status != WardrobeDatabase.statusCare &&
          status != WardrobeDatabase.statusWashed) {
        issues.add('wardrobe_items[$i] 状态异常（$status）');
      }
      final loc = r['location_id'];
      if (loc != null && !locationIds.contains(loc)) {
        issues.add('wardrobe_items[$i] 的 location_id=$loc 指向不存在的位置');
      }
    }
    for (var i = 0; i < outfitRows.length; i++) {
      final r = outfitRows[i];
      if ((r['name'] as String? ?? '').trim().isEmpty) {
        issues.add('wardrobe_outfits[$i]（id=${r['id']}）搭配名为空');
      }
    }
    for (var i = 0; i < outfitItemRows.length; i++) {
      final r = outfitItemRows[i];
      if (!outfitIds.contains(r['outfit_id'])) {
        issues.add('wardrobe_outfit_items[$i] 的 outfit_id=${r['outfit_id']} 指向不存在的搭配');
      }
      if (!itemIds.contains(r['item_id'])) {
        issues.add('wardrobe_outfit_items[$i] 的 item_id=${r['item_id']} 指向不存在的物品');
      }
    }
    return issues;
  }

  /// 校验门卫：有问题直接抛 ArgumentError（文案 = PM 口径），
  /// 调用方据此「不生成备份文件」。
  /// V4.4.3（+42）：wardrobe=true 时走衣橱校验（wardrobe 分区独立表集）。
  /// V4.4.5（+44）：bedding=true 时走床品校验（bedding 分区独立表集）。
  /// V4.4.5（+44 餐饮）：dining=true 时走餐饮校验（dining 分区独立表集）。
  /// V4.5.4（+53 图书馆）：library=true 时走图书馆校验（独立三表）。
  static void ensureValid(Map<String, Object?> backup,
      {required bool knowledge,
      bool wardrobe = false,
      bool bedding = false,
      bool dining = false,
      bool library = false}) {
    final List<String> issues;
    if (library) {
      issues = validateLibraryBackup(backup);
    } else if (dining) {
      issues = validateDiningBackup(backup);
    } else if (bedding) {
      issues = validateBeddingBackup(backup);
    } else if (wardrobe) {
      issues = validateWardrobeBackup(backup);
    } else {
      issues = knowledge
          ? validateKnowledgeBackup(backup)
          : validateInventoryBackup(backup);
    }
    if (issues.isEmpty) return;
    final head = issues.take(3).join('；');
    throw ArgumentError.value(
      backup,
      'backup',
      '数据异常，暂不备份，请联系排查'
          '（共 ${issues.length} 处）：$head',
    );
  }

  /// V4.4.5（+44 衣寝返工）：床品备份校验——外键/空内容/枚举合法性。
  /// 返回问题清单（空 = 通过）。床品两表：locations 树 + items。
  static List<String> validateBeddingBackup(Map<String, Object?> backup) {
    final issues = <String>[];
    Map<String, Object?> norm(Map<Object?, Object?> r) =>
        <String, Object?>{for (final e in r.entries) '${e.key}': e.value};
    List<Map<String, Object?>> rows(String key) =>
        (backup[key] as List<Object?>? ?? const [])
            .whereType<Map<Object?, Object?>>()
            .map(norm)
            .toList();

    final locationRows = rows(BeddingDatabase.tableLocations);
    final itemRows = rows(BeddingDatabase.tableItems);
    final locationIds = <int>{
      for (final r in locationRows) r['id'] as int,
    };
    for (var i = 0; i < locationRows.length; i++) {
      final r = locationRows[i];
      if (r['id'] == null) issues.add('bedding_locations[$i] 缺 id');
      if ((r['name'] as String? ?? '').trim().isEmpty) {
        issues.add('bedding_locations[$i]（id=${r['id']}）名称为空');
      }
      final parent = r['parent_id'] as int?;
      if (parent != null && !locationIds.contains(parent)) {
        issues.add('bedding_locations[$i] 的 parent_id=$parent 指向不存在的位置');
      }
    }
    for (var i = 0; i < itemRows.length; i++) {
      final r = itemRows[i];
      if ((r['name'] as String? ?? '').trim().isEmpty) {
        issues.add('bedding_items[$i]（id=${r['id']}）名称为空');
      }
      if (!BeddingDatabase.categories.contains(r['category'])) {
        issues.add('bedding_items[$i] 品类异常（${r['category']}）');
      }
      if (!BeddingDatabase.seasons.contains(r['season'])) {
        issues.add('bedding_items[$i] 季节异常（${r['season']}）');
      }
      final status = r['status'];
      if (status != BeddingDatabase.statusClean &&
          status != BeddingDatabase.statusDrying &&
          status != BeddingDatabase.statusCare &&
          status != BeddingDatabase.statusWashed) {
        issues.add('bedding_items[$i] 状态异常（$status）');
      }
      final loc = r['location_id'];
      if (loc != null && !locationIds.contains(loc)) {
        issues.add('bedding_items[$i] 的 location_id=$loc 指向不存在的位置');
      }
    }
    return issues;
  }

  /// V4.4.5（+44 餐饮）：餐饮备份校验——外键/空内容/枚举合法性。
  /// 返回问题清单（空 = 通过）。v2 五表：位置/菜谱/食材/厨具/餐食记录
  ///（meals 的 recipe_id 是**快照引用**，指向存在才算过；
  /// 随手记 recipe_id 可空但 recipe_name 必须非空）。
  static List<String> validateDiningBackup(Map<String, Object?> backup) {
    final issues = <String>[];
    Map<String, Object?> norm(Map<Object?, Object?> r) =>
        <String, Object?>{for (final e in r.entries) '${e.key}': e.value};
    List<Map<String, Object?>> rows(String key) =>
        (backup[key] as List<Object?>? ?? const [])
            .whereType<Map<Object?, Object?>>()
            .map(norm)
            .toList();

    final locationRows = rows(DiningDatabase.tableLocations);
    final recipeRows = rows(DiningDatabase.tableRecipes);
    final ingredientRows = rows(DiningDatabase.tableIngredients);
    final toolRows = rows(DiningDatabase.tableTools);
    final mealRows = rows(DiningDatabase.tableMeals);
    final recipeIds = recipeRows.map((r) => r['id']).toSet();
    final locationIds = locationRows.map((r) => r['id']).toSet();

    // V4.4.9（+48）：位置表校验（名称非空 + 上级指向存在）。
    for (var i = 0; i < locationRows.length; i++) {
      final r = locationRows[i];
      if (r['id'] == null) issues.add('dining_locations[$i] 缺 id');
      if ((r['name'] as String? ?? '').trim().isEmpty) {
        issues.add('dining_locations[$i]（id=${r['id']}）名称为空');
      }
      final parent = r['parent_id'];
      if (parent != null && !locationIds.contains(parent)) {
        issues.add('dining_locations[$i] 的 parent_id=$parent 指向不存在的位置');
      }
    }

    for (var i = 0; i < recipeRows.length; i++) {
      final r = recipeRows[i];
      if (r['id'] == null) issues.add('dining_recipes[$i] 缺 id');
      if ((r['name'] as String? ?? '').trim().isEmpty) {
        issues.add('dining_recipes[$i]（id=${r['id']}）菜名为空');
      }
    }
    for (var i = 0; i < ingredientRows.length; i++) {
      final r = ingredientRows[i];
      if ((r['name'] as String? ?? '').trim().isEmpty) {
        issues.add('dining_ingredients[$i]（id=${r['id']}）名称为空');
      }
      if (!DiningDatabase.ingredientCategories.contains(r['category'])) {
        issues.add('dining_ingredients[$i] 品类异常（${r['category']}）');
      }
      final status = r['status'];
      if (status != DiningDatabase.ingAmple &&
          status != DiningDatabase.ingOut) {
        issues.add('dining_ingredients[$i] 状态异常（$status）');
      }
      final qty = (r['quantity'] as num?)?.toInt();
      if (qty != null && qty < 0) {
        issues.add('dining_ingredients[$i] 数量为负（$qty）');
      }
      final loc = r['location_id'];
      if (loc != null && !locationIds.contains(loc)) {
        issues.add('dining_ingredients[$i] 的 location_id=$loc 指向不存在的位置');
      }
    }
    for (var i = 0; i < toolRows.length; i++) {
      final r = toolRows[i];
      if ((r['name'] as String? ?? '').trim().isEmpty) {
        issues.add('dining_tools[$i]（id=${r['id']}）名称为空');
      }
      if (!DiningDatabase.toolCategories.contains(r['category'])) {
        issues.add('dining_tools[$i] 品类异常（${r['category']}）');
      }
      final status = r['status'];
      if (status != DiningDatabase.toolClean &&
          status != DiningDatabase.toolWashing &&
          status != DiningDatabase.toolWashed &&
          status != DiningDatabase.toolBroken &&
          status != DiningDatabase.toolBuy) {
        issues.add('dining_tools[$i] 状态异常（$status）');
      }
      final loc = r['location_id'];
      if (loc != null && !locationIds.contains(loc)) {
        issues.add('dining_tools[$i] 的 location_id=$loc 指向不存在的位置');
      }
    }
    for (var i = 0; i < mealRows.length; i++) {
      final r = mealRows[i];
      final recipeId = r['recipe_id'];
      if (recipeId != null && !recipeIds.contains(recipeId)) {
        issues.add('dining_meals[$i] 的 recipe_id=$recipeId 指向不存在的菜谱');
      }
      if ((r['recipe_name'] as String? ?? '').trim().isEmpty &&
          recipeId == null) {
        issues.add('dining_meals[$i] 随手记缺菜名');
      }
      final mealType = r['meal_type'];
      if (!DiningDatabase.mealTypes.contains(mealType)) {
        issues.add('dining_meals[$i] 餐次异常（$mealType）');
      }
      final status = r['status'];
      if (status != DiningDatabase.mealTodo &&
          status != DiningDatabase.mealEaten) {
        issues.add('dining_meals[$i] 状态异常（$status）');
      }
    }
    return issues;
  }

  /// V4.5.4（+53 图书馆）：图书馆备份校验——三表外键指向存在 + 必填非空 +
  /// 状态/评分区间合法；关联快照的 node_id 是**引用**不要求目标存在（快照
  /// 模式：跨库引用失效由刷新时提示，备份照常带走）。
  static List<String> validateLibraryBackup(Map<String, Object?> backup) {
    final issues = <String>[];
    Map<String, Object?> norm(Map<Object?, Object?> r) =>
        <String, Object?>{for (final e in r.entries) '${e.key}': e.value};
    List<Map<String, Object?>> rows(String key) =>
        (backup[key] as List<Object?>? ?? const [])
            .whereType<Map<Object?, Object?>>()
            .map(norm)
            .toList();

    final books = rows(LibraryDatabase.tableBooks);
    final readings = rows(LibraryDatabase.tableReadings);
    final entries = rows(LibraryDatabase.tableEntries);
    final bookIds = books.map((r) => r['id']).toSet();

    for (var i = 0; i < books.length; i++) {
      final r = books[i];
      if (r['id'] == null) issues.add('library_books[$i] 缺 id');
      if ((r['title'] as String? ?? '').trim().isEmpty) {
        issues.add('library_books[$i]（id=${r['id']}）书名为空');
      }
      if ((r['author'] as String? ?? '').trim().isEmpty) {
        issues.add('library_books[$i]（id=${r['id']}）作者为空');
      }
      if (!LibraryCatalog.statuses.contains(r['status'])) {
        issues.add('library_books[$i] 阅读状态异常（${r['status']}）');
      }
      final rating = (r['rating'] as num?)?.toInt();
      if (!LibraryCatalog.validRating(rating)) {
        issues.add('library_books[$i] 评分异常（${r['rating']}）');
      }
    }
    for (var i = 0; i < readings.length; i++) {
      final r = readings[i];
      if (!bookIds.contains(r['book_id'])) {
        issues.add('library_readings[$i] 的 book_id=${r['book_id']} 指向不存在的图书');
      }
      final round = (r['round'] as num?)?.toInt();
      if (round == null || round < 1) {
        issues.add('library_readings[$i] 遍数序号非法（${r['round']}）');
      }
      if (r['started_at'] == null) {
        issues.add('library_readings[$i] 缺开始日期');
      }
    }
    for (var i = 0; i < entries.length; i++) {
      final r = entries[i];
      if (!bookIds.contains(r['book_id'])) {
        issues.add('library_entries[$i] 的 book_id=${r['book_id']} 指向不存在的图书');
      }
      if (r['node_id'] == null) {
        issues.add('library_entries[$i] 缺引用条目 ID（node_id）');
      }
    }
    return issues;
  }
}
