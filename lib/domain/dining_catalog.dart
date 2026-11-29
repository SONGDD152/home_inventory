import '../data/dining_database.dart';

/// V4.4.5（+44 餐饮模块）：文案映射 + 智能推荐（**纯函数，无 IO、无联网**）。
///
/// 推荐两路（PM 口径）：
/// * **按库存推**：对照食材库——菜谱所需食材「库里有且充足」才够；
///   不够的菜标「缺XX」仍展示（灰色）——**手动点生成才跑**（红线：
///   不自动生成）；推早/午/晚各 2~3 道。
/// * **想吃就推**：不看食材库，按口味筛 → 推 2~3 道。
///
/// 「今天吃这个」是用户显式动作 → 落待做记录；选菜后弹出所需厨具
/// 逐个显示状态（推荐器只给厨具 id 清单，状态由数据层查）。
class DiningCatalog {
  DiningCatalog._();

  /// 食材品类八类展示名。
  static const Map<String, String> ingredientCategoryLabels =
      <String, String>{
    'vegetable': '蔬菜',
    'fruit': '水果',
    'meat': '肉禽',
    'seafood': '水产',
    'dairy': '蛋奶',
    'condiment': '粮油调味',
    'dried': '干货',
    'other': '其他',
  };

  /// 厨具品类五类展示名。
  static const Map<String, String> toolCategoryLabels = <String, String>{
    'pot': '锅',
    'knife': '刀具',
    'appliance': '小家电',
    'tableware': '餐具',
    'other': '其他',
  };

  /// 厨具常用位置（录入 chips；也允许手动输入其他位置）。
  static const List<String> toolLocations = <String>[
    '厨房-柜-层', '灶台', '抽屉', '挂钩',
  ];

  /// 厨具状态五态展示名。
  static String toolStatusLabel(String status) {
    switch (status) {
      case DiningDatabase.toolClean:
        return '干净';
      case DiningDatabase.toolWashing:
        return '待洗';
      case DiningDatabase.toolWashed:
        return '已洗未收';
      case DiningDatabase.toolBroken:
        return '损坏待修';
      case DiningDatabase.toolBuy:
        return '待采买';
      default:
        return status;
    }
  }

  /// 食材状态展示：充足 / 临期（剩 N 天或已过期）/ 已用完。
  static String ingredientStatusLabel(Map<String, Object?> row, int nowMs) {
    if (row['status'] == DiningDatabase.ingOut) return '已用完';
    final expireAt = (row['expire_at'] as num?)?.toInt();
    if (expireAt == null) return '充足';
    final daysLeft =
        (expireAt - nowMs) ~/ (24 * 60 * 60 * 1000);
    if (expireAt <= nowMs) return '已过期';
    if (daysLeft <= DiningDatabase.expireSoonDays) return '临期（剩$daysLeft天）';
    return '充足';
  }

  /// 食材是否临期（ample 且过期日期在 3 天内或已过期——催办口径）。
  static bool isExpiringSoon(Map<String, Object?> row, int nowMs) {
    if (row['status'] != DiningDatabase.ingAmple) return false;
    final expireAt = (row['expire_at'] as num?)?.toInt();
    if (expireAt == null) return false;
    return expireAt <=
        nowMs + DiningDatabase.expireSoonDays * 24 * 60 * 60 * 1000;
  }

  /// 餐次记录状态展示。
  static String mealStatusLabel(String status) {
    if (status == DiningDatabase.mealEaten) return '已吃';
    return '待做';
  }
}

/// 餐饮推荐组合器（纯函数；调用方先查库、后落 UI——手动触发生成）。
class DiningRecommender {
  DiningRecommender._();

  /// 单道推荐结果：菜谱 + 缺的食材清单（按库存推用；想吃就推恒空）。
  static Map<String, Object?> entry(
    Map<String, Object?> recipe,
    List<String> missingIngredients,
  ) =>
      <String, Object?>{
        'recipe': recipe,
        'missing': missingIngredients,
      };

  /// 菜谱是否「够料」：所需食材在库存（ample/充足）中都能找到。
  /// 返回缺失食材名清单（空 = 够）。
  static List<String> missingOf(
    Map<String, Object?> recipe,
    List<Map<String, Object?>> ingredients,
  ) {
    final stockNames = <String>{
      for (final ing in ingredients)
        if (ing['status'] == DiningDatabase.ingAmple)
          (ing['name'] as String).trim(),
    };
    final required = DiningDatabase.decodeIngredients(
        recipe['ingredients_json'] as String? ?? '');
    return required
        .where((r) => (r['name'] ?? '').trim().isNotEmpty)
        .map((r) => r['name']!.trim())
        .where((n) => !stockNames.contains(n))
        .toList();
  }

  /// 「按库存推」：够的排前（有则推），不够的标「缺XX」靠后展示；
  /// 每餐次取前 [perMeal] 道（PM 口径：早午晚各 2~3 道，默认 3）。
  /// 输入：全部未删菜谱 + 食材库全量。**排序确定性**：够的在前、
  /// 缺得少的次之，同级按 updated_at 降序（已在查询排序）——无随机。
  static Map<String, List<Map<String, Object?>>> byStock(
    List<Map<String, Object?>> recipes,
    List<Map<String, Object?>> ingredients, {
    int perMeal = 3,
  }) {
    final scored = <Map<String, Object?>>[];
    for (final r in recipes) {
      final missing = missingOf(r, ingredients);
      scored.add(<String, Object?>{
        'recipe': r,
        'missing': missing,
        '_ok': missing.isEmpty ? 0 : 1,
        '_missCount': missing.length,
      });
    }
    scored.sort((a, b) {
      final ok = (a['_ok'] as int).compareTo(b['_ok'] as int);
      if (ok != 0) return ok;
      return (a['_missCount'] as int).compareTo(b['_missCount'] as int);
    });
    final picked = scored.take(perMeal * 3).toList();
    return <String, List<Map<String, Object?>>>{
      '早餐': picked.sublist(0, perMeal.clamp(0, picked.length)),
      '午餐': picked.sublist(
          perMeal.clamp(0, picked.length),
          (perMeal * 2).clamp(0, picked.length)),
      '晚餐': picked.sublist(
          (perMeal * 2).clamp(0, picked.length),
          (perMeal * 3).clamp(0, picked.length)),
    };
  }

  /// 「想吃就推」：按口味筛（口味含自定义串精确匹配），推前
  /// [count] 道（2~3 由 UI 传）。不看食材库。
  static List<Map<String, Object?>> byTaste(
    List<Map<String, Object?>> recipes,
    String taste, {
    int count = 3,
  }) {
    final matched =
        recipes.where((r) => (r['taste'] as String? ?? '') == taste).toList();
    return matched.take(count).map((r) => entry(r, <String>[])).toList();
  }
}
