// V4.4.4（+43 衣橱返工）专项测试——PM 真机验收三条返工。
//
// 三条：
// ① 推荐穿搭带照片：推荐每件物品渲染照片（photo_path 随数据带出），
//   没照片 Icon 占位兜底（不是纯文字）。
// ② 条目可编辑：详情弹窗编辑入口，全字段可改；保存后列表/详情同步；
//   编辑不碰状态字段（流转记录不丢）。
// ③ 衣服子类新增「套装」：suit 归衣服大类（状态流转/搭配/推荐/催办
//   与上装下装同口径）；录入两级品类（先大类后子类）；推荐时套装作为
//   一件衣服参与筛选；概况页四类分布不变（衣服总数含套装）。
//
// 红线（三条共用）：纯本地不联网、独立库不进仓储、不自动生成/归类。
// 范式（沿用 v65）：数据层真库 = sqflite ffi + 临时目录 + 纯 test()；
// 推荐器/文案 = 纯函数直测；接线 = 源码级锁（剥行注释）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:home_inventory/data/wardrobe_database.dart';
import 'package:home_inventory/domain/backup_integrity.dart';
import 'package:home_inventory/domain/wardrobe_catalog.dart';

Directory _tmpDir() => Directory.systemTemp.createTempSync('v66_wardrobe_');

