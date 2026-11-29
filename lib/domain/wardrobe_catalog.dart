import '../data/wardrobe_database.dart';

/// V4.4.5（+44 衣寝返工）：品类/季节/场合/状态的**展示文案映射**。
///
/// **+44 口径（PM 四条合并回执第三条）**：品类**五类平级**——
/// 衣服 / 鞋 / 帽子 / 包 / 配饰，**无二级子类**（推翻 +43 的两级录入与
/// 「套装」细类口径）。旧版录入的细类值（上装/下装/外套/连衣裙/套装）
/// 通过 [WardrobeCatalog.normalizeCategory] **归一**为五类值参与
/// 状态文案/推荐/统计聚合——**旧数据行不改库**（category 列仍是 TEXT，
/// wardrobe.db 维持 v1 无迁移），展示与新数据一致。
///
/// 状态文案按五类映射（PM 口径）：衣服·待洗 / 鞋·待擦 / 帽子·待护 /
/// 包·待理 / 配饰·待护。纯函数、无 IO，单测直测。
class WardrobeCatalog {
  WardrobeCatalog._();

  // ---------- 五类平级（+44 口径） ----------

  static const String catClothes = 'clothes';
  static const String catShoes = 'shoes';
  static const String catHat = 'hat';
  static const String catBag = 'bag';
  static const String catAccessory = 'accessory';

  /// 五类（录入/筛选/统计的**唯一口径**，平级无子类）。
  static const List<String> mainCategories = <String>[
    catClothes, catShoes, catHat, catBag, catAccessory,
  ];

  /// 旧版（+42/+43）细类 → 五类归一映射。旧数据行不改库：
  /// 展示/状态/推荐/统计前先 normalize，行为与新数据完全一致。
  static const Map<String, String> _legacyToMain = <String, String>{
    'top': catClothes,
    'bottom': catClothes,
    'outer': catClothes,
    'dress': catClothes,
    'suit': catClothes,
  };

  /// 旧细类展示名（详情/编辑回填时给用户看原名，便于认件）。
  static const Map<String, String> _legacyLabels = <String, String>{
    'top': '上装',
    'bottom': '下装',
    'outer': '外套',
    'dress': '连衣裙',
    'suit': '套装',
  };

  /// V4.4.8（+47 PM 拍板恢复两级录入）：「衣服」大类下的子类列表
  /// ——录入时选「衣服」后出现子类 chips；其它四类无子类；
  /// 不选子类 = 普通「衣服」。落库值即这些细类值（旧数据从未迁移，
  /// 恢复后旧记录自动显示回子类）。
  static const List<String> clothesSubCategories = <String>[
    'top', 'bottom', 'outer', 'dress', 'suit',
  ];

  /// 衣服子类显示名（录入 chips 用，不带「衣服·」前缀）。
  static const Map<String, String> subCategoryLabels = _legacyLabels;

  /// 是否为衣服子类（旧细类值）。
  static bool isClothesSub(String category) =>
      _legacyToMain.containsKey(category);

  /// 品类归一：旧细类 → 五类；五类值原样返回；未知值原样返回（不抛）。
  static String normalizeCategory(String category) =>
      _legacyToMain[category] ?? category;

  /// 五类 → 展示名。
  static const Map<String, String> categoryLabels = <String, String>{
    catClothes: '衣服',
    catShoes: '鞋',
    catHat: '帽子',
    catBag: '包',
    catAccessory: '配饰',
  };

  /// 物品品类展示名：五类直出；旧细类显示「衣服·原名」（如「衣服·套装」，
  /// 帮用户认件且不违反五类口径——编辑保存后自动归一为新值）。
  static String displayLabel(String category) {
    final legacy = _legacyLabels[category];
    if (legacy != null) return '${categoryLabels[catClothes]}·$legacy';
    return categoryLabels[category] ?? category;
  }

  // ---------- 季节 / 场合 ----------

  static const Map<String, String> seasonLabels = <String, String>{
    'spring': '春',
    'summer': '夏',
    'autumn': '秋',
    'winter': '冬',
    'all': '四季通用',
  };

  static const Map<String, String> occasionLabels = <String, String>{
    'daily': '日常',
    'commute': '通勤',
    'formal': '正式',
    'sport': '运动',
    'home': '居家',
  };

  // ---------- 状态文案（按五类映射，+44 口径） ----------

  /// care 状态文案：衣服·待洗 / 鞋·待擦 / 帽子·待护 / 包·待理 / 配饰·待护。
  static const Map<String, String> careLabelOfCategory = <String, String>{
    catClothes: '待洗',
    catShoes: '待擦',
    catHat: '待护',
    catBag: '待理',
    catAccessory: '待护',
  };

  /// 物品当前状态的展示文案（category 五类值；旧值先归一）。
  static String statusLabel(String status, String category) {
    switch (status) {
      case WardrobeDatabase.statusClean:
        return '干净';
      case WardrobeDatabase.statusCare:
        return careLabelOfCategory[normalizeCategory(category)] ?? '待处理';
      case WardrobeDatabase.statusWashed:
        return '已洗未收';
      default:
        return status;
    }
  }

  /// 催办条目文案（PM 口径格式：「白衬衫 · 待洗 · 第4天」）。
  static String careUrgeLabel({
    required String name,
    required String category,
    required int waitDays,
  }) {
    final care =
        careLabelOfCategory[normalizeCategory(category)] ?? '待处理';
    return '$name · $care · 第$waitDays天';
  }

