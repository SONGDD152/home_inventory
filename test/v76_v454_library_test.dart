// V4.5.4（+53）图书馆模块专项测试。
//
// PM 完整回执验收重点：
// ① 遍数自动算且独立于刷新（首次在读→第1遍、读完→补完成日期、
//    开启第N遍→顺延+状态回在读；刷新不碰 books/readings）；
// ② 刷新只更新条目快照（正文/批注/回顾 JSON 覆盖，源删标 missing）；
// ③ 三区默认折叠 + 时间戳精确到分钟（源码级锁）；
// ④ 独立库/分区键/封面随包/备份校验/版号接线。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:home_inventory/data/library_database.dart';
import 'package:home_inventory/data/photo_attachment.dart';
import 'package:home_inventory/domain/backup_integrity.dart';
import 'package:home_inventory/domain/full_system_backup.dart';
import 'package:home_inventory/domain/library_catalog.dart';

Directory _tmpDir() => Directory.systemTemp.createTempSync('v76_library_');

LibraryDatabase _newDb(Directory dir, {LibrarySnapshotSource? source}) =>
    LibraryDatabase(
      injectedFactory: databaseFactoryFfi,
      injectedPath:
          '${dir.path}${Platform.pathSeparator}library_${dir.hashCode}.db',
      snapshotSource: source,
    );

/// 剥行注释的源码级锁（防注释里的字面量蒙混过关）。
String codeOnly(String path) => File(path)
    .readAsLinesSync()
    .where((l) => !l.trimLeft().startsWith('//'))
    .join('\n');

/// 假知识快照源（不碰 knowledge.db / path_provider）。
class _FakeKnowledgeSource implements LibrarySnapshotSource {
  final Map<int, Map<String, Object?>?> details = <int, Map<String, Object?>?>{};
  final Map<int, List<Map<String, Object?>>> annotations =
      <int, List<Map<String, Object?>>>{};
  final Map<int, List<Map<String, Object?>>> reviews =
      <int, List<Map<String, Object?>>>{};

  @override
  Future<Map<String, Object?>?> entryDetail(int nodeId) async => details[nodeId];

  @override
  Future<List<Map<String, Object?>>> annotationsOf(int nodeId) async =>
      annotations[nodeId] ?? const <Map<String, Object?>>[];

  @override
  Future<List<Map<String, Object?>>> reviewsOf(int nodeId) async =>
      reviews[nodeId] ?? const <Map<String, Object?>>[];
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('V76-+53 图书馆：遍数自动算', () {
    test('① 纯函数：首次改在读→开第1遍', () {
      final plan = LibraryDatabase.planStatusChange(
        currentStatus: LibraryCatalog.statusWant,
        readings: const <Map<String, Object?>>[],
        newStatus: LibraryCatalog.statusReading,
        now: 1000,
      );
      expect(plan['status'], LibraryCatalog.statusReading);
      expect(plan['openRound'], 1);
      expect(plan['finishRound'], isNull);
    });

    test('② 纯函数：改读完→补进行中遍的完成日期', () {
      final plan = LibraryDatabase.planStatusChange(
        currentStatus: LibraryCatalog.statusReading,
        readings: <Map<String, Object?>>[
          <String, Object?>{'round': 1, 'finished_at': null, 'is_deleted': 0},
        ],
        newStatus: LibraryCatalog.statusDone,
        now: 2000,
      );
      expect(plan['openRound'], isNull);
      expect(plan['finishRound'], 1);
    });

    test('③ 纯函数：已有进行中遍再改在读→幂等不开新遍', () {
      final plan = LibraryDatabase.planStatusChange(
        currentStatus: LibraryCatalog.statusDone,
        readings: <Map<String, Object?>>[
          <String, Object?>{'round': 2, 'finished_at': null, 'is_deleted': 0},
        ],
        newStatus: LibraryCatalog.statusReading,
        now: 3000,
      );
      expect(plan['openRound'], isNull);
    });

    test('④ 真库：在读→读完→开启第N遍，遍数顺延且状态回在读', () async {
      final db = _newDb(_tmpDir());
      final id = await db.addBook(
          title: '置身事内', author: '兰小欢', status: LibraryCatalog.statusWant);
      await db.setStatus(id, LibraryCatalog.statusReading, now: 1000);
      var rounds = await db.readingsOf(id);
      expect(rounds.length, 1);
      expect(rounds.first['round'], 1);
      expect(rounds.first['started_at'], 1000);
      await db.setStatus(id, LibraryCatalog.statusDone, now: 2000);
      rounds = await db.readingsOf(id);
      expect((await db.bookById(id))!['status'], LibraryCatalog.statusDone);
      expect(rounds.first['finished_at'], 2000);
      final next = await db.startNextRound(id, now: 3000);
      expect(next, 2);
      rounds = await db.readingsOf(id);
      expect(rounds.length, 2);
      expect(rounds.last['started_at'], 3000);
      expect(rounds.last['finished_at'], isNull);
      expect((await db.bookById(id))!['status'], LibraryCatalog.statusReading);
    });

    test('⑤ 每遍备注可写', () async {
      final db = _newDb(_tmpDir());
      final id = await db.addBook(
          title: '书', author: '作者', status: LibraryCatalog.statusReading);
      final rounds = await db.readingsOf(id);
      await db.updateReadingNote(rounds.first['id'] as int, '听书');
      expect((await db.readingsOf(id)).first['note'], '听书');
    });

    test('⑥ 新建书初始状态在读即生成第1遍', () async {
      final db = _newDb(_tmpDir());
      final id = await db.addBook(
          title: '书', author: '作者', status: LibraryCatalog.statusReading);
      expect((await db.readingsOf(id)).single['round'], 1);
    });
  });

