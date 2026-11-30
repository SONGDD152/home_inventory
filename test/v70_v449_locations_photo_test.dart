// V4.4.9（+48）位置体系 + 床品照片专项测试。
//
// PM 2026-11-30 回执三条（合并进未发布的 +48 包）：
//   ③ 衣橱位置自由建档（列表/新建/改名/删除）+ 添加衣物位置选填；床品同理；
//   ④ 食材库/厨具管理建位置表，新建时位置选填；
//   ⑤ 床品没有添加照片的位置（补选图入口）。
//
// 覆盖：dining.db v1→v2 迁移（旧数据零迁移）、位置 CRUD 三重删除拦截、
// 食材/厨具 location_id 选填落库、备份五表 + 完整性校验、bedding.db v1→v2
// 照片列迁移与读写、三处 UI 源码级锁（位置签/选图/位置 chips）。
//
// 范式（沿用 v67/v68/v69）：数据层真库 = sqflite ffi + 临时目录 + 纯 test()；
// 接线 = 源码级锁（codeOnly 剥行注释，V4.1.5「方法存在≠接线存在」教训）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:home_inventory/data/bedding_database.dart';
import 'package:home_inventory/data/dining_database.dart';
import 'package:home_inventory/domain/backup_integrity.dart';

Directory _tmpDir(String tag) =>
    Directory.systemTemp.createTempSync('v70_${tag}_');

DiningDatabase _newDiningDb(Directory dir) => DiningDatabase(
      injectedFactory: databaseFactoryFfi,
      injectedPath:
          '${dir.path}${Platform.pathSeparator}dining_${dir.hashCode}.db',
    );

BeddingDatabase _newBeddingDb(Directory dir) => BeddingDatabase(
      injectedFactory: databaseFactoryFfi,
      injectedPath:
          '${dir.path}${Platform.pathSeparator}bedding_${dir.hashCode}.db',
    );

