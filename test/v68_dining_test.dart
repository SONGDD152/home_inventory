// V4.4.5（+44 餐饮模块）专项测试——PM 完整回执第三部分验收。
//
// 覆盖六块：
// ① dining.db 数据层：首建 v1 四表、菜谱/食材/厨具/餐食 CRUD 与校验
// ② 备份：单域备份往返 + 完整性校验（好数据过/坏数据拒）
// ③ 全系统备份：dining 分区（真数据 + 空壳）+ 恢复
// ④ 推荐器纯函数：byStock 缺料排序 / byTaste 口味（红线：手动触发，无 IO）
// ⑤ 催办源：临期食材 + 三类厨具催办合并（生活区）
// ⑥ 接线：模块注册表转正 / home_page 分派 / main.dart / 数据管理区⑦ /
//    概况餐饮段（源码级锁，剥行注释）
//
// 红线（共用）：纯本地不联网、独立库不进仓储不跨域混写、不自动生成。
// 范式（沿用 v65/v66/v67）：数据层真库 = sqflite ffi + 临时目录 + 纯 test()。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:home_inventory/data/dining_database.dart';
import 'package:home_inventory/data/domain.dart';
import 'package:home_inventory/data/inventory_repository.dart';
import 'package:home_inventory/domain/backup_integrity.dart';
import 'package:home_inventory/domain/dining_catalog.dart';
import 'package:home_inventory/domain/dining_reminder_source.dart';
import 'package:home_inventory/domain/full_system_backup.dart';
import 'package:home_inventory/ui/home_module.dart';

Directory _tmpDir(String tag) =>
    Directory.systemTemp.createTempSync('v68_${tag}_');

DiningDatabase _newDiningDb(Directory dir) => DiningDatabase(
      injectedFactory: databaseFactoryFfi,
      injectedPath:
          '${dir.path}${Platform.pathSeparator}dining_${dir.hashCode}.db',
    );

/// 去掉注释行，只留代码——源码级锁用（v41 同款实现）。
String codeOnly(String path) {
  final file = File(path);
  expect(file.existsSync(), isTrue, reason: '应能读到源码 $path');
  final out = <String>[];
  for (final line in file.readAsStringSync().split('\n')) {
    final t = line.trim();
    if (t.startsWith('///') || t.startsWith('//') || t.startsWith('*')) {
      continue;
    }
    out.add(line);
  }
  return out.join('\n');
}