  group('V76-+53 图书馆：刷新只更新快照', () {
    test('⑦ 刷新覆盖正文/批注/回顾，不动图书字段与遍数', () async {
      final source = _FakeKnowledgeSource();
      final db = _newDb(_tmpDir(), source: source);
      final bookId = await db.addBook(
        title: '书', author: '作者', status: LibraryCatalog.statusReading,
        rating: 4, shelfLocation: 'A-1', reflection: '读后感原文',
      );
      await db.setStatus(bookId, LibraryCatalog.statusDone, now: 1111);
      source.details[9] = <String, Object?>{
        'node': <String, Object?>{'title': '条目甲'},
        'entry': <String, Object?>{'core_summary': '一句话核心', 'source': '书'},
        'meta': <String, String>{},
      };
      source.annotations[9] = <Map<String, Object?>>[
        <String, Object?>{'content': '批注一', 'created_at': 1730000000000},
      ];
      source.reviews[9] = <Map<String, Object?>>[
        <String, Object?>{'content': '回顾一', 'reviewed_at': 1730000100000},
      ];
      final refId = await db.addEntry(bookId, 9);
      expect(await db.refreshEntry(refId, now: 2222),
          LibraryRefreshResult.synced);

      final ref = (await db.entriesOf(bookId)).single;
      expect(ref['title_snapshot'], '条目甲');
      expect(ref['last_synced_at'], 2222);
      expect(LibraryDatabase.decodeBody(ref['body_json'] as String?)?['core_summary'],
          '一句话核心');
      expect(LibraryDatabase.decodeRows(ref['annotations_json'] as String?).single['content'],
          '批注一');
      expect(LibraryDatabase.decodeRows(ref['reviews_json'] as String?).single['content'],
          '回顾一');

      // 图书自身字段与遍数原封不动。
      final book = (await db.bookById(bookId))!;
      expect(book['rating'], 4);
      expect(book['shelf_location'], 'A-1');
      expect(book['reflection'], '读后感原文');
      expect(book['status'], LibraryCatalog.statusDone);
      expect((await db.readingsOf(bookId)).single['finished_at'], 1111);
    });

    test('⑧ 源条目删除→标 missing 且旧快照不被覆盖', () async {
      final source = _FakeKnowledgeSource();
      final db = _newDb(_tmpDir(), source: source);
      final bookId = await db.addBook(title: '书', author: '作者');
      source.details[7] = <String, Object?>{
        'node': <String, Object?>{'title': '旧标题'},
        'entry': <String, Object?>{'core_summary': '旧核心'},
        'meta': <String, String>{},
      };
      final refId = await db.addEntry(bookId, 7);
      final before = (await db.entriesOf(bookId)).single;
      source.details[7] = null; // 源条目被删
      expect(await db.refreshEntry(refId, now: 3333),
          LibraryRefreshResult.missing);
      final after = (await db.entriesOf(bookId)).single;
      expect(after['missing'], 1);
      expect(after['title_snapshot'], before['title_snapshot']);
      expect(after['body_json'], before['body_json']);
    });

    test('⑨ 无知识源时刷新降级不炸，保留旧快照', () async {
      final db = _newDb(_tmpDir());
      final bookId = await db.addBook(title: '书', author: '作者');
      final refId = await db.addEntry(bookId, 5);
      expect(await db.refreshEntry(refId), LibraryRefreshResult.noSource);
      expect((await db.entriesOf(bookId)).single['missing'], 0);
    });
  });