  /// 「已等待天数」纯计算：状态变更时刻距今过了几个自然日。
  /// 不足 1 天算第 1 天等待期（第 4 天起进催办 = 超 3 天）。
  static int waitDaysSince(int statusChangedAt, {required int nowMs}) {
    final elapsed = nowMs - statusChangedAt;
    if (elapsed <= 0) return 0;
    return (elapsed / (24 * 60 * 60 * 1000)).floor() + 1;
  }

  /// 久未用的展示文案（「多久没用系统自动算」）。
  static String unusedLabel(int? lastUsedAt, int createdAt, {required int nowMs}) {
    final base = lastUsedAt ?? createdAt;
    final days = (nowMs - base) ~/ (24 * 60 * 60 * 1000);
    if (days <= 0) return '今天用过';
    if (lastUsedAt == null) return '从未用过 · 已记 $days 天';
    return '$days 天没用';
  }
}

/// V4.4.5（+44 衣寝返工）：智能推荐穿搭组合器（**纯函数，无 IO、无联网**）。
///
/// **+44 口径（PM 四条合并回执第三条）**：按**五类**筛选干净件后组合——
/// 主体 = 衣服（单件），配件槽位 = 鞋 / 帽子 / 包 / 配饰（有则配，轮换）。
/// （旧「上装+下装主体对」随二级子类口径一并取消；旧细类数据先归一
/// 再进组合，衣服类单件即主体。）
///
/// 天气的使用口径不变（保守、可解释）：**温度只影响季节挑选建议**——
/// 输入温度映射建议季节（≥26 夏 / ≥16 春秋 / <16 冬），由 UI 结合晴雨
/// 给默认季节，用户可改；组合器本身只认显式 season 入参，**不做天气
/// 推断魔法**（红线：不自动生成、可解释）。
class WardrobeRecommender {
  WardrobeRecommender._();

  /// 输入温度（℃）映射建议季节（UI 默认值；用户可改）。
  static String suggestedSeason(double tempC) {
    if (tempC >= 26) return 'summer';
    if (tempC >= 16) return 'autumn';
    return 'winter';
  }

  /// 从候选物品里组合出最多 [maxSets]（默认 3，保底目标 2）套搭配。
  ///
  /// * [items] 必须已筛干净（status=clean）；季节/场合筛选也由调用方先做。
  /// * **+44 组合规则**：每套 = 衣服主体 1 件 ＋ 鞋（有则配）＋
  ///   帽子（有则配）＋ 包（有则配）＋ 配饰（最多 1 件点缀）。
  ///   旧细类值先 [WardrobeCatalog.normalizeCategory] 归一再分槽。
  /// * 排序确定性：衣服按 `last_used_at` 升序（久未穿的排前），
  ///   从未穿过按 created_at 升序；配件按已出套数取模轮换——
  ///   无随机、可复现、可测。
  /// * 没有衣服主体件 → 返回空列表——**绝不硬凑**（不拿待洗件充数）。
  static List<List<Map<String, Object?>>> recommend(
    List<Map<String, Object?>> items, {
    int maxSets = 3,
  }) {
    String cat(Map<String, Object?> i) =>
        WardrobeCatalog.normalizeCategory(i['category'] as String? ?? '');

    final clothes = items.where((i) => cat(i) == WardrobeCatalog.catClothes)
        .toList()..sort(_byLeastWorn);
    final shoes = items.where((i) => cat(i) == WardrobeCatalog.catShoes)
        .toList();
    final hats = items.where((i) => cat(i) == WardrobeCatalog.catHat)
        .toList();
    final bags = items.where((i) => cat(i) == WardrobeCatalog.catBag)
        .toList();
    final accessories = items
        .where((i) => cat(i) == WardrobeCatalog.catAccessory)
        .toList();

    final sets = <List<Map<String, Object?>>>[];
    for (var c = 0; sets.length < maxSets && c < clothes.length; c++) {
      final set = <Map<String, Object?>>[clothes[c]];
      final n = sets.length;
      if (shoes.isNotEmpty) set.add(shoes[n % shoes.length]);
      if (hats.isNotEmpty) set.add(hats[n % hats.length]);
      if (bags.isNotEmpty) set.add(bags[n % bags.length]);
      if (accessories.isNotEmpty) {
        set.add(accessories[n % accessories.length]);
      }
      sets.add(set);
    }
    return sets;
  }

  /// 久未穿的排前：last_used_at 升序；null（从未穿过）按 created_at 升序。
  static int _byLeastWorn(Map<String, Object?> a, Map<String, Object?> b) {
    final la = (a['last_used_at'] as num?)?.toInt();
    final lb = (b['last_used_at'] as num?)?.toInt();
    if (la == null && lb == null) {
      return ((a['created_at'] as num?)?.toInt() ?? 0)
          .compareTo((b['created_at'] as num?)?.toInt() ?? 0);
    }
    if (la == null) return -1; // 从未穿过 = 最久未穿，排最前。
    if (lb == null) return 1;
    return la.compareTo(lb);
  }

  /// 换季提醒文案：手动切季节后，统计「非当季且干净在柜」的件数
  /// 提示可收（只提醒，不动数据——红线：不自动归类）。
  static String seasonSwitchHint({
    required String fromSeason,
    required String toSeason,
    required int offSeasonCleanCount,
  }) {
    final from = WardrobeCatalog.seasonLabels[fromSeason] ?? fromSeason;
    final to = WardrobeCatalog.seasonLabels[toSeason] ?? toSeason;
    if (offSeasonCleanCount <= 0) return '换季：$from → $to。没有要收的衣物。';
    return '换季：$from → $to。有 $offSeasonCleanCount 件$from 物品干净在柜，可收起。';
  }
}