String codeOnly(String path) => File(path)
    .readAsStringSync()
    .split('\n')
    .map((l) => l.trim())
    .where((l) => !l.startsWith('//'))
    .join('\n');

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

  group('V70-餐饮位置表（dining.db v2 迁移）', () {
    test('⑴ v1→v2 迁移：位置表+两列补齐，旧食材/厨具数据一条不丢', () async {
      final dir = _tmpDir('migrate');
      final path = '${dir.path}${Platform.pathSeparator}legacy.db';
      // 手造 v1 极简库（只有旧四表中的食材/厨具，验证迁移前探表不硬炸）。
      final legacy = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute('CREATE TABLE dining_ingredients ('
                'id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, '
                'category TEXT NOT NULL, quantity REAL NOT NULL DEFAULT 0, '
                'location TEXT NOT NULL DEFAULT \'\', status TEXT NOT NULL, '
                'is_deleted INTEGER NOT NULL DEFAULT 0)');
            await db.execute('CREATE TABLE dining_tools ('
                'id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, '
                'category TEXT NOT NULL, location TEXT NOT NULL DEFAULT \'\', '
                'status TEXT NOT NULL, is_deleted INTEGER NOT NULL DEFAULT 0)');
            await db.insert('dining_ingredients', <String, Object?>{
              'name': '旧火腿', 'category': 'meat', 'quantity': 2, 'status': 'ample',
            });
            await db.insert('dining_tools', <String, Object?>{
              'name': '旧铁锅', 'category': 'pot', 'status': 'clean',
            });
          },
        ),
      );
      await legacy.close();

      final db = DiningDatabase(
          injectedFactory: databaseFactoryFfi, injectedPath: path);
      final opened = await db.open();
      final tables = await opened.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name LIKE 'dining_%'");
      expect(tables.map((t) => t['name']).toSet(),
          contains(DiningDatabase.tableLocations));
      for (final table in <String>[
        DiningDatabase.tableIngredients,
        DiningDatabase.tableTools,
      ]) {
        final cols = await opened.rawQuery('PRAGMA table_info($table)');
        expect(cols.map((c) => c['name']).toSet(), contains('location_id'),
            reason: '$table 迁移后带 location_id 列');
      }
      expect(await opened.query('dining_ingredients'), hasLength(1));
      expect(await opened.query('dining_tools'), hasLength(1));
      final ing = (await opened.query('dining_ingredients')).first;
      expect(ing['name'], '旧火腿');
      expect(ing['location_id'], isNull, reason: '旧数据 location_id 留空（零迁移）');
      // 位置体系立即可用。
      final locId = await db.addLocation('冰箱冷藏');
      expect(locId, greaterThan(0));
      await db.close();
      dir.deleteSync(recursive: true);
    });

    test('⑵ 位置 CRUD：自由命名+上级可选+改名+软删（列表只出未删）', () async {
      final dir = _tmpDir('crud');
      final db = _newDiningDb(dir);
      await db.open();
      final root = await db.addLocation('厨房');
      final child = await db.addLocation('灶台', parentId: root);
      expect((await db.allLocations()).map((l) => l['name']).toList(),
          <String>['厨房', '灶台']);
      await db.updateLocationName(child, '灶台上层');
      expect((await db.allLocations()).last['name'], '灶台上层');
      // 先删子再删父（删除守卫见 ⑶）。
      await db.deleteLocation(child);
      await db.deleteLocation(root);
      expect(await db.allLocations(), isEmpty);
      await expectThrows(() => db.addLocation(''), '位置名称不能为空');
      await expectThrows(() => db.addLocation('孤儿', parentId: 9999),
          '上级位置不存在或已删除');
      await db.close();
      dir.deleteSync(recursive: true);
    });

    test('⑶ 删除三重拦截：子位置/在架食材/在用厨具都要先腾空', () async {
      final dir = _tmpDir('guard');
      final db = _newDiningDb(dir);
      await db.open();
      final parent = await db.addLocation('米柜');
      await db.addLocation('第二层', parentId: parent);
      await expectThrows(() => db.deleteLocation(parent), '还有子位置');
      final child = (await db.allLocations()).last['id'] as int;
      await db.deleteLocation(child);

      await db.addIngredient(name: '大米', category: 'dried', quantity: 5,
          unit: '斤', expireAt: DateTime.now().millisecondsSinceEpoch + 86400000,
          locationId: parent);
      await expectThrows(() => db.deleteLocation(parent), '还有食材');
      await db.updateIngredientStock(
          (await db.ingredients()).first['id'] as int,
          quantity: 0,
          expireAt: null,
          locationId: null);
      await db.addTool(name: '炒锅', category: 'pot', locationId: parent);
      await expectThrows(() => db.deleteLocation(parent), '还有厨具');
      await db.close();
      dir.deleteSync(recursive: true);
    });

    test('⑷ 食材/厨具选填位置 + 备份五表 + 完整性校验（悬空引用拒）', () async {
      final dir = _tmpDir('backup');
      final db = _newDiningDb(dir);
      await db.open();
      final loc = await db.addLocation('冰箱冷冻');
      await db.addIngredient(name: '冻虾', category: 'seafood', quantity: 1,
          unit: '袋', expireAt: DateTime.now().millisecondsSinceEpoch + 86400000,
          locationId: loc);
      await db.addTool(name: '汤勺', category: 'tableware', locationId: loc);
      final backup = await db.exportBackup();
      expect(backup[DiningDatabase.tableLocations], isNotNull);
      expect(DiningDatabase.tablesInBackupOrder, contains(DiningDatabase.tableLocations));
      expect(BackupIntegrity.validateDiningBackup(backup), isEmpty,
          reason: '真库导出的五表备份应过校验');
      final broken = <String, Object?>{
        ...backup,
        DiningDatabase.tableLocations: <Map<String, Object?>>[
          <String, Object?>{'id': 99, 'name': '  ', 'parent_id': 9999},
        ],
      };
      final issues = BackupIntegrity.validateDiningBackup(broken);
      expect(issues.join('；'), contains('dining_locations[0]（id=99）名称为空'));
      expect(issues.join('；'), contains('parent_id=9999 指向不存在'));
      expect(issues.join('；'), contains('dining_ingredients[0] 的 location_id'));
      await db.close();
      dir.deleteSync(recursive: true);
    });
  });

  group('V70-床品照片（bedding.db v2 迁移）', () {
    test('⑸ v1→v2 迁移：photo_path 列补齐，旧床品数据一条不丢', () async {
      final dir = _tmpDir('migrate');
      final path = '${dir.path}${Platform.pathSeparator}legacy.db';
      final legacy = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute('CREATE TABLE bedding_items ('
                'id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, '
                'category TEXT NOT NULL, season TEXT NOT NULL, '
                'location_id INTEGER, status TEXT NOT NULL, '
                'status_changed_at INTEGER NOT NULL, last_used_at INTEGER, '
                'is_deleted INTEGER NOT NULL DEFAULT 0, deleted_at INTEGER, '
                'created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)');
            final now = DateTime.now().millisecondsSinceEpoch;
            await db.insert('bedding_items', <String, Object?>{
              'name': '旧被子', 'category': 'quilt', 'season': 'winter',
              'status': 'clean', 'status_changed_at': now,
              'created_at': now, 'updated_at': now,
            });
          },
        ),
      );
      await legacy.close();

      final db = BeddingDatabase(
          injectedFactory: databaseFactoryFfi, injectedPath: path);
      final opened = await db.open();
      final cols = await opened.rawQuery('PRAGMA table_info(${BeddingDatabase.tableItems})');
      expect(cols.map((c) => c['name']).toSet(), contains('photo_path'));
      final old = (await opened.query(BeddingDatabase.tableItems)).first;
      expect(old['name'], '旧被子');
      expect(old['photo_path'], isNull, reason: '旧记录照片留空（零迁移）');
      await db.addItem(name: '新褥子', category: 'pad', season: 'all',
          photoPath: 'pad_1.jpg');
      final items = await db.items();
      expect(items.firstWhere((i) => i['name'] == '新褥子')['photo_path'],
          'pad_1.jpg');
      await db.close();
      dir.deleteSync(recursive: true);
    });

    test('⑹ 编辑床品照片落库（表单恒传当前值：没选=清空）', () async {
      final dir = _tmpDir('edit');
      final db = _newBeddingDb(dir);
      await db.open();
      final id = await db.addItem(name: '枕套', category: 'bedding_set',
          season: 'all', photoPath: 'a.jpg');
      final item = (await db.items()).firstWhere((i) => i['id'] == id);
      await db.updateItem(id, name: '枕套', category: 'bedding_set',
          season: 'all', photoPath: 'b.jpg');
      final updated = (await db.items()).firstWhere((i) => i['id'] == id);
      expect(updated['photo_path'], 'b.jpg');
      expect(item['photo_path'], 'a.jpg');
      await db.close();
      dir.deleteSync(recursive: true);
    });
  });

  group('V70-UI 接线源码锁', () {
    test('⑺ 衣橱位置签：四个 tab + 位置列表/新建/改名/删除接线', () {
      final src = codeOnly('lib/ui/wardrobe_page.dart');
      expect(src, contains("Tab(text: '位置')"));
      expect(src, contains('_buildLocationsTab()'));
      expect(src, contains("Key('wardrobe_location_tab_add')"));
      expect(src, contains("Key('wardrobe_location_list')"));
      expect(src, contains("'wardrobe_location_edit_\${l['id']}'"));
      expect(src, contains("'wardrobe_location_del_\${l['id']}'"));
      // 新增衣物表单位置选填（按钮存在 + 保存落 locationId）。
      expect(src, contains('locationId: locationId'),
          reason: '衣橱录入/编辑保存必须落位置 id');
    });

    test('⑻ 床品照片入口：选图按钮 + 列表/详情缩略图 + 表单落参', () {
      final src = codeOnly('lib/ui/bedding_page.dart');
      expect(src, contains("Key('bedding_photo_pick')"));
      expect(src, contains("Key('bedding_photo_img_\${it['id']}')"));
      expect(src, contains('photoPath: photoName'),
          reason: '床品表单保存必须落照片文件名');
      expect(src, contains('bedding_photos'), reason: '照片落在独立目录');
    });

    test('⑼ 餐饮位置：两页 chips + 新建/管理弹窗接线（选填保留 legacy）', () {
      final src = codeOnly('lib/ui/dining_pages.dart');
      expect(src, contains('Future<int?> _showDiningLocationCreate('));
      expect(src, contains('Future<void> _showDiningLocationManager('));
      expect(src, contains("Key('dining_location_create')"));
      expect(src, contains("Key('dining_location_manager')"));
      // 两页都接了「无位置」chip + 保存 locationId（食材页/厨具页各一处）。
      expect('selected: locationId == null'.allMatches(src).length, 2,
          reason: '食材/厨具两页都要有「不填位置」选项');
      expect('locationId: locationId'.allMatches(src).length, 4,
          reason: '两页各自新增/编辑保存都要落位置 id');
    });
  });
}