  group('V76-+53 图书馆：备份/接线/格式', () {
    test('⑩ 备份往返：三表行数保真', () async {
      final db = _newDb(_tmpDir());
      final id = await db.addBook(title: '书', author: '作者');
      await db.addEntry(id, 42);
      final backup = await db.exportBackup();
      expect(backup['domain'], 'library');
      expect(backup['kind'], 'library');
      expect(BackupIntegrity.ensureValid,
          isA<Function>()); // 门卫可调用（下方实际校验）
      BackupIntegrity.ensureValid(backup,
          knowledge: false, library: true);
      final db2 = _newDb(_tmpDir());
      await db2.restoreBackup(backup);
      expect((await db2.books()).length, 1);
      expect((await db2.entriesOf(id)).length, 1);
    });

    test('⑪ 完整性校验拦空书名/坏外键', () async {
      final bad = <String, Object?>{
        'domain': 'library',
        'kind': 'library',
        'schemaVersion': 1,
        LibraryDatabase.tableBooks: <Object?>[
          <String, Object?>{'id': 1, 'title': '', 'author': '作者', 'status': 'want'},
        ],
        LibraryDatabase.tableReadings: <Object?>[],
        LibraryDatabase.tableEntries: <Object?>[],
      };
      expect(BackupIntegrity.validateLibraryBackup(bad),
          contains(contains('书名为空')));
    });

    test('⑫ 封面随备份打包：library→library_covers 域已接线', () {
      expect(PhotoAttachment.domainFolders['library'], 'library_covers');
    });

    test('⑬ 全系统 library 分区键常量', () {
      expect(FullSystemBackup.libraryPartitionKey, 'library');
    });

    test('⑭ 时间戳精确到分钟格式', () {
      final ms = DateTime(2026, 3, 5, 14, 30, 45).millisecondsSinceEpoch;
      expect(LibraryCatalog.formatMinute(ms), '2026-03-05 14:30');
    });

    test('⑮ 源码锁：页签第3位 + 三区默认折叠 + 状态四档', () {
      final ui = codeOnly('lib/ui/knowledge_page.dart');
      final lib = codeOnly('lib/ui/library_page.dart');
      expect(ui, contains("Key('knowledge_tab_library')"));
      // 页签顺序：tree 之后、creative 之前。
      expect(ui.indexOf("Key('knowledge_tab_library')"),
          greaterThan(ui.indexOf("Key('knowledge_tab_tree')")));
      expect(ui.indexOf("Key('knowledge_tab_library')"),
          lessThan(ui.indexOf("Key('knowledge_tab_creative')")));
      expect(lib, contains('library_entry_body_'));
      expect(lib, contains('library_entry_annotations_'));
      expect(lib, contains('library_entry_reviews_'));
      // 三区状态位初始 false = 默认折叠，点开才 setState 翻转。
      expect(lib, contains('bool _bodyOpen = false'));
      expect(lib, contains('bool _annotationsOpen = false'));
      expect(lib, contains('bool _reviewsOpen = false'));
      expect(lib, contains('library_filter_'));
      expect(lib, contains('library_next_round'));
    });

    test('⑯ 源码锁：刷新只写 library_entries（interface 接线）', () {
      final data = codeOnly('lib/data/library_database.dart');
      // 刷新只 db.update(tableEntries, …)，绝不写 tableBooks/tableReadings。
      expect(data, contains("db.update(tableEntries"));
      expect(data, contains("'missing': 1"));
      expect(data, contains('refreshAllOfBook'));
      expect(data, contains('LibrarySnapshotSource'));
      // 知识库 implements 接口（组合根注入快照源）。
      final knowledge = codeOnly('lib/data/knowledge_database.dart');
      expect(knowledge, contains('implements LibrarySnapshotSource'));
    });

    test('⑰ 版号锁 +53', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 4.5.4+53'));
      final data = codeOnly('lib/data/library_database.dart');
      expect(data, contains('static const int version = 1'));
      expect(data, contains("static const String fileName = 'library.db'"));
    });
  });
}