WardrobeDatabase _newDb(Directory dir) => WardrobeDatabase(
      injectedFactory: databaseFactoryFfi,
      injectedPath:
          '${dir.path}${Platform.pathSeparator}wardrobe_${dir.hashCode}.db',
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('V66-返工③：五类平级（+44 口径改写：帽子入列、无二级子类）', () {
    test('① hat 入品类白名单：addItem 成功 + 数据可查（+44 五类改写）', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      // +44：五类平级新增「帽子」；旧细类值（top 等）仍在兼容白名单。
      final id = await db.addItem(
          name: '渔夫帽', category: 'hat', season: 'summer', color: '米色');
      expect(id, greaterThan(0));
      final it = await db.itemById(id);
      expect(it?['category'], 'hat');
      expect(it?['status'], WardrobeDatabase.statusClean);
      // 状态流转与其他品类同口径：转待护 → care。
      await db.setItemStatus(id, WardrobeDatabase.statusCare);
      expect((await db.itemById(id))?['status'], WardrobeDatabase.statusCare);
      // 旧细类值仍可录（旧数据兼容白名单；新录入 UI 只产五类值）。
      final legacyId = await db.addItem(
          name: '旧衬衫', category: 'top', season: 'spring');
      expect(legacyId, greaterThan(0));
      await db.close();
      dir.deleteSync(recursive: true);
    });

    test('② 五类文案映射 + 旧细类归一（+44 改写）', () {
      // 五类 care 文案（PM 口径）：衣服·待洗/鞋·待擦/帽子·待护/包·待理/配饰·待护。
      expect(WardrobeCatalog.statusLabel(
          WardrobeDatabase.statusCare, 'clothes'), '待洗');
      expect(WardrobeCatalog.statusLabel(
          WardrobeDatabase.statusCare, 'shoes'), '待擦');
      expect(WardrobeCatalog.statusLabel(
          WardrobeDatabase.statusCare, 'hat'), '待护');
      expect(WardrobeCatalog.statusLabel(
          WardrobeDatabase.statusCare, 'bag'), '待理');
      expect(WardrobeCatalog.statusLabel(
          WardrobeDatabase.statusCare, 'accessory'), '待护');
      // 旧细类归一后同文案（旧数据行不改库）。
      expect(WardrobeCatalog.normalizeCategory('suit'), 'clothes');
      expect(WardrobeCatalog.normalizeCategory('top'), 'clothes');
      expect(WardrobeCatalog.statusLabel(
          WardrobeDatabase.statusCare, 'suit'), '待洗');
      // PM +43 验收口径保留为 legacy 展示：旧套装数据仍显示「衣服·套装」。
      expect(WardrobeCatalog.displayLabel('suit'), '衣服·套装');
      // 五类直出。
      expect(WardrobeCatalog.displayLabel('clothes'), '衣服');
      expect(WardrobeCatalog.displayLabel('hat'), '帽子');
      expect(WardrobeCatalog.displayLabel('bag'), '包');
      // 催办文案同口径（帽子待护）。
      expect(WardrobeCatalog.careUrgeLabel(
          name: '渔夫帽', category: 'hat', waitDays: 4),
          '渔夫帽 · 待护 · 第4天');
    });

    test('③ 推荐：必选上装+下装+鞋或套装+鞋（+50 口径改写）', () {
      Map<String, Object?> it(int id, String cat, {int? lastUsed}) =>
          <String, Object?>{
            'id': id,
            'name': '物件$id',
            'category': cat,
            'season': 'autumn',
            'occasion': 'daily',
            'status': WardrobeDatabase.statusClean,
            'last_used_at': lastUsed,
            'created_at': id,
            'photo_path': null,
          };
      // +50 必选三件套：上装+下装+鞋；帽子/包有则配（轮换）。
      final sets = WardrobeRecommender.recommend(<Map<String, Object?>>[
        it(1, 'top'), it(2, 'bottom'), it(3, 'shoes'), it(4, 'hat'), it(5, 'bag'),
      ]);
      expect(sets.length, 1);
      expect(sets.single.first['id'], 1);
      // 套内有鞋有帽（必选+有则配）。
      expect(sets.single.any((p) => p['category'] == 'shoes'), isTrue);
      expect(sets.single.any((p) => p['category'] == 'hat'), isTrue);
      // +50：连衣裙单件顶替上下装，也须配鞋；top 单件不成套。
      final two = WardrobeRecommender.recommend(<Map<String, Object?>>[
        it(1, 'top', lastUsed: 100), it(2, 'dress'), it(3, 'shoes'),
      ], maxSets: 3);
      expect(two.length, 1);
      // dress 顶替主体——确定性可测。
      expect(two[0].first['category'], 'dress');
      // 缺主体 → 绝不硬凑；缺鞋照常出套 + 提示缺项。
      expect(WardrobeRecommender.recommend(
          <Map<String, Object?>>[it(11, 'shoes'), it(12, 'hat')]), isEmpty);
      final noShoes = WardrobeRecommender.recommend(
          <Map<String, Object?>>[it(9, 'top'), it(10, 'bottom')]);
      expect(noShoes.length, 1);
      expect(WardrobeRecommender.missingHint(noShoes.single),
          '缺上装内衣、缺下装内衣、缺鞋子、缺袜子');
    });

    test('④ 概况聚合口径：五类平级直出（旧细类归一并入衣服，+44 改写）', () {
      // 概况页 wardrobeByCategory 按 normalizeCategory 聚合（home_page 同款）：
      // 旧细类并入衣服，五类分布键不变（PM 口径：五类分布含帽子）。
      const byCategory = <String, int>{
        'clothes': 2, 'hat': 1, 'shoes': 3, 'bag': 1, 'accessory': 4,
      };
      final byMain = <String, int>{};
      byCategory.forEach((cat, n) {
        final c = WardrobeCatalog.normalizeCategory(cat);
        byMain[c] = (byMain[c] ?? 0) + n;
      });
      expect(byMain[WardrobeCatalog.catClothes], 2);
      expect(byMain[WardrobeCatalog.catHat], 1); // 帽子独立一类。
      expect(byMain.keys.length, 5); // 五类平级。
      // 旧细类也归一进衣服（top→clothes）。
      const legacy = <String, int>{'top': 2, 'suit': 1, 'shoes': 3};
      final legacyMain = <String, int>{};
      legacy.forEach((cat, n) {
        final c = WardrobeCatalog.normalizeCategory(cat);
        legacyMain[c] = (legacyMain[c] ?? 0) + n;
      });
      expect(legacyMain[WardrobeCatalog.catClothes], 3);
      expect(legacyMain.keys.length, 2);
    });
  });

  group('V66-返工②：条目编辑', () {
    test('⑤ updateItem 全字段编辑生效；status/status_changed_at 不变（流转不丢）',
        () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      final id = await db.addItem(
          name: '白衬衫', category: 'top', season: 'spring', color: '白色');
      await db.setItemStatus(id, WardrobeDatabase.statusCare); // 流转一次。
      final before = (await db.itemById(id))!;
      final statusBefore = before['status'] as String;
      final changedAtBefore = before['status_changed_at'] as int;

      await Future<void>.delayed(const Duration(milliseconds: 5));
      await db.updateItem(id,
          name: '白衬衫（改名）',
          category: 'top',
          season: 'autumn',
          color: '米白',
          style: '通勤简约',
          occasion: 'commute');

      final after = (await db.itemById(id))!;
      // 名称/季节/颜色/风格/场合全改。
      expect(after['name'], '白衬衫（改名）');
      expect(after['season'], 'autumn');
      expect(after['color'], '米白');
      expect(after['style'], '通勤简约');
      expect(after['occasion'], 'commute');
      // 流转记录不丢：状态与计时起点原样。
      expect(after['status'], statusBefore);
      expect(after['status_changed_at'], changedAtBefore);
      // updated_at 前进（列表按它排序 → 保存后列表同步）。
      expect(after['updated_at'] as int, greaterThan(before['updated_at'] as int));
      await db.close();
      dir.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('⑥ 编辑可改品类（含转套装）与照片路径；位置可改可清', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      final closet = await db.addLocation('主卧衣柜');
      final shelf = await db.addLocation('第二层', parentId: closet);
      final id = await db.addItem(
          name: '针织开衫', category: 'top', season: 'autumn',
          locationId: shelf);
      // 品类转套装（编辑口径：品类可改）+ 照片更新 + 挪位置。
      await db.updateItem(id,
          name: '针织开衫',
          category: 'suit',
          season: 'autumn',
          photoPath: 'w_123.jpg',
          locationId: closet);
      final it = (await db.itemById(id))!;
      expect(it['category'], 'suit');
      expect(it['photo_path'], 'w_123.jpg');
      expect(it['location_id'], closet);
      // 再编辑不传照片参数 → 不误清空？updateItem 口径：photoPath 必传，
      // UI 表单从 existing 回填 photoName，所以这里验证回填契约——
      // 不传（null）=清空照片（显式语义），位置 null=不指定（同显式）。
      await db.updateItem(id,
          name: '针织开衫', category: 'suit', season: 'autumn');
      final cleared = (await db.itemById(id))!;
      expect(cleared['photo_path'], isNull);
      expect(cleared['location_id'], isNull);
      await db.close();
      dir.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('⑦ 编辑非法值仍拒：品类/季节白名单校验在 updateItem 同样生效', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      final id = await db.addItem(
          name: '白衬衫', category: 'top', season: 'spring');
      expect(() async => await db.updateItem(id,
          name: 'x', category: 'suit_x', season: 'spring'),
          throwsArgumentError);
      expect(() async => await db.updateItem(id,
          name: 'x', category: 'top', season: 'mid_autumn'),
          throwsArgumentError);
      expect(() async => await db.updateItem(id,
          name: '  ', category: 'top', season: 'spring'),
          throwsArgumentError);
      await db.close();
      dir.deleteSync(recursive: true);
    });
  });

  group('V66-返工①：推荐/搭配带照片', () {
    test('⑧ 推荐数据带 photo_path：真库查询行含照片字段（有照片值非空）', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      final withPhoto = await db.addItem(
          name: '风衣', category: 'outer', season: 'autumn',
          photoPath: 'w_456.jpg');
      final noPhoto = await db.addItem(
          name: '黑裤', category: 'bottom', season: 'autumn');
      final rows = await db.items(
          category: 'outer', season: 'autumn', status: WardrobeDatabase.statusClean);
      expect(rows, hasLength(1));
      // SELECT i.* 全字段——photo_path 随推荐候选数据带出（前端渲染照片）。
      expect(rows.single['id'], withPhoto);
      expect(rows.single['photo_path'], 'w_456.jpg');
      // 无照片件 photo_path 为 null（前端走占位兜底）。
      final rows2 = await db.items(
          category: 'bottom', season: 'autumn', status: WardrobeDatabase.statusClean);
      expect(rows2.single['photo_path'], isNull);
      // 两件都能进推荐候选（干净+当季）+ 必选鞋子 → 出一套。
      final candidates = <Map<String, Object?>>[
        ...rows,
        ...rows2,
        <String, Object?>{
          'id': 900, 'category': 'shoes', 'name': '黑鞋',
          'photo_path': null, 'season': 'autumn', 'status': 'clean',
        },
      ];
      final sets = WardrobeRecommender.recommend(candidates);
      // +50 口径：outer（外套）作配件、bottom（下装）单独不成主体，
      // 无上装 → 凑不出套（绝不硬凑）；下面补上装验照片字段带出。
      expect(sets.isEmpty, isTrue);
      final withTop = <Map<String, Object?>>[
        ...candidates,
        <String, Object?>{
          'id': 901, 'category': 'top', 'name': '上衣',
          'photo_path': null, 'season': 'autumn', 'status': 'clean',
        },
      ];
      final sets2 = WardrobeRecommender.recommend(withTop);
      expect(sets2.length, 1);
      // 套内每件都带 photo_path 字段（有值或 null）——渲染接口成立。
      for (final s in sets2) {
        for (final p in s) {
          expect(p.keys, contains('photo_path'));
        }
      }
      // 有照片的候选（outer 作配件进套）照片字段带出。
      expect(sets2.any((s) => s.any((p) => p['photo_path'] == 'w_456.jpg')),
          isTrue);
      expect(noPhoto, greaterThan(0));
      await db.close();
      dir.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('⑨ 搭配明细 JOIN 行同样带 photo_path（照片渲染同口径）', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      final a = await db.addItem(
          name: '白衬衫', category: 'top', season: 'all',
          photoPath: 'w_789.jpg');
      final b = await db.addItem(
          name: '黑裤', category: 'bottom', season: 'all');
      final outfitId = await db.addOutfit('通勤套', <int>[a, b]);
      final pieces = await db.outfitItemsOf(outfitId);
      expect(pieces, hasLength(2));
      expect(pieces.firstWhere((p) => p['id'] == a)['photo_path'], 'w_789.jpg');
      expect(pieces.firstWhere((p) => p['id'] == b)['photo_path'], isNull);
      await db.close();
      dir.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));
  });

  group('V66-备份兼容（套装数据）', () {
    test('⑩ suit 条目备份导出→完整性校验通过→恢复往返保真', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      final id = await db.addItem(
          name: '灰色西装套装', category: 'suit', season: 'autumn');
      final backup = await db.exportBackup();
      expect(backup['kind'], 'wardrobe');
      // 白名单加 suit 后完整性校验无品类异常。
      final issues = BackupIntegrity.validateWardrobeBackup(backup);
      expect(issues, isEmpty);
      // 换库恢复 → 品类与软删状态保真。
      final dir2 = _tmpDir();
      final db2 = _newDb(dir2);
      await db2.restoreBackup(backup);
      final it = await db2.itemById(id);
      expect(it?['category'], 'suit');
      expect(it?['name'], '灰色西装套装');
      await db.close();
      await db2.close();
      dir.deleteSync(recursive: true);
      dir2.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));
  });

  group('V66-接线与UI口径（源码级锁）', () {
    // 剥行注释（v55/v65 范式）：防注释误伤断言。
    String codeOnly(String path) => File(path)
        .readAsLinesSync()
        .where((l) => !l.trimLeft().startsWith('//'))
        .join('\n');

    test('⑪ UI锁①：详情弹窗编辑入口 + 点卡片进详情（编辑可点得到）', () {
      final src = codeOnly('lib/ui/wardrobe_page.dart');
      // 详情弹窗存在且有编辑按钮。
      expect(src.contains('_showItemDetail'), isTrue);
      expect(src.contains("onTap: () => _showItemDetail(it)"), isTrue);
      expect(src.contains("Key('wardrobe_detail_edit_"), isTrue);
      // 编辑按钮打开既有表单（复用编辑逻辑，不另起炉灶）。
      expect(src.contains('Navigator.pop(sheetContext);'), isTrue);
      expect(src.contains('_showItemForm(it);'), isTrue);
    });

    test('⑫ UI锁②：推荐/搭配逐件照片渲染（Image.file + 占位兜底）', () {
      final src = codeOnly('lib/ui/wardrobe_page.dart');
      // 单件行渲染器存在且被推荐卡与搭配卡共用。
      expect(src.contains('Widget _pieceRow'), isTrue);
      expect(src.contains('for (final p in set) _pieceRow(p)'), isTrue);
      expect(src.contains('for (final p in pieces) _pieceRow(p)'), isTrue);
      // 有照片 Image.file，无照片 Icon 占位（不是纯文字）。
      expect(src.contains('Image.file(photo'), isTrue);
      expect(src.contains('Icons.checkroom'), isTrue);
    });

    test('⑬ UI锁③：录入五类平级 + 衣服子类两级恢复（+47 改写：PM 拍板）', () {
      final src = codeOnly('lib/ui/wardrobe_page.dart');
      // +44 曾按「无二级子类」删两级大类 chips（wardrobe_group_chips/
      // _categoriesOfGroup 不回来）；+47 PM 拍板恢复的是「衣服大类下
      // 的子类行」，不是旧两级大类模式。
      expect(src.contains("Key('wardrobe_group_chips')"), isFalse);
      expect(src.contains('_categoriesOfGroup'), isFalse);
      // 五类平级直选（wardrobe_category_chips 遍历 mainCategories）。
      expect(src.contains("Key('wardrobe_category_chips')"), isTrue);
      expect(src.contains('WardrobeCatalog.mainCategories'), isTrue);
      // +47：衣服大类下子类 chips 行 + 保存落细类值 + 回填。
      expect(src.contains("Key('wardrobe_subcategory_chips')"), isTrue);
      expect(src.contains('WardrobeCatalog.clothesSubCategories'), isTrue);
      expect(src.contains('isClothesSub(rawCategory)'), isTrue);
      expect(src.contains('final String savedCategory'), isTrue);
      // 筛选同口径五类直选。
      expect(src.contains('_normCat'), isTrue);
      // 数据层白名单与映射层锁。
      final dbSrc = codeOnly('lib/data/wardrobe_database.dart');
      expect(dbSrc.contains("'clothes', 'shoes', 'hat', 'bag', 'accessory',"),
          isTrue);
      expect(dbSrc.contains('validCategoryValues'), isTrue);
      final catSrc = codeOnly('lib/domain/wardrobe_catalog.dart');
      expect(catSrc.contains("catHat = 'hat'"), isTrue);
      expect(catSrc.contains('normalizeCategory'), isTrue);
      expect(catSrc.contains("catHat: '帽子'"), isTrue);
      // +50 推荐器：原始细类分槽（不归一）+ 必选三件套。
      expect(catSrc.contains("const top = 'top'"), isTrue);
      expect(catSrc.contains("sets any"), isFalse);
      expect(catSrc.contains('tops.isNotEmpty && bottoms.isNotEmpty'), isTrue);
    });

    test('⑭ 旧交互不丢：长按删物品/长按删搭配/改状态菜单保留', () {
      final src = codeOnly('lib/ui/wardrobe_page.dart');
      expect(src.contains('onLongPress: () => _confirmDeleteItem(it)'), isTrue);
      expect(src.contains('onLongPress: () async {'), isTrue);
      expect(src.contains('deleteOutfit(id)'), isTrue);
      expect(src.contains("Key('wardrobe_status_button_"), isTrue);
    });

    test('⑮ +47 锁：衣服子类恢复——目录层三保证（旧数据直显/聚合不受影响/五类不破坏）', () {
      final catSrc = codeOnly('lib/domain/wardrobe_catalog.dart');
      // 子类列表与显示名（chips 用，不带「衣服·」前缀）。
      expect(catSrc.contains('clothesSubCategories'), isTrue);
      expect(catSrc.contains("subCategoryLabels = _legacyLabels"), isTrue);
      expect(catSrc.contains('isClothesSub'), isTrue);
      // 归一不变：top/bottom/outer/dress/suit → clothes
      //（筛选/概况/推荐聚合口径不受子类恢复影响）。
      expect(catSrc.contains("'top': catClothes"), isTrue);
      expect(catSrc.contains("'bottom': catClothes"), isTrue);
      expect(catSrc.contains("'suit': catClothes"), isTrue);
      // 五类主品类不动。
      expect(catSrc.contains("catClothes: '衣服'"), isTrue);
      expect(catSrc.contains("catHat: '帽子'"), isTrue);
    });
  });
}
