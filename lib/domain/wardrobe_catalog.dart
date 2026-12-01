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
    'top_underwear': catClothes,
    'bottom_underwear': catClothes,
    'socks': catClothes,
    // V4.5.2（+51）：内搭两件（勾选才参与推荐）。
    'top_inner': catClothes,
    'bottom_inner': catClothes,
  };

  /// 旧细类展示名（详情/编辑回填时给用户看原名，便于认件）。
  static const Map<String, String> _legacyLabels = <String, String>{
    'top': '上装',
    'bottom': '下装',
    'outer': '外套',
    'dress': '连衣裙',
    'suit': '套装',
    // V4.5.2（+51）：内衣两件 + 袜子（衣服子类，参与推荐六件套）。
    'top_underwear': '上装内衣',
    'bottom_underwear': '下装内衣',
    'socks': '袜子',
    // V4.5.2（+51）：内搭两件（衣服子类，勾选才参与推荐）。
    'top_inner': '上装内搭',
    'bottom_inner': '下装内搭',
  };

  /// V4.4.8（+47 PM 拍板恢复两级录入）：「衣服」大类下的子类列表
  /// ——录入时选「衣服」后出现子类 chips；其它四类无子类；
  /// 不选子类 = 普通「衣服」。落库值即这些细类值（旧数据从未迁移，
  /// 恢复后旧记录自动显示回子类）。
  static const List<String> clothesSubCategories = <String>[
    'top', 'bottom', 'outer', 'dress', 'suit',
    'top_underwear', 'bottom_underwear', 'socks',
    'top_inner', 'bottom_inner',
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

/// V4.5.1（+50 PM 拍板返工）：智能推荐穿搭组合器（**纯函数，无 IO、无联网**）。
///
/// **+50 口径（PM 原话「最起码做到上装+下装+鞋子/套装+鞋子，
/// 其他的根据天气情况和场所可以搭配」+ 两条补充拍板）**：
/// * 每套**主体** = 上装(top) + 下装(bottom)，或 连衣裙(dress)/
///   套装(suit) 单件——**主体不齐就不硬凑**（UI 提示「没有可匹配的」）；
/// * 鞋子 = 有则配、**缺则照常出套并由 UI 提示「缺鞋子」**（PM 补充：
///   「有上衣和下衣，那就把上衣和下衣推荐出来，鞋子提示缺项」）；
/// * 帽子/包/配饰/外套 = 有则配、轮换（天气/场合已由 UI 在候选筛选
///   阶段按季节+场合过滤，组合器只管搭配，不做天气推断魔法）；
/// * 用**原始 category 细类值**分槽（+47 起细类直接落库），不再先
///   [WardrobeCatalog.normalizeCategory] 成 clothes——归一正是 +43 起
///   丢掉上下装主体对、推荐出「上衣+帽子」的根因；
/// * 没选子类的普通 clothes 不由组合器猜是上装还是下装，不参与主体
///   （UI 空状态提示去补子类）。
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

  /// 从候选物品里组合出最多 [maxSets]（默认 3）套穿搭。
  ///
  /// * [items] 必须已筛干净（status=clean）；季节/场合筛选也由调用方先做。
  /// * **+50 主体二件套**：每套 = 上装 + 下装（套装/连衣裙可顶替两件）
  ///   ＋ 鞋子/帽子/包/配饰/外套（有则配、轮换）；缺鞋照常出套，
  ///   UI 用 [missingHint] 提示「缺鞋子」。
  ///   主体用**原始细类值**分槽，不归一成 clothes（否则又回到单件主体）。
  /// * 排序确定性：各槽按 `last_used_at` 升序（久未穿的排前），
  ///   从未穿过按 created_at 升序；配件按已出套数取模轮换——
  ///   无随机、可复现、可测。
  /// * 主体不齐（无上装或下装、且无套装替补，或只有没分层的普通衣服）
  ///   → 返回空列表——**绝不硬凑**，UI 提示「没有可匹配的」。
  static List<List<Map<String, Object?>>> recommend(
    List<Map<String, Object?>> items, {
    int maxSets = 3,
    // V4.5.2（+51 PM 口径）：内搭/配饰「需要才推」——UI 默认不勾，勾了才纳入。
    // includeAccessories 默认 true 仅为兼容 +50 旧测试口径；UI 显式传勾选值。
    bool includeInner = false,
    bool includeAccessories = true,
  }) {
    // 子类别名（与 WardrobeCatalog.clothesSubCategories 同源字面量，
    // 常量公开在 catalog 里避免两处漂移）。
    const top = 'top';
    const bottom = 'bottom';
    const dress = 'dress';
    const suit = 'suit';
    const outer = 'outer';
    // V4.5.2（+51）：六件套新增内衣两件 + 袜子。
    const topUnderwear = 'top_underwear';
    const bottomUnderwear = 'bottom_underwear';
    const socks = 'socks';
    // V4.5.2（+51）：内搭两件（勾选才纳入，非必选项）。
    const topInner = 'top_inner';
    const bottomInner = 'bottom_inner';

    List<Map<String, Object?>> of(String rawCat) => items
        .where((i) => (i['category'] as String? ?? '') == rawCat)
        .toList()
        ..sort(_byLeastWorn);

    final tops = of(top);
    final bottoms = of(bottom);
    final onePieces = <Map<String, Object?>>[
      ...of(dress),
      ...of(suit),
    ]..sort(_byLeastWorn);
    final shoes = of(WardrobeCatalog.catShoes);
    final hats = of(WardrobeCatalog.catHat);
    final bags = of(WardrobeCatalog.catBag);
    final accessories = of(WardrobeCatalog.catAccessory);
    final outers = of(outer);
    // 六件套必选项（缺则提示，不砍套）。
    final topUnderwears = of(topUnderwear);
    final bottomUnderwears = of(bottomUnderwear);
    final socksList = of(socks);
    // 内搭两件（勾选才纳入，非必选项；缺不提示）。
    final topInners = of(topInner);
    final bottomInners = of(bottomInner);

    // 主体缺失（无上装或下装、且无套装替补）→ 不出套（UI 提示无可匹配）。
    // 鞋子缺失**不拦**——照常出套，UI 用 missingHint 提示「缺鞋子」。
    if (tops.isEmpty && bottoms.isEmpty && onePieces.isEmpty) {
      return const <List<Map<String, Object?>>>[];
    }

    // 主体方案列表：上装+下装索引配对（两边不重复）或套装/连衣裙单件。
    final bodies = <List<Map<String, Object?>>>[];
    if (tops.isNotEmpty && bottoms.isNotEmpty) {
      final pairCount =
          tops.length > bottoms.length ? tops.length : bottoms.length;
      for (var i = 0; i < pairCount; i++) {
        bodies.add(<Map<String, Object?>>[
          tops[i % tops.length],
          bottoms[i % bottoms.length],
        ]);
      }
    }
    for (final piece in onePieces) {
      bodies.add(<Map<String, Object?>>[piece]);
    }
    // 确定性排序：主体首件久未穿排前；同级按 id 兜底（稳定可测）。
    bodies.sort((a, b) {
      final c = _byLeastWorn(a.first, b.first);
      if (c != 0) return c;
      return ((a.first['id'] as num?)?.toInt() ?? 0)
          .compareTo((b.first['id'] as num?)?.toInt() ?? 0);
    });

    final sets = <List<Map<String, Object?>>>[];
    for (var n = 0; n < bodies.length && sets.length < maxSets; n++) {
      // 每套 = 主体（上装+下装 或 套装单件）+ 鞋子（必选）+ 其他件
      //（候选已按天气场合筛，有则配、轮换）。
      final set = <Map<String, Object?>>[...bodies[n]];
      // V4.5.2（+51 PM 拍板）：六件必选项顺序 = 上装内衣 → 下装内衣 →
      // 鞋子 → 袜子（有则配，缺照常出套由 missingHint 汇总缺项）。
      if (topUnderwears.isNotEmpty) {
        set.add(topUnderwears[n % topUnderwears.length]);
      }
      if (bottomUnderwears.isNotEmpty) {
        set.add(bottomUnderwears[n % bottomUnderwears.length]);
      }
      if (shoes.isNotEmpty) set.add(shoes[n % shoes.length]);
      if (socksList.isNotEmpty) set.add(socksList[n % socksList.length]);
      // 内搭两件：PM 口径「需要才推，不需要就不推」——UI 勾选才纳入，
      // 缺不提示（非必选项）。候选同样已由 UI 按季节+场合筛过。
      if (includeInner) {
        if (topInners.isNotEmpty) {
          set.add(topInners[n % topInners.length]);
        }
        if (bottomInners.isNotEmpty) {
          set.add(bottomInners[n % bottomInners.length]);
        }
      }
      // 配饰（帽子/包/配饰/外套）：同样「需要才推」——UI 勾选才纳入。
      // 候选已由 UI 按季节+场合筛过；这里只做有则配、轮换，不做天气推断魔法。
      if (!includeAccessories) {
        sets.add(set);
        continue;
      }
      if (hats.isNotEmpty) set.add(hats[n % hats.length]);
      if (bags.isNotEmpty) set.add(bags[n % bags.length]);
      if (accessories.isNotEmpty) {
        set.add(accessories[n % accessories.length]);
      }
      if (outers.isNotEmpty) set.add(outers[n % outers.length]);
      sets.add(set);
    }
    return sets;
  }

  /// 一套穿搭的缺项提示（V4.5.2 +51 PM 口径「没有的提醒缺项」）：
  /// 六件必选项里的**上装内衣/下装内衣/鞋子/袜子**缺哪件报哪件，多项用
  /// 「、」连接（主体上装+下装不齐不出套，故不列缺项）；全齐返回 null。
  /// 内搭/配饰是「需要才推」的可选项，缺不提示。纯函数、UI 与测试同源。
  static String? missingHint(List<Map<String, Object?>> set) {
    final cats = <String>{
      for (final p in set) p['category'] as String? ?? '',
    };
    final missing = <String>[
      if (!cats.contains('top_underwear')) '缺上装内衣',
      if (!cats.contains('bottom_underwear')) '缺下装内衣',
      if (!cats.contains(WardrobeCatalog.catShoes)) '缺鞋子',
      if (!cats.contains('socks')) '缺袜子',
    ];
    return missing.isEmpty ? null : missing.join('、');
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
