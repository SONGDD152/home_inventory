// V4.5.4（+53）追加专项：餐饮菜谱/食材/厨具录入加照片 + 推荐穿搭带位置。
//
// 锁四件事（PM 连续三条反馈）：
// ① dining.db v2→v3 厨具表加 photo_path（探表迁移，老行不丢）；
// ② 三个写口真能写照片（addTool/updateTool/addIngredient/updateIngredientMeta）；
// ③ 四个录入表单都有照片入口、列表缩略图可见（接线存在≠用户点得到）；
// ④ 推荐/搭配共用物品行显示「收在：一级柜 · 二级层」。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:home_inventory/data/dining_database.dart';

Directory _tmpDir(String tag) =>
    Directory.systemTemp.createTempSync('v78_${tag}_');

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

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  test('① 首建 v3：厨具表带 photo_path（菜谱/食材早有列）', () async {
    final dir = _tmpDir('fresh');
    final db = _newDiningDb(dir);
    final d = await db.open();
    expect(DiningDatabase.version, 3);
    for (final table in <String>[
      DiningDatabase.tableRecipes,
      DiningDatabase.tableIngredients,
      DiningDatabase.tableTools,
    ]) {
      final info = await d.rawQuery('PRAGMA table_info($table)');
      expect(info.any((c) => c['name'] == 'photo_path'), isTrue,
          reason: '$table 必须能存照片相对文件名');
    }
    await db.close();
    dir.deleteSync(recursive: true);
  });

  test('② v2→v3 迁移：极简 legacy 厨具表加列，老行照旧', () async {
    final dir = _tmpDir('mig');
    final path = '${dir.path}${Platform.pathSeparator}legacy.db';
    final legacy = await databaseFactoryFfi.openDatabase(path);
    await legacy.execute('CREATE TABLE dining_tools ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'name TEXT NOT NULL, category TEXT NOT NULL, '
        'location TEXT NOT NULL DEFAULT "", location_id INTEGER, '
        'status TEXT NOT NULL, status_changed_at INTEGER NOT NULL, '
        'is_deleted INTEGER NOT NULL DEFAULT 0, deleted_at INTEGER, '
        'created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)');
    await legacy.insert('dining_tools', <String, Object?>{
      'name': '老铁锅',
      'category': 'pot',
      'status': 'clean',
      'status_changed_at': 1,
      'created_at': 1,
      'updated_at': 1,
    });
    await legacy.execute('PRAGMA user_version = 2');
    await legacy.close();

    final db = DiningDatabase(
        injectedFactory: databaseFactoryFfi, injectedPath: path);
    final d = await db.open();
    final info = await d.rawQuery('PRAGMA table_info(dining_tools)');
    expect(info.any((c) => c['name'] == 'photo_path'), isTrue);
    final rows = await d.query('dining_tools');
    expect(rows.length, 1);
    expect(rows.first['name'], '老铁锅', reason: '迁移只加列不动老行');
    expect(rows.first['photo_path'], isNull);
    await db.close();
    dir.deleteSync(recursive: true);
  });

  test('③ 厨具照片写口往返：新增带图 + 编辑换图', () async {
    final dir = _tmpDir('tool');
    final db = _newDiningDb(dir);
    final id = await db.addTool(
        name: '炒锅', category: 'pot', photoPath: 'd_1.jpg');
    await db.updateTool(id,
        name: '炒锅', category: 'pot', photoPath: 'd_2.jpg');
    final row = (await db.toolById(id))!;
    expect(row['photo_path'], 'd_2.jpg');
    await db.close();
    dir.deleteSync(recursive: true);
  });

  test('④ 食材编辑写口能换图（不碰数量/过期）', () async {
    final dir = _tmpDir('ing');
    final db = _newDiningDb(dir);
    final id = await db.addIngredient(
      name: '鸡蛋',
      category: 'meat',
      quantity: 0,
      photoPath: 'd_1.jpg',
    );
    await db.updateIngredientMeta(id,
        name: '鸡蛋', category: 'meat', photoPath: 'd_3.jpg');
    final row = (await db.ingredients())
        .firstWhere((r) => r['id'] == id);
    expect(row['photo_path'], 'd_3.jpg');
    await db.close();
    dir.deleteSync(recursive: true);
  });

  test('⑤ 备份导出含厨具照片列（照片随包＝列先随包）', () async {
    final dir = _tmpDir('backup');
    final db = _newDiningDb(dir);
    final id = await db.addTool(
        name: '汤勺', category: 'pot', photoPath: 'd_9.jpg');
    final backup = await db.exportBackup();
    final rows = backup[DiningDatabase.tableTools] as List<Object?>;
    expect(rows.length, 1);
    expect((rows.first as Map<Object?, Object?>)['photo_path'], 'd_9.jpg');
    expect((rows.first as Map<Object?, Object?>)['id'], id);
    await db.close();
    dir.deleteSync(recursive: true);
  });

  test('⑥ 源码锁：三表单照片入口 + 单一采集实现 + 列表缩略图', () {
    final ui = codeOnly('lib/ui/dining_pages.dart');
    expect(ui, contains('Future<String?> _pickDiningPhoto() async'),
        reason: '四页共用的照片采集实现');
    for (final key in <String>[
      'dining_recipe_pick_photo',
      'dining_ing_pick_photo',
      'dining_tool_pick_photo',
    ]) {
      expect(ui, contains(key), reason: '录入表单必须有照片入口：$key');
    }
    expect('photoPath: pendingPhoto'.allMatches(ui).length >= 6, isTrue,
        reason: '菜谱/食材/厨具各两处写口要接上照片');
    expect('Image.file(photo'.allMatches(ui).length >= 4, isTrue,
        reason: '今日饮食/菜谱/食材/厨具列表都要看得见照片');
  });

  test('⑦ 源码锁：推荐穿搭共用物品行带「收在：<位置>」', () {
    final ui = codeOnly('lib/ui/wardrobe_page.dart');
    expect(ui, contains("String? _pieceLocationLabel("));
    expect(ui, contains("'收在：\$location'"));
    expect(ui, contains("Key('wardrobe_piece_location')"));
    expect(ui, contains("for (final p in set) _pieceRow(p)"),
        reason: '推荐套装仍走共用渲染器');
  });

  test('⑧ 版号锁：4.5.6+55（照片与推荐位置并入未上线版，不升号）', () {
    expect(File('pubspec.yaml').readAsStringSync(),
        contains('version: 4.5.6+55'));
  });
}