Future<void> expectThrows(Future<void> Function() f, String msgPart) async {
  var thrown = false;
  try {
    await f();
  } on ArgumentError catch (e) {
    thrown = true;
    expect('${e.message}', contains(msgPart));
  }
  expect(thrown, isTrue, reason: '应抛 ArgumentError（含「$msgPart」）');
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('V68-餐饮数据层', () {
    test('① dining.db 首建 v2：五表齐、版本=2（+48 加 dining_locations）', () async {
      final dir = _tmpDir('db');
      final db = _newDiningDb(dir);
      await db.open();
      expect(DiningDatabase.version, 2);
      final tables = await (await db.open()).rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' "
          "AND name LIKE 'dining_%'");
      expect(
        tables.map((t) => t['name']).toSet(),
        containsAll(<String>[
          DiningDatabase.tableRecipes,
          DiningDatabase.tableIngredients,
          DiningDatabase.tableTools,
          DiningDatabase.tableMeals,
          DiningDatabase.tableLocations,
        ]),
      );
      await db.close();
      dir.deleteSync(recursive: true);
    });

    test('② 菜谱 CRUD：食材清单编码往返 + 厨具 id 清单 + 口味', () async {
      final dir = _tmpDir('recipe');
      final db = _newDiningDb(dir);
      await db.open();
      final id = await db.addRecipe(
        name: '番茄炒蛋',
        ingredients: <Map<String, String>>[
          <String, String>{'name': '番茄', 'amount': '2个'},
          <String, String>{'name': '鸡蛋', 'amount': '3个'},
        ],
        steps: <String>['切番茄', '打蛋', '下锅炒'],
        taste: '咸',
        difficulty: '简单',
        minutes: 15,
        cuisine: '家常菜',
      );
      final row = await db.recipeById(id);
      expect(row, isNotNull);
      expect(row!['name'], '番茄炒蛋');
      final decoded = DiningDatabase.decodeIngredients(
          row['ingredients_json'] as String);
      expect(decoded.length, 2);
      expect(decoded[0]['name'], '番茄');
      expect(decoded[0]['amount'], '2个');
      expect(DiningDatabase.decodeToolIds(row['tool_ids_json'] as String),
          isEmpty);

      // 编辑：改口味与厨具清单。
      await db.updateRecipe(id,
          name: '番茄炒蛋',
          ingredients: const <Map<String, String>>[
            <String, String>{'name': '番茄', 'amount': '2个'},
          ],
          steps: const <String>['切', '炒'],
          taste: '酸');
      final after = await db.recipeById(id);
      expect(after!['taste'], '酸');
      expect(
          DiningDatabase.decodeIngredients(after['ingredients_json'] as String)
              .length,
          1);

      // 软删：列表不再出现。
      await db.deleteRecipe(id);
      expect((await db.recipes()), isEmpty);
      await db.close();
      dir.deleteSync(recursive: true);
    });

    test('③ 食材校验：数量>0 必须过期日期；加量必须改过期日期', () async {
      final dir = _tmpDir('ing');
      final db = _newDiningDb(dir);
      await db.open();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      // 录入校验：有数量没过期日期 → 拒。
      await expectThrows(
        () => db.addIngredient(
            name: '牛奶', category: 'dairy', quantity: 2, expireAt: null),
        '过期日期',
      );
      // 正常录入（无数量=未称重，允许无过期日期）。
      final id = await db.addIngredient(
          name: '牛奶', category: 'dairy', quantity: 2,
          expireAt: nowMs + 2 * 24 * 60 * 60 * 1000);
      final oldExpire = nowMs + 2 * 24 * 60 * 60 * 1000;
      // 加量但过期日期没改（还传原日期）→ 拒（PM 口径：加量必须改过期日期）。
      await expectThrows(
        () => db.updateIngredientStock(id,
            quantity: 3, expireAt: oldExpire),
        '过期日期',
      );
      // 加量且过期日期改晚 → 过。
      await db.updateIngredientStock(id,
          quantity: 3, expireAt: nowMs + 5 * 24 * 60 * 60 * 1000);
      final row = await db.ingredientById(id);
      expect((row!['quantity'] as num).toDouble(), 3.0);
      // 减量不要求改日期（只卡加量）→ 过。
      await db.updateIngredientStock(id,
          quantity: 1, expireAt: nowMs + 5 * 24 * 60 * 60 * 1000);
      // 用完 → 状态 out。
      await db.markIngredientOut(id);
      final out = await db.ingredientById(id);
      expect(out!['status'], DiningDatabase.ingOut);
      await db.close();
      dir.deleteSync(recursive: true);
    });

    test('④ 食材状态统计：充足/临期（3天内）/已用完', () async {
      final dir = _tmpDir('ingcount');
      final db = _newDiningDb(dir);
      await db.open();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      await db.addIngredient(
          name: '新鲜米', category: 'condiment', quantity: 5,
          expireAt: nowMs + 200 * 24 * 60 * 60 * 1000);
      await db.addIngredient(
          name: '临期奶', category: 'dairy', quantity: 2,
          expireAt: nowMs + 2 * 24 * 60 * 60 * 1000);
      final outId = await db.addIngredient(
          name: '用完的盐', category: 'condiment', quantity: 0);
      await db.markIngredientOut(outId);
      final counts = await db.ingredientStatusCounts(nowMs: nowMs);
      expect(counts['ample'], 1);
      expect(counts['soon'], 1);
      expect(counts['out'], 1);
      // 临期清单含已过期（更急排前）。
      final expiring = await db.expiringIngredients(nowMs: nowMs);
      expect(expiring.map((r) => r['name']), contains('临期奶'));
      await db.close();
      dir.deleteSync(recursive: true);
    });

    test('⑤ 厨具五态切换 + 催办窗口（待洗1天/损坏3天/待采买3天）', () async {
      final dir = _tmpDir('tool');
      final db = _newDiningDb(dir);
      await db.open();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final washId = await db.addTool(name: '炒锅', category: 'pot');
      final brokenId = await db.addTool(name: '料理机', category: 'appliance');
      final buyId = await db.addTool(name: '蒸架', category: 'other');
      // 状态切换刷新 status_changed_at。
      await db.setToolStatus(washId, DiningDatabase.toolWashing);
      await db.setToolStatus(brokenId, DiningDatabase.toolBroken);
      await db.setToolStatus(buyId, DiningDatabase.toolBuy);
      // 刚切状态（0 天）：都未超阈值 → 不催（口径=超期才催）。
      var urge = await db.urgeTools(nowMs: nowMs);
      expect(urge, isEmpty, reason: '刚进入状态不催，超期才催');
      // 拨回 2 天前：待洗（超1天）催；损坏/采买（未超3天）不催。
      final twoDaysAgo = nowMs - 2 * 24 * 60 * 60 * 1000;
      await (await db.open()).update(DiningDatabase.tableTools,
          <String, Object?>{'status_changed_at': twoDaysAgo},
          where: 'id IN (?, ?, ?)',
          whereArgs: <Object?>[washId, brokenId, buyId]);
      urge = await db.urgeTools(nowMs: nowMs);
      expect(urge.map((r) => r['name']), <String>['炒锅'],
          reason: '只有待洗超1天在催；损坏/采买未到3天不催');
      // 再拨回 4 天前：三类全催。
      final fourDaysAgo = nowMs - 4 * 24 * 60 * 60 * 1000;
      await (await db.open()).update(DiningDatabase.tableTools,
          <String, Object?>{'status_changed_at': fourDaysAgo},
          where: 'id IN (?, ?, ?)',
          whereArgs: <Object?>[washId, brokenId, buyId]);
      urge = await db.urgeTools(nowMs: nowMs);
      expect(urge.map((r) => r['name']),
          containsAll(<String>['炒锅', '料理机', '蒸架']));
      await db.close();
      dir.deleteSync(recursive: true);
    });

    test('⑥ 餐食：随手记校验 + 选菜落待做 + 吃了/撤回 + 编辑不碰状态', () async {
      final dir = _tmpDir('meal');
      final db = _newDiningDb(dir);
      await db.open();
      // 随手记：没菜谱 id 也没菜名 → 拒。
      await expectThrows(
        () => db.addMeal(
            mealDate: DiningDatabase.todayStart(),
            mealType: '午餐',
            recipeId: null,
            recipeName: ''),
        '菜名',
      );
      // 随手记（只有菜名）→ 落待做。
      final m1 = await db.addMeal(
          mealDate: DiningDatabase.todayStart(),
          mealType: '午餐',
          recipeName: '外卖·麻辣烫');
      // 选菜落待做（带菜谱 id + 快照）。
      final recipeId = await db.addRecipe(
          name: '番茄炒蛋',
          ingredients: const <Map<String, String>>[],
          steps: const <String>[]);
      final m2 = await db.addMeal(
          mealDate: DiningDatabase.todayStart(),
          mealType: '晚餐',
          recipeId: recipeId,
          recipeName: '番茄炒蛋',
          portion: '一碗');
      final meals = await db.mealsOfDay(DiningDatabase.todayStart());
      expect(meals.length, 2);
      // 待做 → 已吃 → 撤回（状态双向）。
      await db.setMealStatus(m1, DiningDatabase.mealEaten);
      expect((await db.mealsOfDay(DiningDatabase.todayStart()))
          .firstWhere((r) => r['id'] == m1)['status'],
          DiningDatabase.mealEaten);
      await db.setMealStatus(m1, DiningDatabase.mealTodo);
      // 编辑不碰状态字段（+44 返工②教训：updateMeal 只改份量/备注/照片）。
      await db.updateMeal(m2, mealType: '夜宵', portion: '半碗', note: '少辣');
      final edited = await db.mealsOfDay(DiningDatabase.todayStart());
      final m2row = edited.firstWhere((r) => r['id'] == m2);
      expect(m2row['meal_type'], '夜宵');
      expect(m2row['portion'], '半碗');
      expect(m2row['note'], '少辣');
      expect(m2row['status'], DiningDatabase.mealTodo,
          reason: '编辑不改吃没吃');
      await db.close();
      dir.deleteSync(recursive: true);
    });
  });

  group('V68-餐饮备份', () {
    test('⑦ 单域备份往返：export → restore 行数齐', () async {
      final dir = _tmpDir('backup');
      final db = _newDiningDb(dir);
      await db.open();
      final recipeId = await db.addRecipe(
          name: '凉拌黄瓜',
          ingredients: const <Map<String, String>>[
            <String, String>{'name': '黄瓜', 'amount': '1根'},
          ],
          steps: const <String>['拍碎', '拌']);
      final ingId = await db.addIngredient(
          name: '黄瓜', category: 'vegetable', quantity: 2,
          expireAt: DateTime.now().millisecondsSinceEpoch +
              10 * 24 * 60 * 60 * 1000);
      await db.addTool(name: '菜刀', category: 'knife');
      await db.addMeal(
          mealDate: DiningDatabase.todayStart(),
          mealType: '晚餐',
          recipeId: recipeId,
          recipeName: '凉拌黄瓜');
      final backup = await db.exportBackup();
      expect(backup['kind'], 'dining');
      expect(backup['domain'], 'dining');
      // 完整性校验：好数据必须过。
      expect(BackupIntegrity.validateDiningBackup(backup), isEmpty);

      // 清空重灌。
      final db2 = _newDiningDb(dir);
      await db2.open();
      await db2.restoreBackup(backup);
      expect((await db2.recipes()).length, 1);
      expect((await db2.ingredients()).length, 1);
      expect((await db2.tools()).length, 1);
      expect((await db2.mealsOfDay(DiningDatabase.todayStart())).length, 1);
      await db.close();
      await db2.close();
      dir.deleteSync(recursive: true);
      // ingId 规避 unused。
      expect(ingId, greaterThan(0));
    });

    test('⑧ 完整性校验拒坏数据：悬空 recipe_id / 空菜名 / 非法状态', () async {
      final recipeRow = <String, Object?>{
        'id': 1,
        'name': '',
        'ingredients_json': '',
        'steps': '',
        'taste': '',
        'difficulty': '',
        'minutes': null,
        'cuisine': '',
        'tool_ids_json': '',
        'is_deleted': 0,
      };
      // 空菜名。
      var issues =
          BackupIntegrity.validateDiningBackup(<String, Object?>{
        DiningDatabase.tableRecipes: <Object?>[recipeRow],
        DiningDatabase.tableIngredients: <Object?>[],
        DiningDatabase.tableTools: <Object?>[],
        DiningDatabase.tableMeals: <Object?>[],
      });
      expect(issues.join(' '), contains('菜名为空'));
      // 悬空 recipe_id（餐食指向不存在的菜谱）。
      issues = BackupIntegrity.validateDiningBackup(<String, Object?>{
        DiningDatabase.tableRecipes: <Object?>[],
        DiningDatabase.tableIngredients: <Object?>[],
        DiningDatabase.tableTools: <Object?>[],
        DiningDatabase.tableMeals: <Object?>[
          <String, Object?>{
            'id': 1,
            'meal_date': 0,
            'meal_type': '午餐',
            'recipe_id': 99,
            'recipe_name': '幽灵菜',
            'status': 'todo',
            'is_deleted': 0,
          },
        ],
      });
      expect(issues.join(' '), contains('指向不存在的菜谱'));
      // 非法厨具状态。
      issues = BackupIntegrity.validateDiningBackup(<String, Object?>{
        DiningDatabase.tableRecipes: <Object?>[],
        DiningDatabase.tableIngredients: <Object?>[],
        DiningDatabase.tableTools: <Object?>[
          <String, Object?>{
            'id': 1,
            'name': '锅',
            'category': 'pot',
            'status': 'melted',
            'is_deleted': 0,
          },
        ],
        DiningDatabase.tableMeals: <Object?>[],
      });
      expect(issues.join(' '), contains('状态异常'));
      // ensureValid 走 dining 分支：坏数据 → ArgumentError。
      expect(
        () => BackupIntegrity.ensureValid(<String, Object?>{
              DiningDatabase.tableRecipes: <Object?>[recipeRow],
              DiningDatabase.tableIngredients: <Object?>[],
              DiningDatabase.tableTools: <Object?>[],
              DiningDatabase.tableMeals: <Object?>[],
            }, knowledge: false, dining: true),
        throwsArgumentError,
      );
    });

    test('⑨ 全系统备份：dining 分区真数据 + restoreResultText 分行描述',
        () async {
      final dir = _tmpDir('full');
      final db = _newDiningDb(dir);
      await db.open();
      await db.addRecipe(
          name: '蛋炒饭',
          ingredients: const <Map<String, String>>[
            <String, String>{'name': '米饭', 'amount': '1碗'},
          ],
          steps: const <String>['炒']);
      final backup = FullSystemBackup(
        repositories: const <InventoryDomain, InventoryRepository>{},
      );
      // 空仓储域 map = 只有壳分区，合法（wardrobe/bedding/dining 同理）。
      final data = await backup.exportAll();
      final domains = data['domains'] as Map<String, Object?>;
      expect(domains.containsKey(FullSystemBackup.diningPartitionKey),
          isTrue, reason: '未注入 diningStore 也要有空壳分区');
      final diningPart = domains[FullSystemBackup.diningPartitionKey]
          as Map<String, Object?>;
      expect(diningPart['domain'], 'dining');
      expect(diningPart['schemaVersion'], DiningDatabase.version);
      // 空壳没有表键 → restoreResultText 报「暂无数据」。
      expect(backup.restoreResultText(data), contains('餐饮：暂无数据'));
      // 注入真库导出 → 分区带四表 + 行数描述。
      final backup2 = FullSystemBackup(
          repositories: const <InventoryDomain, InventoryRepository>{},
          diningStore: db);
      final data2 = await backup2.exportAll();
      final part2 = (data2['domains']
          as Map<String, Object?>)[FullSystemBackup.diningPartitionKey]
          as Map<String, Object?>;
      expect(part2.containsKey(DiningDatabase.tableRecipes), isTrue);
      expect(backup2.restoreResultText(data2), contains('1 道菜谱'));
      await db.close();
      dir.deleteSync(recursive: true);
    });
  });

  group('V68-推荐器（纯函数，红线：手动触发不自动生成）', () {
    test('⑩ byStock：够的排前 + 缺料计数排序 + 早午晚各 perMeal 道', () {
      final recipes = <Map<String, Object?>>[
        <String, Object?>{
          'name': 'A·缺三样',
          'ingredients_json': '番茄|1\n鸡蛋|2\n葱|1',
          'taste': '咸',
        },
        <String, Object?>{
          'name': 'B·缺一样',
          'ingredients_json': '鸡蛋|2',
          'taste': '咸',
        },
        <String, Object?>{
          'name': 'C·全够',
          'ingredients_json': '番茄|1',
          'taste': '咸',
        },
        <String, Object?>{
          'name': 'D·不用料',
          'ingredients_json': '',
          'taste': '甜',
        },
      ];
      final stock = <Map<String, Object?>>[
        <String, Object?>{'name': '番茄', 'status': 'ample'},
        <String, Object?>{'name': '用完的蛋', 'status': 'out'},
      ];
      final result = DiningRecommender.byStock(recipes, stock, perMeal: 2);
      final all = <String>[
        ...result['早餐']!
            .map((e) => (e['recipe'] as Map)['name'] as String),
        ...result['午餐']!
            .map((e) => (e['recipe'] as Map)['name'] as String),
        ...result['晚餐']!
            .map((e) => (e['recipe'] as Map)['name'] as String),
      ];
      // 够的（C/D）在前、缺一样（B）次之、缺三样（A）最后；每餐次 ≤2 道。
      expect(all.indexOf('C·全够'), lessThan(all.indexOf('B·缺一样')));
      expect(all.indexOf('B·缺一样'), lessThan(all.indexOf('A·缺三样')));
      for (final meal in result.values) {
        expect(meal.length, lessThanOrEqualTo(2));
      }
      // 缺料清单跟条目走（B 缺鸡蛋——蛋已用完不算库存）。
      final bEntry = result.values
          .expand((l) => l)
          .firstWhere((e) => (e['recipe'] as Map)['name'] == 'B·缺一样');
      expect(bEntry['missing'], <String>['鸡蛋']);
      // 空菜谱列表：三餐次全空不炸（sublist 边界）。
      final empty = DiningRecommender.byStock(const [], const []);
      expect(empty['早餐'], isEmpty);
      expect(empty['晚餐'], isEmpty);
    });

    test('⑪ byTaste：口味精确筛 + 上限 count + 缺料恒空', () {
      final recipes = <Map<String, Object?>>[
        <String, Object?>{'name': '辣1', 'ingredients_json': '', 'taste': '辣'},
        <String, Object?>{'name': '甜1', 'ingredients_json': '', 'taste': '甜'},
        <String, Object?>{'name': '辣2', 'ingredients_json': '', 'taste': '辣'},
        <String, Object?>{'name': '自定义·藤椒', 'ingredients_json': '',
            'taste': '藤椒'},
      ];
      final spicy = DiningRecommender.byTaste(recipes, '辣', count: 2);
      expect(spicy.length, 2);
      expect(spicy.every((e) => (e['missing'] as List).isEmpty), isTrue,
          reason: '想吃就推不看食材库，缺料清单恒空');
      final custom = DiningRecommender.byTaste(recipes, '藤椒');
      expect((custom.single['recipe'] as Map)['name'], '自定义·藤椒');
    });

    test('⑫ 文案：厨具五态/食材三态/餐次状态（UI 文案不带 Markdown）', () {
      expect(DiningCatalog.toolStatusLabel('washing'), '待洗');
      expect(DiningCatalog.toolStatusLabel('broken'), '损坏待修');
      expect(DiningCatalog.toolStatusLabel('buy'), '待采买');
      final now = DateTime.now().millisecondsSinceEpoch;
      expect(
        DiningCatalog.ingredientStatusLabel(<String, Object?>{
          'status': 'ample',
          'expire_at': now + 2 * 24 * 60 * 60 * 1000,
        }, now),
        contains('临期'),
      );
      expect(
        DiningCatalog.ingredientStatusLabel(
            <String, Object?>{'status': 'out'}, now),
        '已用完',
      );
      expect(
        DiningCatalog.ingredientStatusLabel(
            <String, Object?>{'status': 'ample'}, now),
        '充足',
      );
      expect(DiningCatalog.mealStatusLabel('todo'), '待做');
      expect(DiningCatalog.mealStatusLabel('eaten'), '已吃');
    });
  });

  group('V68-催办源', () {
    test('⑬ 临期食材 + 厨具催办合并进生活区；处理后消失', () async {
      final dir = _tmpDir('source');
      final db = _newDiningDb(dir);
      await db.open();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      // 临期食材一条 + 待洗厨具一条 + 干净厨具一条（不该出现）。
      await db.addIngredient(
          name: '临期奶', category: 'dairy', quantity: 1,
          expireAt: nowMs + 2 * 24 * 60 * 60 * 1000);
      final toolId = await db.addTool(name: '炒锅', category: 'pot');
      await db.setToolStatus(toolId, DiningDatabase.toolWashing);
      // 拨回 2 天前（超 1 天阈值才催——刚切状态不催）。
      await (await db.open()).update(DiningDatabase.tableTools,
          <String, Object?>{
            'status_changed_at':
                nowMs - 2 * 24 * 60 * 60 * 1000,
          },
          where: 'id = ?',
          whereArgs: <Object?>[toolId]);
      await db.addTool(name: '干净的碗', category: 'tableware');
      final source = DiningReminderSource(db);
      expect(source.id, 'dining_care_life');
      expect(source.displayName, '生活区·餐饮待处理');
      final entries = await source.loadEntries();
      final titles = entries.map((e) => e.title).toList();
      expect(titles.where((t) => t.contains('临期奶')), hasLength(1));
      expect(titles.where((t) => t.contains('炒锅')), hasLength(1));
      expect(titles.where((t) => t.contains('干净的碗')), isEmpty);
      // 条目全落生活区。
      expect(entries.every((e) => e.domain == InventoryDomain.life), isTrue);
      // 改状态后消失（数据驱动）。
      await db.setToolStatus(toolId, DiningDatabase.toolClean);
      final after = await source.loadEntries();
      expect(after.map((e) => e.title).where((t) => t.contains('炒锅')),
          isEmpty);
      await db.close();
      dir.deleteSync(recursive: true);
    });
  });

  group('V68-接线锁（源码级）', () {
    test('⑭ 模块注册表：餐饮占位转正（kind=dining，id/label 不变）', () {
      final life = modulesOf(InventoryDomain.life);
      final dining = life.firstWhere((m) => m.id == 'dining');
      expect(dining.kind, ModuleKind.dining);
      expect(dining.label, '餐饮');
      expect(moduleById(InventoryDomain.life, 'dining'), same(dining));
    });

    test('⑮ home_page：dining 分派 DiningHubPage + 催办源注册 + 概况/备份传递',
        () {
      final src = codeOnly('lib/ui/home_page.dart');
      // 分派：底栏「餐饮」→ DiningHubPage（store 未注入保持占位）。
      expect(src, contains('case ModuleKind.dining:'));
      expect(
          src.contains('DiningHubPage(') &&
              src.contains('store: widget.diningStore!') &&
              src.contains('tabSignal: _diningTabSignal'),
          isTrue,
          reason: '+45 返工：DiningHubPage 分派带全局侧栏四签信号');
      // 催办源注册（漏接 = 日报/概览缺餐饮段，V4.1.5 同款教训）。
      expect(src, contains('DiningReminderSource(widget.diningStore!)'));
      // 全系统备份与数据管理注入（接线教训：组合根漏传 = 功能静默消失）。
      expect(src, contains('diningStore: widget.diningStore,'));
      // 概况餐饮段存在。
      expect(src, contains('diningRecipeCount: recipeCount,'));
      // dbFiles 枚举含 dining.db（本地存储段）。
      expect(src, contains("'dining.db'"));
    });

    test('⑯ main.dart：建库 + 催办源 + 传递链（三处齐全）', () {
      final src = codeOnly('lib/main.dart');
      expect(src, contains('final dining = DiningDatabase();'));
      expect(src, contains('DiningReminderSource(dining)'));
      expect(src, contains('diningStore: dining,'));
    });

    test('⑰ 数据管理区⑦：餐饮备份/恢复按钮与置灰键', () {
      final src = codeOnly('lib/ui/data_management_page.dart');
      expect(src, contains('data_section_dining'));
      expect(src, contains('data_dining_backup'));
      expect(src, contains('data_dining_restore'));
      expect(src, contains('_shareDiningBackup'));
      expect(src, contains('_restoreDining'));
    });

    test('⑱ 概况餐饮段：区块 key 与三态/厨具行', () {
      final src = codeOnly('lib/ui/data_overview_page.dart');
      expect(src, contains("data_overview_dining"));
      expect(src, contains('diningRecipeCount'));
      expect(src, contains('diningIngredientExpiring'));
      expect(src, contains('diningToolBroken'));
    });

    test('⑲ 今日饮食页红线：手动生成按钮存在、不自动生成', () {
      final src = codeOnly('lib/ui/dining_pages.dart');
      expect(src, contains('dining_generate_button'));
      // +46 返工：模块侧栏已删，四签导航移交全局 ☰（key 在 home_page，
      // 由㉑锁定）；hub 内不再有 dining_hub_tab_*（防回潮）。
      final hub = codeOnly('lib/ui/dining_hub_page.dart');
      expect(hub.contains('dining_hub_tab_today'), isFalse);
      expect(hub.contains('dining_hub_tab_recipes'), isFalse);
      expect(hub.contains('dining_hub_tab_ingredients'), isFalse);
      expect(hub.contains('dining_hub_tab_tools'), isFalse);
      // 今日饮食默认落位（进入容器默认 tab=today）。
      expect(hub, contains('_DiningTab.today'));
    });

    test('⑳ 餐次编辑不碰状态 + 换照片入口（PM 口径可改照片）', () {
      final src = codeOnly('lib/ui/dining_pages.dart');
      // 编辑保存走 updateMeal（数据层不写 status）。
      expect(src, contains('await widget.store.updateMeal('));
      // 换照片入口 key（编辑弹窗）。
      expect(src, contains('dining_meal_pick_photo'));
    });

    test('㉑ +45 返工锁：全局侧栏餐饮四签接线（真机验收 bug：全局 ☰ 对'
        '餐饮仍渲染「建设中」占位——V3.5 老逻辑，+44 转正漏改）', () {
      final home = codeOnly('lib/ui/home_page.dart');
      // 全局抽屉渲染四签 tile（与 hub 抽屉同文案同序）。
      expect(home, contains('drawer_dining_tab_today'));
      expect(home, contains('drawer_dining_tab_recipes'));
      expect(home, contains('drawer_dining_tab_ingredients'));
      expect(home, contains('drawer_dining_tab_tools'));
      // 点击 → pop 全局抽屉 + 通知 hub 切子页（信号 0..3 与枚举序对应）。
      expect(home, contains('_diningTabSignal.value = 0'));
      expect(home, contains('_diningTabSignal.value = 1'));
      expect(home, contains('_diningTabSignal.value = 2'));
      expect(home, contains('_diningTabSignal.value = 3'));
      expect(home, contains('tabSignal: _diningTabSignal'));
      // hub 侧：接收信号按枚举序切子页（+46：模块侧栏已删，不再 closeDrawer）。
      final hub = codeOnly('lib/ui/dining_hub_page.dart');
      expect(hub, contains('tabSignal?.addListener(_onTabSignal)'));
      expect(hub, contains('_DiningTab.values[v]'));
      expect(hub.contains('closeDrawer()'), isFalse,
          reason: '+46 起模块无抽屉，不应再有 closeDrawer');
    });
  });
}
