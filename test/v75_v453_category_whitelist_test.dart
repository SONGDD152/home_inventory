// V4.5.3（+52）专项测试：衣橱品类白名单漏接线修复。
//
// 背景：+51 给录入 UI 加了 5 个新细类 chip（内衣两件/袜子/内搭两件），
// 但 WardrobeDatabase.validCategoryValues 没扩——PM 真机「选下装内搭点保存
// 报未知品类 bottom_inner」。本测试锁：
// ① 五新细类真实 addItem/updateItem 能保存；
// ② 备份完整性校验放行新细类；
// ③ 白名单与 UI chip 源（clothesSubCategories）字面同源（源码级锁）；
// ④ 版号 +52。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:home_inventory/data/wardrobe_database.dart';
import 'package:home_inventory/domain/backup_integrity.dart';
import 'package:home_inventory/domain/wardrobe_catalog.dart';

Directory _tmpDir() => Directory.systemTemp.createTempSync('v75_wardrobe_');

WardrobeDatabase _newDb(Directory dir) => WardrobeDatabase(
      injectedFactory: databaseFactoryFfi,
      injectedPath:
          '${dir.path}${Platform.pathSeparator}wardrobe_${dir.hashCode}.db',
    );

/// 剥行注释，供源码级锁用（防注释里的字面量蒙混过关）。
String codeOnly(String path) => File(path)
    .readAsLinesSync()
    .where((l) => !l.trimLeft().startsWith('//'))
    .join('\n');

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('V75-+52 品类白名单漏接线修复', () {
    const newSubs = <String>[
      'top_underwear', 'bottom_underwear', 'socks', 'top_inner', 'bottom_inner',
    ];

    test('① 五个新细类在 validCategoryValues 白名单内', () {
      for (final sub in newSubs) {
        expect(WardrobeDatabase.validCategoryValues, contains(sub),
            reason: '$sub 必须放行，否则 UI 能选、保存被拒');
        expect(WardrobeCatalog.clothesSubCategories, contains(sub));
      }
    });

    test('② 真库 addItem 五个新细类全部能保存并读回', () async {
      final db = _newDb(_tmpDir());
      for (final sub in newSubs) {
        final name = '测试-${WardrobeCatalog.subCategoryLabels[sub]}';
        final id = await db.addItem(name: name, category: sub, season: 'all');
        final rows = await (await db.open()).query(
          WardrobeDatabase.tableItems,
          where: 'id = ?',
          whereArgs: <Object?>[id],
        );
        expect(rows.single['category'], sub,
            reason: '$sub 新增应落库原值');
      }
    });

    test('③ 真库 updateItem 把旧细类改成新细类能保存（PM 截图场景）', () async {
      final db = _newDb(_tmpDir());
      final id = await db.addItem(
          name: '秋裤', category: 'bottom', season: 'winter');
      // PM 真机：编辑「秋裤」选「下装内搭」→ 保存曾被拒。
      await db.updateItem(id,
          name: '秋裤', category: 'bottom_inner', season: 'winter');
      final rows = await (await db.open()).query(
        WardrobeDatabase.tableItems,
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
      expect(rows.single['category'], 'bottom_inner');
    });

    test('④ 备份完整性校验放行五个新细类', () {
      final itemRows = <Map<String, Object?>>[
        for (final sub in newSubs)
          <String, Object?>{
            'id': newSubs.indexOf(sub) + 1,
            'name': '测试$sub',
            'category': sub,
            'season': 'all',
            'occasion': 'daily',
            'status': 'clean',
            'location_id': null,
            'is_deleted': 0,
          },
      ];
      final issues = BackupIntegrity.validateWardrobeBackup(<String, Object?>{
        'schemaVersion': 1,
        'locations': <Map<String, Object?>>[],
        'items': itemRows,
        'outfits': <Map<String, Object?>>[],
        'outfit_items': <Map<String, Object?>>[],
      });
      expect(issues.where((s) => s.contains('品类异常')).toList(), isEmpty,
          reason: '新细类不应被备份校验当异常');
    });

    test('⑤ 白名单与 UI chip 源同源（源码级锁）', () {
      final dbSrc = codeOnly('lib/data/wardrobe_database.dart');
      final catSrc = codeOnly('lib/domain/wardrobe_catalog.dart');
      // 两处都逐个列出五个新细类字面（不是间接引用，防改一处忘另一处）。
      for (final sub in newSubs) {
        expect(dbSrc.contains("'$sub'"), isTrue, reason: 'database 漏 $sub');
        expect(catSrc.contains("'$sub'"), isTrue, reason: 'catalog 漏 $sub');
      }
      // UI chip 由 clothesSubCategories 驱动——确认它仍是 chip 来源。
      final uiSrc = codeOnly('lib/ui/wardrobe_page.dart');
      expect(uiSrc.contains('WardrobeCatalog.clothesSubCategories'), isTrue);
    });

    test('⑥ 版号锁：pubspec 4.5.4+53（+53 图书馆模块版，+52 品类白名单修复已上线）', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 4.5.4+53'));
    });
  });
}
