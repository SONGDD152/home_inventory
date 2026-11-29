import '../data/wardrobe_database.dart';

/// V4.4.3（+42 衣橱）：品类/季节/场合/状态的**展示文案映射**。
///
/// 红线口径：「状态文案按品类区分，**底层统一存**、展示时按品类显示
/// 对应文案」——DB 只存 clean/care/washed 三态，`care` 的文案由
/// 大类推导：衣服→待洗 / 鞋→待擦 / 包→待理 / 配饰→待护。
/// 纯函数、无 IO，单测直测。
class WardrobeCatalog {
  WardrobeCatalog._();

  // ---------- 大类（回执四类：衣服/鞋/包/配饰） ----------

  static const String groupClothes = 'clothes';
  static const String groupShoes = 'shoes';
  static const String groupBag = 'bag';
  static const String groupAccessory = 'accessory';

  /// 品类细类 → 大类（推荐组合与文案映射都用它）。
  /// +43 返工：'suit'（套装）归衣服大类——状态流转/催办/搭配/推荐
  /// 与上装/下装同口径（PM 回执第三条）。
  static const Map<String, String> groupOfCategory = <String, String>{
    'top': groupClothes,
    'bottom': groupClothes,
    'outer': groupClothes,
    'dress': groupClothes,
    'suit': groupClothes,
    'shoes': groupShoes,
    'bag': groupBag,
    'accessory': groupAccessory,
  };

  /// 品类细类 → 展示名。
  static const Map<String, String> categoryLabels = <String, String>{
    'top': '上装',
    'bottom': '下装',
    'outer': '外套',
    'dress': '连衣裙',
    'suit': '套装',
    'shoes': '鞋',
    'bag': '包',
    'accessory': '配饰',
  };

  /// 物品品类展示名（+43 返工）：套装显示「衣服·套装」（PM 验收口径
  /// 「录入套装 → 显示衣服·套装」）；其余细类维持原名——鞋/包/配饰
  /// 大类与细类同名，拼了会重复（鞋·鞋）。
  static String displayLabel(String category) {
    if (category == 'suit') {
      return '${groupLabels[groupClothes]}·${categoryLabels['suit']}';
    }
    return categoryLabels[category] ?? category;
  }

  /// 大类 → 展示名（回执四类）。
  static const Map<String, String> groupLabels = <String, String>{
    groupClothes: '衣服',
    groupShoes: '鞋',
    groupBag: '包',
    groupAccessory: '配饰',
  };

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

  // ---------- 状态文案（按品类映射） ----------

  /// care 状态文案：衣服·待洗 / 鞋·待擦 / 包·待理 / 配饰·待护。
  static const Map<String, String> careLabelOfGroup = <String, String>{
    groupClothes: '待洗',
    groupShoes: '待擦',
    groupBag: '待理',
    groupAccessory: '待护',
  };

  /// 物品当前状态的展示文案（category 为细类）。
  static String statusLabel(String status, String category) {
    switch (status) {
      case WardrobeDatabase.statusClean:
        return '干净';
      case WardrobeDatabase.statusCare:
        return careLabelOfGroup[groupOfCategory[category]] ?? '待处理';
      case WardrobeDatabase.statusWashed:
        return '已洗未收';
      default:
        return status;
    }
  }

