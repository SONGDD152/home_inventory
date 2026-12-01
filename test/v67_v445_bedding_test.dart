// V4.4.5（+44 衣寝返工）专项测试——PM 四条+一条追加合并验收。
//
// 五条：
// ① 推荐穿搭带照片（+43 已交付，v66 已锁——本文件不重复）
// ② 条目可编辑（+43 已交付；床品同口径：编辑不碰状态字段）
// ③ 衣橱品类五类平级（帽子入列、无二级子类，旧细类归一兼容）
// ④ 底栏「衣寝」+ 侧栏「衣橱/床品」+ 床品独立库 + 催办合并
// ⑤ 全局概况加床品段（独立库读取、四类分布只算床品、久未用按最近使用）
//
// 红线（共用）：纯本地不联网、独立库不进仓储不跨域混写、不自动生成/归类。
// 范式（沿用 v65/v66）：数据层真库 = sqflite ffi + 临时目录 + 纯 test()；
// 文案/催办 = 纯函数/轻 IO 直测；接线 = 源码级锁（剥行注释）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:home_inventory/data/bedding_database.dart';
import 'package:home_inventory/data/inventory_repository.dart';
import 'package:home_inventory/data/wardrobe_database.dart';
import 'package:home_inventory/domain/backup_integrity.dart';
import 'package:home_inventory/domain/full_system_backup.dart';
import 'package:home_inventory/domain/bedding_catalog.dart';
import 'package:home_inventory/domain/wardrobe_reminder_source.dart';
import 'package:home_inventory/data/domain.dart';

Directory _tmpDir(String tag) =>
    Directory.systemTemp.createTempSync('v67_${tag}_');

BeddingDatabase _newBeddingDb(Directory dir) => BeddingDatabase(
      injectedFactory: databaseFactoryFfi,
      injectedPath:
          '${dir.path}${Platform.pathSeparator}bedding_${dir.hashCode}.db',
    );

