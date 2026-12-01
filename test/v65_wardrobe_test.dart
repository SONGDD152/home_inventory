// V4.4.3（+42 衣橱模块）专项测试。
//
// 范式（沿用 v63/v64 + v60 + v55 教训）：
// * 数据层真库测试 = sqflite ffi + 临时目录 + 纯 test()（widget + ffi 会卡死 FakeAsync）；
// * 推荐器/文案映射 = 纯函数直测（无 IO）；
// * 接线 = 源码级锁（剥行注释，防「方法存在≠接线存在」第四次复发）；
// * 备份往返 = 真库导出→换库恢复→逐表核对（含软删保真）。
//
// 覆盖（PM 回执八块）：
// ①品类录入与基础信息 ②独立位置体系（柜/层/格，不跟仓储混）
// ③状态管理（底层三态、按品类文案、最近使用、催办3天）
// ④搭配组合与「今天穿这套」 ⑤推荐纯函数（筛季节→场合→干净→组合2~3套）
// ⑥换季提醒（只提醒不动数据） ⑦备份（单域往返+全系统分区+完整性校验）
// ⑧红线（独立库、不进仓储、版本号）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:home_inventory/data/wardrobe_database.dart';
import 'package:home_inventory/domain/backup_integrity.dart';
import 'package:home_inventory/domain/full_system_backup.dart';
import 'package:home_inventory/domain/wardrobe_catalog.dart';