  /// 催办条目文案（回执格式：「白衬衫 · 待洗 · 第4天」）。
  static String careUrgeLabel({
    required String name,
    required String category,
    required int waitDays,
  }) {
    final care = careLabelOfGroup[groupOfCategory[category]] ?? '待处理';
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

/// V4.4.3（+42 衣橱）：智能推荐穿搭组合器（**纯函数，无 IO、无联网**）。
///
/// 回执口径：
/// 1. 手动输入天气（温度+晴雨）+ 选场合；
/// 2. 筛季节 → 筛场合 → 筛干净 → 组合 上装+下装+外套+鞋+包+配饰；
/// 3. 推 2~3 套；「今天穿这套」由调用方落库（逐件 care + last_used_at）。
///
/// 天气的使用口径（保守、可解释）：**温度只影响季节挑选建议**——
/// 输入温度映射建议季节（≥26 夏 / ≥16 春秋 / <16 冬，20~25 提示春秋，
/// 由 UI 结合晴雨给默认季节，用户可改）；组合器本身只认显式 season 入参，
/// **不做天气推断魔法**（红线：不自动生成、可解释）。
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
  /// * [items] 必须已筛干净（status=clean）；季节/场合筛选也由调用方先做
  ///   （组合器不再过滤——**测试可直接喂数据验证组合逻辑**）。
  /// * 组合规则：主体（上装+下装，或连衣裙单件）＋ 外套（有则配）＋
  ///   鞋（有则配）＋ 包（有则配）＋ 配饰（最多 1 件点缀）。
  /// * 排序确定性：各槽位按 `last_used_at` 升序（久未穿的排前），
  ///   从未穿过按 created_at 升序——无随机、可复现、可测。
  /// * 不足一套（缺主体件）返回空列表——**绝不硬凑**（不拿待洗件充数）。
  static List<List<Map<String, Object?>>> recommend(
    List<Map<String, Object?>> items, {
    int maxSets = 3,
  }) {
    List<Map<String, Object?>> of(String cat) {
      final list = items.where((i) => i['category'] == cat).toList()
        ..sort(_byLeastWorn);
      return list;
    }

    final tops = of('top');
    final bottoms = of('bottom');
    final dresses = of('dress');
    // +43 返工：套装作为**一件衣服**参与推荐（单件主体，与连衣裙同款
    // 处理）——两路候选合并后按「久未穿排前」统一排序，确定性可测。
    final suits = of('suit');
    final outers = of('outer');
    final shoes = of('shoes');
    final bags = of('bag');
    final accessories = of('accessory');
    final singleBodies = <Map<String, Object?>>[...dresses, ...suits]
      ..sort(_byLeastWorn);

    final sets = <List<Map<String, Object?>>>[];

    // 套型 A：上装 + 下装 (+ 外套/鞋/包/配饰)。
    for (var t = 0, b = 0;
        sets.length < maxSets && (t < tops.length || b < bottoms.length);
        ) {
      // 指针推进：每出一套，消耗一件上装或下装（缺哪样补哪样）。
      final top = t < tops.length ? tops[t] : null;
      final bottom = b < bottoms.length ? bottoms[b] : null;
      if (top == null && bottom == null) break;
      final set = <Map<String, Object?>>[];
      if (top != null) {
        set.add(top);
        t++;
      }
      if (bottom != null) {
        set.add(bottom);
        b++;
      }
      _fillAccessories(set, outers, shoes, bags, accessories, sets);
      sets.add(set);
    }

    // 套型 B：单件主体（连衣裙/套装，+43：套装并入）——上/下装不够
    // 凑套时补足 2 套。
    for (var d = 0; sets.length < maxSets && d < singleBodies.length; d++) {
      final set = <Map<String, Object?>>[singleBodies[d]];
      _fillAccessories(set, outers, shoes, bags, accessories, sets);
      sets.add(set);
    }

    return sets;
  }

  /// 给一套补齐 外套(可选)+鞋(可选)+包(可选)+配饰(可选)，各槽位轮换消耗，
  /// 与已有套不重复（同槽位顺序取下一件）。
  static void _fillAccessories(
    List<Map<String, Object?>> set,
    List<Map<String, Object?>> outers,
    List<Map<String, Object?>> shoes,
    List<Map<String, Object?>> bags,
    List<Map<String, Object?>> accessories,
    List<List<Map<String, Object?>>> existingSets,
  ) {
    // 槽位偏移 = 已出套数（轮换，让每套配件不同）。
    final n = existingSets.length;
    if (outers.isNotEmpty) set.add(outers[n % outers.length]);
    if (shoes.isNotEmpty) set.add(shoes[n % shoes.length]);
    if (bags.isNotEmpty) set.add(bags[n % bags.length]);
    if (accessories.isNotEmpty) set.add(accessories[n % accessories.length]);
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