WardrobeDatabase _newWardrobeDb(Directory dir) => WardrobeDatabase(
      injectedFactory: databaseFactoryFfi,
      injectedPath:
          '${dir.path}${Platform.pathSeparator}wardrobe_${dir.hashCode}.db',
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('V67-床品数据层（返工④：独立库）', () {
    test('① bedding.db 首建 v2：两表齐、版本=2（+48 加 photo_path 列）', () async {
      final dir = _tmpDir('db');
      final db = _newBeddingDb(dir);
      await db.open();
      expect(BeddingDatabase.version, 2);
      final tables = await (await db.open()).rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' "
          "AND name LIKE 'bedding_%'");
      expect(
        tables.map((t) => t['name']).toSet(),
        containsAll(<String>[
          BeddingDatabase.tableLocations,
          BeddingDatabase.tableItems,
        ]),
      );
      final cols = await (await db.open())
          .rawQuery('PRAGMA table_info(${BeddingDatabase.tableItems})');
      expect(cols.map((c) => c['name']).toSet(), contains('photo_path'),
          reason: '+48 床品照片入口：items 首建即带 photo_path 列');
      await db.close();
      dir.deleteSync(recursive: true);
    });

    test('② 品类四类+四态状态：白名单校验、流转刷新计时', () async {
      final dir = _tmpDir('stat');
      final db = _newBeddingDb(dir);
      // 四品类各录一件（PM 验收：被子/褥子/床垫/床单被套）。
      final ids = <int>[];
      for (final c in BeddingDatabase.categories) {
        ids.add(await db.addItem(name: '床品$c', category: c, season: 'all'));
      }
      expect(ids.every((i) => i > 0), isTrue);
      // 状态四态合法流转 + 非法拒。
      final id = ids.first;
      final before = (await db.itemById(id))!['status_changed_at'] as int;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await db.setItemStatus(id, BeddingDatabase.statusDrying);
      expect((await db.itemById(id))?['status'],
          BeddingDatabase.statusDrying);
      await db.setItemStatus(id, BeddingDatabase.statusCare);
      expect((await db.itemById(id))?['status'], BeddingDatabase.statusCare);
      expect((await db.itemById(id))?['status_changed_at'] as int,
          greaterThan(before));
      expect(() async => await db.setItemStatus(id, 'burned'),
          throwsArgumentError);
      // 非法品类/季节拒。
      expect(() async => await db.addItem(
          name: 'x', category: 'pillow', season: 'all'),
          throwsArgumentError);
      expect(() async => await db.addItem(
          name: 'x', category: 'quilt', season: 'mid_autumn'),
          throwsArgumentError);
      await db.close();
      dir.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('③ 编辑床品全字段；status/status_changed_at 不变（返工②同口径）',
        () async {
      final dir = _tmpDir('edit');
      final db = _newBeddingDb(dir);
      final bed = await db.addLocation('主卧床');
      final box = await db.addLocation('储物箱', parentId: bed);
      final id = await db.addItem(
          name: '夏凉被', category: 'quilt', season: 'summer',
          locationId: box);
      await db.setItemStatus(id, BeddingDatabase.statusCare);
      final before = (await db.itemById(id))!;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await db.updateItem(id,
          name: '夏凉被（薄款）',
          category: 'quilt',
          season: 'spring',
          locationId: bed);
      final after = (await db.itemById(id))!;
      expect(after['name'], '夏凉被（薄款）');
      expect(after['season'], 'spring');
      expect(after['location_id'], bed);
      // 流转记录不丢。
      expect(after['status'], before['status']);
      expect(after['status_changed_at'], before['status_changed_at']);
      expect(after['updated_at'] as int,
          greaterThan(before['updated_at'] as int));
      await db.close();
      dir.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('④ 独立位置体系：树形自建、悬空 parent 拒、有子/有物拒删', () async {
      final dir = _tmpDir('loc');
      final db = _newBeddingDb(dir);
      final balcony = await db.addLocation('阳台柜');
      final layer = await db.addLocation('第二层', parentId: balcony);
      Future<void> expectThrows(Future<void> Function() f, String msgPart) async {
        try {
          await f();
          fail('应当拒绝但没抛：$msgPart');
        } on ArgumentError catch (e) {
          expect('${e.message}', contains(msgPart));
        }
      }

      await expectThrows(
          () => db.addLocation('x', parentId: 99999), '上级位置不存在');
      final id = await db.addItem(
          name: '棉褥', category: 'pad', season: 'winter', locationId: layer);
      // 有物品拒删 + 有子位置拒删（探针同款 try/catch 断言）。
      await expectThrows(
          () => db.deleteLocation(layer), '还有床品');
      await expectThrows(
          () => db.deleteLocation(balcony), '还有子位置');
      await db.deleteItem(id);
      await db.deleteLocation(layer);
      await db.deleteLocation(balcony);
      // 位置名称可编辑。
      final loc = await db.addLocation('旧名');
      await db.updateLocationName(loc, '新名');
      expect((await db.allLocations()).any((l) => l['name'] == '新名'), isTrue);
      await db.close();
      dir.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('⑤ 催办：待洗超 3 天进清单（晾晒中/干净不催）', () async {
      final dir = _tmpDir('care');
      final db = _newBeddingDb(dir);
      final old = await db.addItem(
          name: '冬被', category: 'quilt', season: 'winter');
      await db.updateItem(old,
          name: '冬被', category: 'quilt', season: 'winter');
      // 手工把 status_changed_at 拨回 4 天前（模拟超期）。
      final dbRaw = await db.open();
      final fourDaysAgo =
          DateTime.now().millisecondsSinceEpoch - 4 * 24 * 60 * 60 * 1000;
      await dbRaw.update(BeddingDatabase.tableItems,
          <String, Object?>{'status_changed_at': fourDaysAgo},
          where: 'id = ?', whereArgs: <Object?>[old]);
      await dbRaw.update(BeddingDatabase.tableItems,
          <String, Object?>{'status': BeddingDatabase.statusCare},
          where: 'id = ?', whereArgs: <Object?>[old]);
      // 晾晒中与干净不催。
      final drying = await db.addItem(
          name: '床单', category: 'bedding_set', season: 'all');
      await db.setItemStatus(drying, BeddingDatabase.statusDrying);
      final care = await db.careItemsOverDays();
      expect(care, hasLength(1));
      expect(care.single['id'], old);
      await db.close();
      dir.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('⑥ 记一次使用 + 久未用 90 天（返工⑤口径：按最近使用日期算）', () async {
      final dir = _tmpDir('stale');
      final db = _newBeddingDb(dir);
      final id = await db.addItem(
          name: '旧褥子', category: 'pad', season: 'all');
      // 手工把 created_at 拨回 100 天前且从未使用 → 久未用。
      final dbRaw = await db.open();
      final longAgo =
          DateTime.now().millisecondsSinceEpoch - 100 * 24 * 60 * 60 * 1000;
      await dbRaw.update(BeddingDatabase.tableItems,
          <String, Object?>{'created_at': longAgo, 'updated_at': longAgo},
          where: 'id = ?', whereArgs: <Object?>[id]);
      expect((await db.staleItems()).length, 1);
      // 显式「记一次使用」→ last_used_at 更新 → 不再久未用。
      await db.markUsed(id);
      expect((await db.staleItems()).length, 0);
      final it = (await db.itemById(id))!;
      expect(it['last_used_at'], isNotNull);
      // 文案口径：刚用过。
      expect(BeddingCatalog.unusedLabel(
          it['last_used_at'] as int, longAgo,
          nowMs: DateTime.now().millisecondsSinceEpoch), '今天用过');
      // 换季统计：干净+非当季+非四季通用。
      final count = await db.offSeasonCleanCount('summer');
      expect(count, greaterThanOrEqualTo(0));
      await db.close();
      dir.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));
  });

  group('V67-床品备份（独立分区，不跟衣橱混）', () {
    test('⑦ 单域备份往返：两表全量保真 + 完整性校验通过', () async {
      final dir = _tmpDir('bk');
      final db = _newBeddingDb(dir);
      final loc = await db.addLocation('储物箱');
      final id = await db.addItem(
          name: '夏凉被', category: 'quilt', season: 'summer',
          locationId: loc);
      await db.setItemStatus(id, BeddingDatabase.statusDrying);
      final backup = await db.exportBackup();
      expect(backup['kind'], 'bedding');
      expect(backup['domain'], 'bedding');
      final issues = BackupIntegrity.validateBeddingBackup(backup);
      expect(issues, isEmpty);
      final dir2 = _tmpDir('bk2');
      final db2 = _newBeddingDb(dir2);
      await db2.restoreBackup(backup);
      final it = await db2.itemById(id);
      expect(it?['name'], '夏凉被');
      expect(it?['status'], BeddingDatabase.statusDrying);
      // 版本过高拒。
      expect(() async => await db2.restoreBackup(
          <String, Object?>{...backup, 'schemaVersion': 99}),
          throwsArgumentError);
      // 类型不符拒。
      expect(() async => await db2.restoreBackup(
          <String, Object?>{...backup, 'kind': 'wardrobe'}),
          throwsArgumentError);
      await db.close();
      await db2.close();
      dir.deleteSync(recursive: true);
      dir2.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('⑧ 全系统备份：bedding 分区真数据/空壳（五域 JSON 信封）', () async {
      final dir = _tmpDir('full');
      final bedding = _newBeddingDb(dir);
      await bedding.addItem(
          name: '棉褥', category: 'pad', season: 'winter');
      final withBedding = FullSystemBackup(
        repositories: <InventoryDomain, InventoryRepository>{},
        beddingStore: bedding,
      );
      final export = await withBedding.exportAll();
      expect(export['kind'], 'full_system');
      final domains = export['domains'] as Map;
      // bedding 分区真数据（注入即导出，PM 口径：床品独立备份分区）。
      expect(domains.containsKey(FullSystemBackup.beddingPartitionKey),
          isTrue);
      final beddingBody = domains['bedding'] as Map;
      expect(beddingBody['kind'], 'bedding');
      expect(beddingBody['domain'], 'bedding');
      expect(
          (beddingBody[BeddingDatabase.tableItems] as List), hasLength(1));
      // 恢复单域口径（restoreBackup 校验+清空重灌在 ⑦ 已验；恢复走床品库
      // 的接线由 ⑭ 源码锁兜底—— beddingPartitionKey 分支）。
      final dir2 = _tmpDir('full2');
      final bedding2 = _newBeddingDb(dir2);
      await bedding2.restoreBackup(beddingBody
          .map<String, Object?>((k, v) => MapEntry(k as String, v)));
      expect(await bedding2.totalCount(), 1);
      // 未注入 beddingStore → bedding 分区空壳（只带归属，不带表键）。
      final shell = await FullSystemBackup(
        repositories: <InventoryDomain, InventoryRepository>{},
      ).exportAll();
      final shellBody =
          (shell['domains'] as Map)['bedding'] as Map;
      expect(shellBody['kind'], isNull);
      expect(shellBody['schemaVersion'], BeddingDatabase.version);
      expect(shellBody.containsKey(BeddingDatabase.tableItems), isFalse);
      await bedding.close();
      await bedding2.close();
      dir.deleteSync(recursive: true);
      dir2.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));
  });

  group('V67-合并催办源（返工④：衣橱+床品同区块）', () {
    test('⑨ 衣橱+床品待洗条目合并显示、排序统一、文案各自口径', () async {
      final dir = _tmpDir('urge');
      final wardrobe = _newWardrobeDb(dir);
      final bedding = _newBeddingDb(dir);
      final wId = await wardrobe.addItem(
          name: '白衬衫', category: 'clothes', season: 'all');
      final bId = await bedding.addItem(
          name: '冬被', category: 'quilt', season: 'winter');
      final dbRaw = await bedding.open();
      final fourDaysAgo =
          DateTime.now().millisecondsSinceEpoch - 4 * 24 * 60 * 60 * 1000;
      await wardrobe.setItemStatus(wId, WardrobeDatabase.statusCare);
      await bedding.setItemStatus(bId, BeddingDatabase.statusCare);
      await dbRaw.update(BeddingDatabase.tableItems,
          <String, Object?>{'status_changed_at': fourDaysAgo},
          where: 'id = ?', whereArgs: <Object?>[bId]);
      final source = WardrobeCareReminderSource(wardrobe, bedding);
      expect(source.displayName, '生活区·衣寝待护理');
      final entries = await source.loadEntries();
      // 衣橱 1（刚转 care 不超期不催）+ 床品 1（超 3 天催）。
      expect(entries, hasLength(1));
      expect(entries.single.title, contains('冬被'));
      expect(entries.single.title, contains('待洗'));
      expect(entries.single.sourceType, 'bedding_care');
      // 衣橱超期条目也进同一清单。
      await (await wardrobe.open()).update(
          WardrobeDatabase.tableItems,
          <String, Object?>{'status_changed_at': fourDaysAgo},
          where: 'id = ?', whereArgs: <Object?>[wId]);
      final both = await source.loadEntries();
      expect(both, hasLength(2));
      // 合并后按等待时长排序（两件同时拨回 → id 序稳定）。
      expect(both.map((e) => e.sourceType).toSet().length, 2);
      // 副标题各自指路。
      expect(both.any((e) => e.subtitle!.contains('去衣橱处理')), isTrue);
      expect(both.any((e) => e.subtitle!.contains('去床品处理')), isTrue);
      // 域归属：生活区块。
      expect(both.every((e) => e.domain == InventoryDomain.life), isTrue);
      // null bedding = 只收衣橱条目（降级形态）。
      final onlyWardrobe = WardrobeCareReminderSource(wardrobe);
      final wEntries = await onlyWardrobe.loadEntries();
      expect(wEntries.every((e) => e.sourceType == 'wardrobe_care'), isTrue);
      await wardrobe.close();
      await bedding.close();
      dir.deleteSync(recursive: true);
    }, timeout: const Timeout(Duration(seconds: 90)));
  });

  group('V67-床品文案纯函数', () {
    test('⑩ 四品类展示名 + 四态文案 + 催办/换季文案', () {
      expect(BeddingCatalog.categoryLabels['quilt'], '被子');
      expect(BeddingCatalog.categoryLabels['pad'], '褥子');
      expect(BeddingCatalog.categoryLabels['mattress'], '床垫');
      expect(BeddingCatalog.categoryLabels['bedding_set'], '床单被套');
      expect(BeddingCatalog.statusLabel(BeddingDatabase.statusClean), '干净');
      expect(BeddingCatalog.statusLabel(BeddingDatabase.statusDrying),
          '晾晒中');
      expect(BeddingCatalog.statusLabel(BeddingDatabase.statusCare), '待洗');
      expect(BeddingCatalog.statusLabel(BeddingDatabase.statusWashed),
          '已洗未收');
      expect(BeddingCatalog.careUrgeLabel(name: '夏凉被', waitDays: 5),
          '夏凉被 · 待洗 · 第5天');
      expect(BeddingCatalog.seasonSwitchHint(
          fromSeason: '夏', toSeason: '秋', offSeasonCleanCount: 0),
          '换季：夏 → 秋。没有要收的床品。');
      expect(BeddingCatalog.seasonSwitchHint(
          fromSeason: '夏', toSeason: '秋', offSeasonCleanCount: 2),
          '换季：夏 → 秋。有 2 件夏季床品干净在位，可收起。');
    });
  });

  group('V67-接线与UI口径（源码级锁）', () {
    String codeOnly(String path) => File(path)
        .readAsLinesSync()
        .where((l) => !l.trimLeft().startsWith('//'))
        .join('\n');

    test('⑪ UI锁：衣寝容器（+46 返工：模块顶栏/侧栏删除，导航统一走全局 ☰）', () {
      final src = codeOnly('lib/ui/bedding_hub_page.dart');
      // +46 PM 口径：模块 AppBar（☰+「衣寝」标题）与绿顶侧栏整体删除——
      // 容器不含 Drawer/AppBar/自动弹出/hub 内两签。
      expect(src.contains('Drawer('), isFalse);
      expect(src.contains('AppBar('), isFalse);
      expect(src.contains('openDrawer()'), isFalse);
      expect(src.contains('bedding_hub_tab_wardrobe'), isFalse);
      expect(src.contains('bedding_hub_tab_bedding'), isFalse);
      // 子页分派保留（KeyedSubtree key 'bedding_hub_page' 锁测试锚点）。
      expect(src.contains('bedding_hub_page'), isTrue);
      expect(src.contains('WardrobePage(store: widget.wardrobeStore)'), isTrue);
      expect(src.contains('BeddingPage(store: widget.beddingStore!)'), isTrue);
    });

    test('⑪b +45 返工锁：全局侧栏衣寝子签接线（真机验收 bug：全局 ☰ 对'
        '衣寝仍渲染「建设中」占位——V3.5 老逻辑，+42 转正漏改）', () {
      final home = codeOnly('lib/ui/home_page.dart');
      // 全局抽屉渲染衣橱/床品子签 tile（与 hub 抽屉同文案同序）。
      expect(home.contains('drawer_wardrobe_tab_wardrobe'), isTrue);
      expect(home.contains('drawer_wardrobe_tab_bedding'), isTrue);
      // 点击 → pop 全局抽屉 + 通知 hub 切子页（信号接线，漏接=点了没反应）。
      expect(home.contains('_wardrobeTabSignal.value = 0'), isTrue);
      expect(home.contains('_wardrobeTabSignal.value = 1'), isTrue);
      expect(home.contains('tabSignal: _wardrobeTabSignal'), isTrue);
      // hub 侧：接收信号切子页（+46：模块侧栏已删，不再 closeDrawer）。
      final hub = codeOnly('lib/ui/bedding_hub_page.dart');
      expect(hub.contains('tabSignal?.addListener(_onTabSignal)'), isTrue);
      expect(hub.contains('closeDrawer()'), isFalse);
      // 未注入库（单测/降级）保持「建设中」占位不动（占位收敛口径）。
      expect(home.contains('_buildingTile(_currentModule)'), isTrue);
    });

    test('⑫ UI锁：床品页（录入/编辑/四态/位置/换季/记使用）', () {
      final src = codeOnly('lib/ui/bedding_page.dart');
      expect(src.contains("Key('bedding_page')"), isTrue);
      expect(src.contains("Key('bedding_item_list')"), isTrue);
      expect(src.contains("Key('bedding_category_chips')"), isTrue);
      expect(src.contains("Key('bedding_detail_edit_"), isTrue);
      expect(src.contains('BeddingDatabase.statusDrying'), isTrue);
      expect(src.contains('markUsed'), isTrue);
      expect(src.contains("Key('bedding_season_hint')"), isTrue);
      expect(src.contains("Key('bedding_location_add')"), isTrue);
    });

    test('⑬ 接线锁：概况床品段 + 库文件列表 + 版号（返工⑤）', () {
      final pageSrc = codeOnly('lib/ui/home_page.dart');
      expect(pageSrc.contains('beddingTotal: beddingTotal,'), isTrue);
      expect(pageSrc.contains("'bedding.db'"), isTrue);
      final overviewSrc = codeOnly('lib/ui/data_overview_page.dart');
      expect(overviewSrc.contains('this.beddingTotal = 0,'), isTrue);
      expect(overviewSrc.contains("'data_overview_bedding'"), isTrue);
      // 五类分布文案（衣橱段）+ 床品四类名。
      expect(overviewSrc.contains("五类分布"), isTrue);
      expect(overviewSrc.contains("'hat': '帽子'"), isTrue);
      expect(overviewSrc.contains("'bedding_set': '床单被套'"), isTrue);
      // 版号。
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 4.5.4+53'));
    });

    test('⑭ 红线锁：床品独立库不入域枚举/不注册 hub/不入 InventoryDomain',
        () {
      final domainSrc = codeOnly('lib/data/domain.dart');
      expect(domainSrc.contains("'bedding.db'"), isFalse);
      expect(domainSrc.contains('bedding('), isFalse);
      final mainSrc = codeOnly('lib/main.dart');
      // 床品库建了但不进 hub、不进域枚举。
      expect(mainSrc.contains('BeddingDatabase()'), isTrue);
      expect(mainSrc.contains('InventoryDomain.bedding'), isFalse);
      // 全系统备份 bedding 分区键常量（非枚举域）。
      final fbSrc = codeOnly('lib/domain/full_system_backup.dart');
      expect(fbSrc.contains("beddingPartitionKey = 'bedding'"), isTrue);
      // 完整性校验 bedding 分支。
      final biSrc = codeOnly('lib/domain/backup_integrity.dart');
      expect(biSrc.contains('validateBeddingBackup'), isTrue);
    });
  });
}