Directory _tmpDir() => Directory.systemTemp.createTempSync('v65_wardrobe_');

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

  group('V65-数据层：建库与物品 CRUD', () {
    test('① wardrobe.db 首建 v1：四表齐、版本=1', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      await db.open();
      expect(WardrobeDatabase.version, 1);
      final tables = await (await db.open()).rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' "
          "AND name LIKE 'wardrobe_%'");
      expect(
        tables.map((t) => t['name']).toSet(),
        containsAll(<String>[
          WardrobeDatabase.tableLocations,
          WardrobeDatabase.tableItems,
          WardrobeDatabase.tableOutfits,
          WardrobeDatabase.tableOutfitItems,
        ]),
      );
      await db.close();
      dir.deleteSync(recursive: true);
    });

    test('② 添加/编辑物品：白名单校验（品类/季节/场合非法即拒）', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      final id = await db.addItem(
          name: '白衬衫', category: 'top', season: 'spring', color: '白色');
      expect(id, greaterThan(0));
      final it = await db.itemById(id);
      expect(it?['status'], WardrobeDatabase.statusClean);
      expect(it?['photo_path'], isNull); // 照片可选：无照片为 null。

      expect(() async => await db.addItem(
            name: 'x',
            category: 'not_a_cat',
            season: 'spring',
          ), throwsArgumentError);
      expect(() async => await db.addItem(
            name: 'x', category: 'top', season: 'mid_autumn'),
          throwsArgumentError);
      expect(() async => await db.addItem(
            name: 'x', category: 'top', season: 'spring', occasion: 'party'),
          throwsArgumentError);
      expect(() async => await db.addItem(name: '  ', category: 'top', season: 'spring'),
          throwsArgumentError);
      await db.close();
      dir.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('③ 状态切换：三态合法、非法状态拒、status_changed_at 刷新', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      final id = await db.addItem(name: '皮鞋', category: 'shoes', season: 'all');
      final before = (await db.itemById(id))!['status_changed_at'] as int;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await db.setItemStatus(id, WardrobeDatabase.statusCare);
      final after = (await db.itemById(id))!;
      expect(after['status'], WardrobeDatabase.statusCare);
      expect((after['status_changed_at'] as int), greaterThan(before));
      expect(() async => await db.setItemStatus(id, 'burned'),
          throwsArgumentError);
      await db.close();
      dir.deleteSync(recursive: true);
    });

    test('④ 独立位置体系：柜/层/格三级、悬空 parent 拒、有子/有物拒删', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      final closet = await db.addLocation('主卧衣柜');
      final shelf = await db.addLocation('第二层', parentId: closet);
      final box = await db.addLocation('左格', parentId: shelf);

      expect(() async => await db.addLocation('x', parentId: 99999),
          throwsArgumentError);

      final id = await db.addItem(
          name: '黑裤', category: 'bottom', season: 'all', locationId: box);
      // 有物品拒删。
      expect(() async => await db.deleteLocation(box), throwsArgumentError);
      // 有子位置拒删。
      expect(() async => await db.deleteLocation(closet), throwsArgumentError);
      // 空位置可删。
      final empty = await db.addLocation('空格', parentId: shelf);
      await db.deleteLocation(empty);
      final locs = await db.allLocations();
      expect(locs.where((l) => l['id'] == empty), isEmpty);
      // 物品位置不受影响（独立体系，不跟仓储混）。
      expect((await db.itemById(id))?['location_id'], box);
      await db.close();
      dir.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));
  });

  group('V65-催办与统计口径', () {
    test('⑤ 催办 3 天边界：超 3 天进催办、按等待倒序', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      final a = await db.addItem(name: '白衬衫', category: 'top', season: 'all');
      final b = await db.addItem(name: '黑裤', category: 'bottom', season: 'all');
      await db.setItemStatus(a, WardrobeDatabase.statusCare);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await db.setItemStatus(b, WardrobeDatabase.statusCare);
      // 刚转 care（<3 天）：不催。
      expect(db.careItemsOverDays(), completes);
      final fresh = await db.careItemsOverDays();
      expect(fresh, isEmpty);

      // 直改 DB 模拟「4 天前转的 care」。
      final old = DateTime.now().millisecondsSinceEpoch -
          4 * 24 * 60 * 60 * 1000;
      final raw = await db.open();
      await raw.update(WardrobeDatabase.tableItems,
          <String, Object?>{'status_changed_at': old},
          where: 'id = ?', whereArgs: <Object?>[b]);
      final overdue = await db.careItemsOverDays();
      expect(overdue.map((r) => r['name']), <String>['黑裤']); // 等最久的在前。
      // 第 3 天整（阈值内）不催。
      final three = DateTime.now().millisecondsSinceEpoch -
          3 * 24 * 60 * 60 * 1000 + 60000;
      await raw.update(WardrobeDatabase.tableItems,
          <String, Object?>{'status_changed_at': three},
          where: 'id = ?', whereArgs: <Object?>[b]);
      expect(await db.careItemsOverDays(), isEmpty);
      await db.close();
      dir.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('⑥ 品类/季节统计 + 久未用（90 天口径）', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      await db.addItem(name: 'a', category: 'top', season: 'spring');
      await db.addItem(name: 'b', category: 'top', season: 'summer');
      await db.addItem(name: 'c', category: 'shoes', season: 'all');
      final byCat = await db.countByCategory();
      expect(byCat['top'], 2);
      expect(byCat['shoes'], 1);
      final bySeason = await db.countBySeason();
      expect(bySeason['spring'], 1);
      expect(bySeason['all'], 1);
      expect(await db.totalCount(), 3);

      // 久未用：clean 且创建超 90 天。
      final stale = await db.staleItems();
      expect(stale, isEmpty); // 刚建的不算。
      final raw = await db.open();
      final old = DateTime.now().millisecondsSinceEpoch -
          91 * 24 * 60 * 60 * 1000;
      await raw.update(WardrobeDatabase.tableItems,
          <String, Object?>{'created_at': old},
          where: 'name = ?', whereArgs: <Object?>['a']);
      final now = await db.staleItems();
      expect(now.map((r) => r['name']), <String>['a']);
      await db.close();
      dir.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('⑦ 软删：不进列表/统计，itemById 为空', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      final id = await db.addItem(name: '旧包', category: 'bag', season: 'all');
      await db.deleteItem(id);
      expect(await db.itemById(id), isNull);
      expect(await db.totalCount(), 0);
      expect((await db.items()), isEmpty);
      await db.close();
      dir.deleteSync(recursive: true);
    });
  });

  group('V65-搭配', () {
    test('⑧ 搭配增删改：明细 JOIN、软删搭配后明细不出现', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      final top = await db.addItem(name: '白衬衫', category: 'top', season: 'all');
      final bottom = await db.addItem(name: '黑裤', category: 'bottom', season: 'all');
      final shoes = await db.addItem(name: '乐福鞋', category: 'shoes', season: 'all');
      final outfitId = await db.addOutfit('通勤套', <int>[top, bottom, shoes]);
      // 空明细/空名拒。
      expect(() async => await db.addOutfit('空套', <int>[]), throwsArgumentError);
      expect(() async => await db.addOutfit('  ', <int>[top]), throwsArgumentError);

      final outfits = await db.outfits();
      expect(outfits.single['piece_count'], 3);
      final pieces = await db.outfitItemsOf(outfitId);
      expect(pieces.map((p) => p['name']), containsAll(<String>['白衬衫', '黑裤', '乐福鞋']));

      // 软删搭配 → 列表不含、明细 JOIN 过滤为空；明细行本体仍在。
      await db.deleteOutfit(outfitId);
      expect(await db.outfits(), isEmpty);
      expect(await db.outfitItemsOf(outfitId), isEmpty);
      await db.close();
      dir.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('⑨ 「今天穿这套」逐件 care + 记最近使用（setMark 组合）', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      final top = await db.addItem(name: '白衬衫', category: 'top', season: 'all');
      final shoes = await db.addItem(name: '皮鞋', category: 'shoes', season: 'all');
      // 用户显式动作（红线：不是自动归类）。
      await db.setItemStatus(top, WardrobeDatabase.statusCare);
      await db.markUsed(top);
      await db.setItemStatus(shoes, WardrobeDatabase.statusCare);
      await db.markUsed(shoes);
      final t = (await db.itemById(top))!;
      final s = (await db.itemById(shoes))!;
      expect(t['status'], WardrobeDatabase.statusCare);
      expect(t['last_used_at'], isNotNull);
      expect(s['status'], WardrobeDatabase.statusCare);
      expect(s['last_used_at'], isNotNull);
      // 展示文案按品类：衣服·待洗 / 鞋·待擦。
      expect(WardrobeCatalog.statusLabel(
          WardrobeDatabase.statusCare, 'top'), '待洗');
      expect(WardrobeCatalog.statusLabel(
          WardrobeDatabase.statusCare, 'shoes'), '待擦');
      expect(WardrobeCatalog.statusLabel(
          WardrobeDatabase.statusCare, 'bag'), '待理');
      expect(WardrobeCatalog.statusLabel(
          WardrobeDatabase.statusCare, 'accessory'), '待护');
      await db.close();
      dir.deleteSync(recursive: true);
    });
  });

  group('V65-推荐与文案纯函数', () {
    Map<String, Object?> item(int id, String cat, {String season = 'autumn',
        String occasion = 'commute', int? lastUsed}) => <String, Object?>{
          'id': id,
          'name': '件$id',
          'category': cat,
          'season': season,
          'occasion': occasion,
          'status': WardrobeDatabase.statusClean,
          'last_used_at': lastUsed,
          'created_at': id,
        };

    test('⑩ recommend：衣服主体+配件槽位出多套（+44 五类口径改写）', () {
      final sets = WardrobeRecommender.recommend(<Map<String, Object?>>[
        item(1, 'top'), item(2, 'bottom'), item(3, 'shoes'),
        item(4, 'bag'), item(5, 'accessory'),
        item(6, 'top'), item(7, 'bottom'),
        item(8, 'dress'), // 旧细类归一后共 6 件衣服 → 推满 3 套。
      ]);
      expect(sets.length, 3);
      for (final s in sets) {
        // +44 口径：每套=1 件衣服主体（旧细类归一为 clothes）+配件。
        expect(
            s.any((i) =>
                WardrobeCatalog.normalizeCategory(
                    i['category'] as String) == 'clothes'),
            isTrue);
        // 配件槽位有则配：鞋/包/配饰各进一套。
        expect(s.any((i) => i['category'] == 'shoes'), isTrue);
      }
      // 缺主体件 → 凑不出套，绝不硬凑。
      expect(WardrobeRecommender.recommend(<Map<String, Object?>>[item(9, 'shoes')]),
          isEmpty);
    });

    test('⑪ recommend：套装单件可顶替主体；久未穿排前（确定性，+50 改写）', () {
      // +50 口径：套装/连衣裙单件 + 鞋子 = 一套（不必凑上下装）。
      final sets = WardrobeRecommender.recommend(<Map<String, Object?>>[
        item(1, 'dress'), item(2, 'shoes'),
      ], maxSets: 3);
      expect(sets.length, 1);
      expect(
          WardrobeCatalog.normalizeCategory(
              sets.single.first['category'] as String),
          'clothes');

      // +50 口径：上装+下装+鞋必选；上装按 last_used 升序排前。
      final two = WardrobeRecommender.recommend(<Map<String, Object?>>[
        item(1, 'top', lastUsed: 500),
        item(2, 'bottom', lastUsed: 100),
        item(3, 'top', lastUsed: 1),
        item(4, 'bottom', lastUsed: 2),
        item(5, 'shoes'),
      ], maxSets: 2);
      expect(two.length, 2);
      // 主体排序：lu1(id3) 最久未穿排第一套，lu500(id1) 第二套。
      expect(two[0].first['id'], 3);
      expect(two[1].first['id'], 1);
      // +50 补充口径：有主体就出套，缺鞋照常推荐并提示缺项。
      for (final s in two) {
        expect(s.any((p) => p['category'] == 'shoes'), isTrue);
      }
      final noShoes = WardrobeRecommender.recommend(<Map<String, Object?>>[
        item(6, 'top'), item(7, 'bottom'),
      ]);
      expect(noShoes.length, 1);
      expect(WardrobeRecommender.missingHint(noShoes.single),
          '缺上装内衣、缺下装内衣、缺鞋子、缺袜子');
    });

    test('⑫ suggestedSeason + 催办文案 + 等待天数', () {
      expect(WardrobeRecommender.suggestedSeason(30), 'summer');
      expect(WardrobeRecommender.suggestedSeason(20), 'autumn');
      expect(WardrobeRecommender.suggestedSeason(5), 'winter');

      expect(WardrobeCatalog.careUrgeLabel(
          name: '白衬衫', category: 'top', waitDays: 4), '白衬衫 · 待洗 · 第4天');
      expect(WardrobeCatalog.careUrgeLabel(
          name: '乐福鞋', category: 'shoes', waitDays: 5), '乐福鞋 · 待擦 · 第5天');

      final now = 10 * 24 * 60 * 60 * 1000;
      // 恰好 3 天前 = 第 4 天（floor(3)+1）——超 3 天口径的临界一致。
      expect(WardrobeCatalog.waitDaysSince(
          now - 3 * 24 * 60 * 60 * 1000, nowMs: now), 4);
      expect(WardrobeCatalog.waitDaysSince(now, nowMs: now), 0);

      expect(WardrobeCatalog.unusedLabel(null, now - 100 * 86400000, nowMs: now),
          contains('从未用过'));
      expect(WardrobeCatalog.unusedLabel(now - 10 * 86400000, now, nowMs: now),
          '10 天没用');
    });

    test('⑬ 换季提醒：只提醒不动数据（文案含件数）', () {
      expect(WardrobeRecommender.seasonSwitchHint(
          fromSeason: 'autumn', toSeason: 'winter', offSeasonCleanCount: 3),
      contains('有 3 件'));
      expect(WardrobeRecommender.seasonSwitchHint(
          fromSeason: 'autumn', toSeason: 'winter', offSeasonCleanCount: 0),
      contains('没有要收的'));
    });
  });

  group('V65-备份', () {
    test('⑭ 单域备份往返：软删/明细保真', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      final closet = await db.addLocation('衣帽间');
      final top = await db.addItem(name: '白衬衫',
          category: 'top', season: 'all', locationId: closet, color: '白');
      final shoes = await db.addItem(name: '皮鞋', category: 'shoes', season: 'all');
      await db.setItemStatus(top, WardrobeDatabase.statusCare);
      final outfitId = await db.addOutfit('套', <int>[top, shoes]);
      final gone = await db.addItem(name: '旧物', category: 'bag', season: 'all');
      await db.deleteItem(gone); // 软删也进备份（可回溯）。

      final backup = await db.exportBackup();
      expect(backup['kind'], 'wardrobe');
      expect(backup['domain'], 'wardrobe');
      expect(backup['schemaVersion'], 1);

      // 换一个全新库恢复。
      final dir2 = _tmpDir();
      final db2 = _newDb(dir2);
      await db2.restoreBackup(backup);
      // totalCount 只数未删：白衬衫+皮鞋=2（软删「旧物」不算）。
      expect(await db2.totalCount(), 2);
      // 软删行本体在备份里保真（可回溯）。
      final rawAll = await (await db2.open()).query(WardrobeDatabase.tableItems);
      expect(rawAll.length, 3);
      final goneRow = rawAll.firstWhere((r) => r['name'] == '旧物');
      expect(goneRow['is_deleted'], 1);
      final restored = await db2.items();
      expect(restored.map((r) => r['name']), containsAll(<String>['白衬衫', '皮鞋']));
      final t = restored.firstWhere((r) => r['name'] == '白衬衫');
      expect(t['status'], WardrobeDatabase.statusCare);
      expect(t['color'], '白');
      expect((await db2.outfits()).single['id'], outfitId);
      expect((await db2.outfitItemsOf(outfitId)).length, 2);
      final locs = await db2.allLocations();
      expect(locs.single['name'], '衣帽间');
      expect((await db2.outfits()).length, 1);

      // 版本过高拒 / 类型不符拒。
      expect(() async => await db2.restoreBackup(
          <String, Object?>{...backup, 'schemaVersion': 99}),
          throwsArgumentError);
      expect(() async => await db2.restoreBackup(
          <String, Object?>{...backup, 'kind': 'life'}),
          throwsArgumentError);
      await db.close();
      await db2.close();
      dir.deleteSync(recursive: true);
      dir2.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('⑮ 完整性校验：悬空外键/空名/非法品类被拦', () {
      final issues = BackupIntegrity.validateWardrobeBackup(<String, Object?>{
        'wardrobe_locations': <Map<String, Object?>>[
          <String, Object?>{'id': 1, 'name': '柜', 'parent_id': null},
        ],
        'wardrobe_items': <Map<String, Object?>>[
          <String, Object?>{'id': 1, 'name': '', 'category': 'top',
            'season': 'spring', 'occasion': 'daily', 'status': 'clean',
            'location_id': 99},
          <String, Object?>{'id': 2, 'name': 'x', 'category': 'alien',
            'season': 'spring', 'occasion': 'daily', 'status': 'clean'},
          <String, Object?>{'id': 3, 'name': 'y', 'category': 'top',
            'season': 'spring', 'occasion': 'daily', 'status': 'ghost'},
        ],
        'wardrobe_outfits': <Map<String, Object?>>[
          <String, Object?>{'id': 1, 'name': '套'},
        ],
        'wardrobe_outfit_items': <Map<String, Object?>>[
          <String, Object?>{'outfit_id': 77, 'item_id': 1},
          <String, Object?>{'outfit_id': 1, 'item_id': 88},
        ],
      });
      final joined = issues.join('；');
      expect(joined, contains('名称为空'));
      expect(joined, contains('location_id=99'));
      expect(joined, contains('品类异常'));
      expect(joined, contains('状态异常'));
      expect(joined, contains('outfit_id=77'));
      expect(joined, contains('item_id=88'));

      // 干净备份零 issue；ensureValid 门卫放行。
      final clean = BackupIntegrity.validateWardrobeBackup(<String, Object?>{
        'wardrobe_locations': const <Map<String, Object?>>[],
        'wardrobe_items': const <Map<String, Object?>>[],
        'wardrobe_outfits': const <Map<String, Object?>>[],
        'wardrobe_outfit_items': const <Map<String, Object?>>[],
      });
      expect(clean, isEmpty);
    });
  });

  group('V65-全系统备份 wardrobe 分区', () {
    test('⑯ 导出含 wardrobe 分区；未注入 store 时空壳；恢复走衣橱库', () async {
      final dir = _tmpDir();
      final db = _newDb(dir);
      await db.addItem(name: '白衬衫', category: 'top', season: 'all');

      // 注入 store：真数据分区。
      final svc = FullSystemBackup(repositories: const {}, wardrobeStore: db);
      final all = await svc.exportAll();
      final w = all['domains'] as Map;
      expect(w.containsKey(FullSystemBackup.wardrobePartitionKey), isTrue);
      final wBody = <String, Object?>{
        for (final e in (w[FullSystemBackup.wardrobePartitionKey] as Map).entries)
          '${e.key}': e.value,
      };
      expect(wBody['domain'], 'wardrobe');
      expect((wBody[WardrobeDatabase.tableItems] as List).length, 1);

      // 未注入 store：空壳分区（只带归属标识，无表键）。
      final svcShell = FullSystemBackup(repositories: const {});
      final allShell = await svcShell.exportAll();
      final shell = <String, Object?>{
        for (final e in ((allShell['domains'] as Map)[
            FullSystemBackup.wardrobePartitionKey] as Map).entries)
          '${e.key}': e.value,
      };
      expect(shell['domain'], 'wardrobe');
      expect(shell.containsKey(WardrobeDatabase.tableItems), isFalse);

      // 恢复：真数据 → wardrobeStore.restoreBackup。
      final dir2 = _tmpDir();
      final db2 = _newDb(dir2);
      final svc2 = FullSystemBackup(repositories: const {}, wardrobeStore: db2);
      await svc2.restoreAll(<String, Object?>{
        'app': 'home_inventory',
        'kind': 'full_system',
        'domains': <String, Object?>{FullSystemBackup.wardrobePartitionKey: wBody},
      });
      expect((await db2.items()).map((r) => r['name']), contains('白衬衫'));

      // 未知分区拒。
      expect(() async => await svc2.restoreAll(<String, Object?>{
            'app': 'home_inventory',
            'kind': 'full_system',
            'domains': <String, Object?>{'dining': wBody},
          }), throwsArgumentError);
      // 恢复描述含衣橱行。
      final text = svc2.restoreResultText(<String, Object?>{
        'app': 'home_inventory',
        'kind': 'full_system',
        'domains': <String, Object?>{FullSystemBackup.wardrobePartitionKey: wBody},
      });
      expect(text, contains('衣橱：1 件物品'));
      await db.close();
      await db2.close();
      dir.deleteSync(recursive: true);
      dir2.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));
  });

  group('V65-接线与红线（源码级锁）', () {
    // 剥行注释（v55 范式）：防注释误伤断言。
    String codeOnly(String path) => File(path)
        .readAsLinesSync()
        .where((l) => !l.trimLeft().startsWith('//'))
        .join('\n');

    test('⑰ 红线：衣橱独立库不入仓储枚举/不注册 hub', () {
      final domainSrc = codeOnly('lib/data/domain.dart');
      // InventoryDomain 枚举只有 life/work/knowledge 三值。
      expect(domainSrc.contains("'wardrobe.db'"), isFalse);
      expect(domainSrc.contains("wardrobe("), isFalse);
      final mainSrc = codeOnly('lib/main.dart');
      // 衣橱库建了但不进 hub。
      expect(mainSrc.contains('WardrobeDatabase()'), isTrue);
      expect(mainSrc.contains("InventoryDomain.wardrobe"), isFalse);
    });

    test('⑱ 接线锁①：底栏占位转正 + _buildBody 分派衣寝容器（+44 改写）', () {
      final moduleSrc = codeOnly('lib/ui/home_module.dart');
      expect(moduleSrc.contains('ModuleKind.wardrobe'), isTrue);
      expect(moduleSrc.contains('kind: ModuleKind.wardrobe'), isTrue);
      // V4.4.5（+44）：底栏文案「衣寝」。
      expect(moduleSrc.contains("label: '衣寝'"), isTrue);

      final pageSrc = codeOnly('lib/ui/home_page.dart');
      expect(pageSrc.contains('case ModuleKind.wardrobe:'), isTrue);
      expect(pageSrc.contains('BeddingHubPage('), isTrue);
      expect(pageSrc.contains('wardrobeStore: widget.wardrobeStore!'), isTrue);
      expect(pageSrc.contains('beddingStore: widget.beddingStore'), isTrue);
    });

    test('⑲ 接线锁②：组合根注入链三环齐（App→HomePage→分派，+44 改写）', () {
      final mainSrc = codeOnly('lib/main.dart');
      expect(mainSrc.contains('wardrobeStore: wardrobe'), isTrue);
      // V4.4.5（+44）：床品库组合根建库 + 注入（衣寝第五环）。
      expect(mainSrc.contains('BeddingDatabase()'), isTrue);
      expect(mainSrc.contains('beddingStore: bedding'), isTrue);
      final pageSrc = codeOnly('lib/ui/home_page.dart');
      expect(pageSrc.contains('this.wardrobeStore,'), isTrue);
      expect(pageSrc.contains('final WardrobeDatabase? wardrobeStore;'), isTrue);
      expect(pageSrc.contains('this.beddingStore,'), isTrue);
      expect(pageSrc.contains('final BeddingDatabase? beddingStore;'), isTrue);
      // 日报源同口径（V4.1.5 漏接教训）：合并催办源双库注入。
      expect(mainSrc.contains('WardrobeCareReminderSource(wardrobe, bedding)'),
          isTrue);
    });

    test('⑳ 接线锁③：概览催办源注册 + 备份面板注入（+44 改写）', () {
      final pageSrc = codeOnly('lib/ui/home_page.dart');
      expect(
          pageSrc.contains(
              'WardrobeCareReminderSource(\n          widget.wardrobeStore!, widget.beddingStore)'),
          isTrue);
      expect(pageSrc.contains('wardrobeStore: widget.wardrobeStore,'), isTrue);
      expect(pageSrc.contains('beddingStore: widget.beddingStore,'), isTrue);
      final dmSrc = codeOnly('lib/ui/data_management_page.dart');
      expect(dmSrc.contains('this.wardrobeStore,'), isTrue);
      expect(dmSrc.contains('this.beddingStore,'), isTrue);
      expect(dmSrc.contains("Key('data_section_wardrobe')"), isTrue);
      expect(dmSrc.contains("Key('data_section_bedding')"), isTrue);
      expect(dmSrc.contains("_shareWardrobeBackup"), isTrue);
      expect(dmSrc.contains("_restoreWardrobe"), isTrue);
      expect(dmSrc.contains("_shareBeddingBackup"), isTrue);
      expect(dmSrc.contains("_restoreBedding"), isTrue);
    });

    test('㉑ 接线锁④：数据概况衣橱段 + 库文件列表含 wardrobe.db', () {
      final pageSrc = codeOnly('lib/ui/home_page.dart');
      expect(pageSrc.contains("'wardrobe.db'"), isTrue);
      expect(pageSrc.contains('wardrobeTotal: wardrobeTotal,'), isTrue);
      final overviewSrc = codeOnly('lib/ui/data_overview_page.dart');
      expect(overviewSrc.contains('this.wardrobeTotal = 0,'), isTrue);
      // key 由 _section helper 以段名生成，锁段名字面量。
      expect(overviewSrc.contains("'data_overview_wardrobe'"), isTrue);
    });

    test('㉒ 版号锁：pubspec 4.5.2+51（V4.5.2 布局与日报导出返工版）', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 4.5.2+51'));
      // image_picker 依赖留痕（PM 拍板加原生依赖）。
      expect(pubspec, contains('image_picker:'));
    });
  });
}
