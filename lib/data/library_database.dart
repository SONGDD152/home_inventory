import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../domain/library_catalog.dart';

/// V4.5.4（+53）图书馆模块：独立物理库 `library.db` v1（三表）。
///
/// PM 完整回执口径：
/// * **独立模块、独立数据表，不占用知识库结构**——第五个非枚举物理库，
///   不入 [InventoryDomain] 枚举、不注册 hub（同 wardrobe/bedding/dining）。
/// * 图书自身字段（封面/书名/作者/状态/评分/书架位置/读后感/遍数）
///   **只由用户手动改，不跟刷新同步**；
/// * 关联知识条目走**快照模式**——保存引用 ID，点「刷新」按 ID 重新拉
///   正文+批注评论+回顾，覆盖旧快照；源条目删除时标 missing 交 UI 提示
///   「源条目已删除，是否移除？」；
/// * 遍数自动算：首次改「在读」→ 第1遍开始；改「读完」→ 进行中遍补完成
///   日期；「开启第N遍」→ 顺延遍数 + 状态回在读；每遍可加备注。
///
/// ## schema（library.db v1）
/// * `library_books` —— 图书主表（含封面相对文件名/状态/评分/读后感）。
/// * `library_readings` —— 遍数表（第 N 遍 + 起止日期 + 备注）。
/// * `library_entries` —— 关联条目快照（引用 node_id + 正文/批注/回顾 JSON）。
abstract class LibrarySnapshotSource {
  Future<Map<String, Object?>?> entryDetail(int nodeId);
  Future<List<Map<String, Object?>>> annotationsOf(int nodeId);
  Future<List<Map<String, Object?>>> reviewsOf(int nodeId);
}

/// 刷新单条结果。
enum LibraryRefreshResult {
  synced, // 拉取成功，快照已覆盖
  missing, // 源条目已删除（不覆盖旧快照，交 UI 提示是否移除）
  noSource, // 未注入知识源（降级：不炸，保留旧快照）
}

class LibraryDatabase {
  LibraryDatabase({
    DatabaseFactory? injectedFactory,
    String? injectedPath,
    LibrarySnapshotSource? snapshotSource,
  })  : _injectedFactory = injectedFactory,
        _injectedPath = injectedPath,
        _snapshotSource = snapshotSource;

  final DatabaseFactory? _injectedFactory;
  final String? _injectedPath;
  final LibrarySnapshotSource? _snapshotSource;

  /// library.db 专用 schema 版本（首版 v1，全新库不做历史迁移链）。
  static const int version = 1;
  static const String fileName = 'library.db';

  static const String tableBooks = 'library_books';
  static const String tableReadings = 'library_readings';
  static const String tableEntries = 'library_entries';

  Database? _db;
  bool _writesBlocked = false;

  DatabaseFactory get _factory => _injectedFactory ?? databaseFactory;

  Future<String> _resolvePath() async {
    final injected = _injectedPath;
    if (injected != null) return injected;
    return _joinPath(await getDatabasesPath(), fileName);
  }

  static String _joinPath(String a, String b) {
    if (a.endsWith('/')) return '$a$b';
    return '$a/$b';
  }

  Future<Database> open() async {
    final existing = _db;
    if (existing != null && existing.isOpen) return existing;
    final db = await _factory.openDatabase(
      await _resolvePath(),
      options: OpenDatabaseOptions(version: version, onCreate: _onCreate),
    );
    _db = db;
    return db;
  }

  bool get isOpen => _db?.isOpen ?? false;

  void setWritesBlocked(bool blocked) => _writesBlocked = blocked;

  void _guardWrite() {
    if (_writesBlocked) throw StateError('切换数据过程中禁止写入');
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    if (db != null && db.isOpen) await db.close();
  }

  Future<void> reopen() async {
    await close();
    await open();
  }

  Future<void> _onCreate(Database db, int newVersion) async {
    await db.execute('CREATE TABLE $tableBooks ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'title TEXT NOT NULL, '
        'author TEXT NOT NULL, '
        'cover_path TEXT, '
        'status TEXT NOT NULL, '
        'rating INTEGER, '
        'shelf_location TEXT, '
        'reflection TEXT, '
        'is_deleted INTEGER NOT NULL DEFAULT 0, '
        'deleted_at INTEGER, '
        'created_at INTEGER NOT NULL, '
        'updated_at INTEGER NOT NULL)');
    await db.execute('CREATE INDEX idx_library_books_status '
        'ON $tableBooks(status, is_deleted)');
    await db.execute('CREATE TABLE $tableReadings ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'book_id INTEGER NOT NULL, '
        'round INTEGER NOT NULL, '
        'started_at INTEGER NOT NULL, '
        'finished_at INTEGER, '
        'note TEXT, '
        'is_deleted INTEGER NOT NULL DEFAULT 0, '
        'created_at INTEGER NOT NULL, '
        'updated_at INTEGER NOT NULL)');
    await db.execute('CREATE INDEX idx_library_readings_book '
        'ON $tableReadings(book_id, round)');
    await db.execute('CREATE TABLE $tableEntries ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'book_id INTEGER NOT NULL, '
        'node_id INTEGER NOT NULL, '
        'title_snapshot TEXT, '
        'body_json TEXT, '
        'meta_json TEXT, '
        'annotations_json TEXT, '
        'reviews_json TEXT, '
        'last_synced_at INTEGER, '
        'missing INTEGER NOT NULL DEFAULT 0, '
        'is_deleted INTEGER NOT NULL DEFAULT 0, '
        'deleted_at INTEGER, '
        'created_at INTEGER NOT NULL, '
        'updated_at INTEGER NOT NULL)');
    await db.execute('CREATE INDEX idx_library_entries_book '
        'ON $tableEntries(book_id, is_deleted)');
  }

  // ---------- 遍数自动算（纯函数，UI/数据层/测试同源） ----------

  /// 状态切换的遍数计划（不写库，纯函数）。
  /// 返回 `{'status': …, 'openRound': int?, 'finishRound': int?}`：
  /// * `openRound` 非 null = 需新建该编号的遍（开始日期 = now）；
  /// * `finishRound` 非 null = 需给该遍补完成日期 = now。
  ///
  /// 口径：
  /// * 改「在读」且当前没有进行中的遍 → 顺延开新遍（首本=第1遍）；
  ///   已有进行中遍 → 不动（幂等，防重复开遍）。
  /// * 改「读完」且存在进行中遍 → 补最新进行中遍的完成日期。
  /// * 想读/弃读 → 只改状态，不动遍数。
  static Map<String, Object?> planStatusChange({
    required String currentStatus,
    required List<Map<String, Object?>> readings,
    required String newStatus,
    required int now,
  }) {
    if (!LibraryCatalog.statuses.contains(newStatus)) {
      throw ArgumentError.value(newStatus, 'newStatus', '未知阅读状态');
    }
    final active = readings
        .where((r) => (r['is_deleted'] as int?) != 1)
        .toList()
      ..sort((a, b) => (a['round'] as int).compareTo(b['round'] as int));
    final open = active.where((r) => r['finished_at'] == null).toList();
    final maxRound = active.isEmpty
        ? 0
        : active.map((r) => r['round'] as int).reduce((a, b) => a > b ? a : b);
    int? openRound;
    int? finishRound;
    if (newStatus == LibraryCatalog.statusReading && open.isEmpty) {
      openRound = maxRound + 1;
    } else if (newStatus == LibraryCatalog.statusDone && open.isNotEmpty) {
      finishRound = open.last['round'] as int;
    }
    return <String, Object?>{
      'status': newStatus,
      'openRound': openRound,
      'finishRound': finishRound,
      'now': now,
    };
  }

  // ---------- 图书 ----------

  /// 新建图书。书名/作者必填；初始状态若在读则同时生成第1遍（与"首次改在读"
  /// 同口径）。评分 0 视为未评分。
  Future<int> addBook({
    required String title,
    required String author,
    String? coverPath,
    String status = LibraryCatalog.statusWant,
    int? rating,
    String? shelfLocation,
    String? reflection,
    int? now,
  }) async {
    _guardWrite();
    if (title.trim().isEmpty) throw ArgumentError.value(title, 'title', '书名不能为空');
    if (author.trim().isEmpty) throw ArgumentError.value(author, 'author', '作者不能为空');
    if (!LibraryCatalog.statuses.contains(status)) {
      throw ArgumentError.value(status, 'status', '未知阅读状态');
    }
    if (!LibraryCatalog.validRating(rating)) {
      throw ArgumentError.value(rating, 'rating', '评分超出 0-5');
    }
    final db = await open();
    final ts = now ?? DateTime.now().millisecondsSinceEpoch;
    final id = await db.insert(tableBooks, <String, Object?>{
      'title': title.trim(),
      'author': author.trim(),
      'cover_path': coverPath,
      'status': status,
      'rating': rating,
      'shelf_location': shelfLocation,
      'reflection': reflection,
      'is_deleted': 0,
      'created_at': ts,
      'updated_at': ts,
    });
    if (status == LibraryCatalog.statusReading) {
      await db.insert(tableReadings, <String, Object?>{
        'book_id': id,
        'round': 1,
        'started_at': ts,
        'finished_at': null,
        'note': null,
        'is_deleted': 0,
        'created_at': ts,
        'updated_at': ts,
      });
    }
    return id;
  }

  /// 编辑图书信息（不碰状态/遍数——状态走 [setStatus]，遍数走
  /// [startNextRound]/[updateReadingNote]）。null = 不修改该字段。
  Future<void> updateBook(int id, {
    String? title,
    String? author,
    String? coverPath,
    int? rating,
    String? shelfLocation,
    String? reflection,
  }) async {
    _guardWrite();
    final patch = <String, Object?>{};
    if (title != null) {
      if (title.trim().isEmpty) throw ArgumentError.value(title, 'title', '书名不能为空');
      patch['title'] = title.trim();
    }
    if (author != null) {
      if (author.trim().isEmpty) throw ArgumentError.value(author, 'author', '作者不能为空');
      patch['author'] = author.trim();
    }
    if (coverPath != null) patch['cover_path'] = coverPath;
    if (rating != null) {
      if (!LibraryCatalog.validRating(rating)) {
        throw ArgumentError.value(rating, 'rating', '评分超出 0-5');
      }
      patch['rating'] = rating;
    }
    if (shelfLocation != null) patch['shelf_location'] = shelfLocation;
    if (reflection != null) patch['reflection'] = reflection;
    if (patch.isEmpty) return;
    patch['updated_at'] = DateTime.now().millisecondsSinceEpoch;
    final db = await open();
    await db.update(tableBooks, patch, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 详情页切换阅读状态：自动触发遍数记录（计划见 [planStatusChange]）。
  /// **只动 books.status + readings，不碰关联条目快照**。
  Future<void> setStatus(int id, String newStatus, {int? now}) async {
    _guardWrite();
    final db = await open();
    final rows = await db.query(tableBooks,
        where: 'id = ? AND is_deleted = 0', whereArgs: <Object?>[id], limit: 1);
    if (rows.isEmpty) throw ArgumentError.value(id, 'id', '图书不存在');
    final readings = await readingsOf(id);
    final ts = now ?? DateTime.now().millisecondsSinceEpoch;
    final plan = planStatusChange(
      currentStatus: rows.first['status'] as String,
      readings: readings,
      newStatus: newStatus,
      now: ts,
    );
    await db.transaction((txn) async {
      await txn.update(tableBooks, <String, Object?>{
        'status': newStatus,
        'updated_at': ts,
      }, where: 'id = ?', whereArgs: <Object?>[id]);
      final openRound = plan['openRound'] as int?;
      if (openRound != null) {
        await txn.insert(tableReadings, <String, Object?>{
          'book_id': id,
          'round': openRound,
          'started_at': ts,
          'finished_at': null,
          'note': null,
          'is_deleted': 0,
          'created_at': ts,
          'updated_at': ts,
        });
      }
      final finishRound = plan['finishRound'] as int?;
      if (finishRound != null) {
        await txn.update(tableReadings, <String, Object?>{
          'finished_at': ts,
          'updated_at': ts,
        },
            where: 'book_id = ? AND round = ? AND is_deleted = 0',
            whereArgs: <Object?>[id, finishRound]);
      }
    });
  }

  /// 显式「开启第 N 遍」：顺延遍数 + 开始日期=now + 状态回「在读」。
  /// 与 [setStatus] 的自动开遍分开，便于 PM 在读完后再开一遍。
  Future<int> startNextRound(int id, {int? now}) async {
    _guardWrite();
    final db = await open();
    final existing = await readingsOf(id);
    final maxRound = existing.isEmpty
        ? 0
        : existing.map((r) => r['round'] as int).reduce((a, b) => a > b ? a : b);
    final ts = now ?? DateTime.now().millisecondsSinceEpoch;
    final nextRound = maxRound + 1;
    await db.transaction((txn) async {
      await txn.update(tableBooks, <String, Object?>{
        'status': LibraryCatalog.statusReading,
        'updated_at': ts,
      }, where: 'id = ?', whereArgs: <Object?>[id]);
      await txn.insert(tableReadings, <String, Object?>{
        'book_id': id,
        'round': nextRound,
        'started_at': ts,
        'finished_at': null,
        'note': null,
        'is_deleted': 0,
        'created_at': ts,
        'updated_at': ts,
      });
    });
    return nextRound;
  }

  /// 每遍备注（纸质/听书/精读等自由文本）。
  Future<void> updateReadingNote(int readingId, String note) async {
    _guardWrite();
    final db = await open();
    await db.update(tableReadings, <String, Object?>{
      'note': note,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: <Object?>[readingId]);
  }

  Future<List<Map<String, Object?>>> readingsOf(int bookId) async {
    final db = await open();
    return db.query(tableReadings,
        where: 'book_id = ? AND is_deleted = 0',
        whereArgs: <Object?>[bookId],
        orderBy: 'round ASC, id ASC');
  }

  Future<Map<String, Object?>?> bookById(int id) async {
    final db = await open();
    final rows = await db.query(tableBooks,
        where: 'id = ? AND is_deleted = 0', whereArgs: <Object?>[id], limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  /// 书架列表：状态筛选 + 关键词，按最近更新排序（PM 口径）。
  Future<List<Map<String, Object?>>> books({String? status, String? keyword}) async {
    final db = await open();
    final where = <String>['is_deleted = 0'];
    final args = <Object?>[];
    if (status != null && status != 'all') {
      where.add('status = ?');
      args.add(status);
    }
    if (keyword != null && keyword.trim().isNotEmpty) {
      where.add('(title LIKE ? OR author LIKE ?)');
      final kw = '%${keyword.trim()}%';
      args..add(kw)..add(kw);
    }
    return db.query(tableBooks,
        where: where.join(' AND '),
        whereArgs: args,
        orderBy: 'updated_at DESC, id DESC');
  }

  Future<void> deleteBook(int id) async {
    _guardWrite();
    final db = await open();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      await txn.update(tableBooks,
          <String, Object?>{'is_deleted': 1, 'deleted_at': now, 'updated_at': now},
          where: 'id = ?', whereArgs: <Object?>[id]);
      await txn.update(tableReadings,
          <String, Object?>{'is_deleted': 1, 'updated_at': now},
          where: 'book_id = ?', whereArgs: <Object?>[id]);
      await txn.update(tableEntries,
          <String, Object?>{'is_deleted': 1, 'deleted_at': now, 'updated_at': now},
          where: 'book_id = ?', whereArgs: <Object?>[id]);
    });
  }

  // ---------- 关联知识条目（快照模式） ----------

  /// 关联一条知识条目（保存引用 ID）；若注入了知识源则立即拉一次快照。
  Future<int> addEntry(int bookId, int nodeId) async {
    _guardWrite();
    final db = await open();
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = await db.insert(tableEntries, <String, Object?>{
      'book_id': bookId,
      'node_id': nodeId,
      'title_snapshot': null,
      'body_json': null,
      'meta_json': null,
      'annotations_json': null,
      'reviews_json': null,
      'last_synced_at': null,
      'missing': 0,
      'is_deleted': 0,
      'created_at': now,
      'updated_at': now,
    });
    if (_snapshotSource != null) {
      await refreshEntry(id);
    }
    return id;
  }

  /// 移除关联（软删快照行，不碰知识库）。
  Future<void> removeEntry(int refId) async {
    _guardWrite();
    final db = await open();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(tableEntries,
        <String, Object?>{'is_deleted': 1, 'deleted_at': now, 'updated_at': now},
        where: 'id = ?', whereArgs: <Object?>[refId]);
  }

  Future<List<Map<String, Object?>>> entriesOf(int bookId) async {
    final db = await open();
    return db.query(tableEntries,
        where: 'book_id = ? AND is_deleted = 0',
        whereArgs: <Object?>[bookId],
        orderBy: 'id ASC');
  }

  /// 刷新单条快照：重拉正文+批注评论+回顾，**只写 library_entries**，
  /// 绝不碰图书自身字段与遍数。源条目已删除 → 标 missing=1 并返回 missing。
  Future<LibraryRefreshResult> refreshEntry(int refId, {int? now}) async {
    _guardWrite();
    final source = _snapshotSource;
    if (source == null) return LibraryRefreshResult.noSource;
    final db = await open();
    final rows = await db.query(tableEntries,
        where: 'id = ? AND is_deleted = 0', whereArgs: <Object?>[refId], limit: 1);
    if (rows.isEmpty) throw ArgumentError.value(refId, 'refId', '关联条目不存在');
    final nodeId = rows.first['node_id'] as int;
    final detail = await source.entryDetail(nodeId);
    if (detail == null) {
      await db.update(tableEntries, <String, Object?>{'missing': 1},
          where: 'id = ?', whereArgs: <Object?>[refId]);
      return LibraryRefreshResult.missing;
    }
    final annotations = await source.annotationsOf(nodeId);
    final reviews = await source.reviewsOf(nodeId);
    final node = detail['node'] as Map<String, Object?>? ?? const {};
    final entry = detail['entry'] as Map<String, Object?>?;
    final meta = detail['meta'] as Map<String, String>? ?? const {};
    final ts = now ?? DateTime.now().millisecondsSinceEpoch;
    await db.update(tableEntries, <String, Object?>{
      'title_snapshot': node['title'] as String? ?? '',
      'body_json': entry == null ? null : jsonEncode(entry),
      'meta_json': jsonEncode(meta),
      'annotations_json': jsonEncode(annotations),
      'reviews_json': jsonEncode(reviews),
      'last_synced_at': ts,
      'missing': 0,
      'updated_at': ts,
    }, where: 'id = ?', whereArgs: <Object?>[refId]);
    return LibraryRefreshResult.synced;
  }

  /// 刷新一本书下全部关联条目。返回 {synced, missing, noSource}。
  Future<Map<String, int>> refreshAllOfBook(int bookId, {int? now}) async {
    final refs = await entriesOf(bookId);
    final out = <String, int>{'synced': 0, 'missing': 0, 'noSource': 0};
    for (final ref in refs) {
      final result = await refreshEntry(ref['id'] as int, now: now);
      out[result.name] = (out[result.name] ?? 0) + 1;
    }
    return out;
  }

  /// 快照解码（UI 展示用；JSON 坏串不炸，降级空列表）。
  static List<Map<String, Object?>> decodeRows(String? raw) {
    if (raw == null || raw.isEmpty) return const <Map<String, Object?>>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <Map<String, Object?>>[];
      return decoded
          .whereType<Map>()
          .map((m) => <String, Object?>{
                for (final e in m.entries) '${e.key}': e.value,
              })
          .toList();
    } catch (_) {
      return const <Map<String, Object?>>[];
    }
  }

  /// 快照正文解码（单条 entry map）。
  static Map<String, Object?>? decodeBody(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map
          ? <String, Object?>{for (final e in decoded.entries) '${e.key}': e.value}
          : null;
    } catch (_) {
      return null;
    }
  }

  // ---------- 备份 / 恢复（全系统 library 分区 + 独立备份区） ----------

  Future<Map<String, Object?>> exportBackup() async {
    final db = await open();
    return <String, Object?>{
      'app': 'home_inventory',
      'domain': 'library',
      'kind': 'library',
      'schemaVersion': version,
      tableBooks: await db.query(tableBooks, orderBy: 'id ASC'),
      tableReadings: await db.query(tableReadings, orderBy: 'id ASC'),
      tableEntries: await db.query(tableEntries, orderBy: 'id ASC'),
    };
  }

  Future<void> restoreBackup(Map<String, Object?> backup) async {
    if (backup['kind'] != 'library' && backup['domain'] != 'library') {
      throw ArgumentError.value(backup['kind'], 'kind', '备份分区类型不符');
    }
    final sv = (backup['schemaVersion'] as num?)?.toInt();
    if (sv == null || sv > version) {
      throw ArgumentError.value(sv, 'schemaVersion', '备份版本过高，请先升级 app');
    }
    if (sv <= 0) throw ArgumentError.value(sv, 'schemaVersion', '备份版本非法');
    final db = await open();
    await db.transaction((txn) async {
      await txn.delete(tableEntries);
      await txn.delete(tableReadings);
      await txn.delete(tableBooks);
      for (final table in <String>[tableBooks, tableReadings, tableEntries]) {
        final rows = (backup[table] as List<Object?>?) ?? <Object?>[];
        for (final row in rows) {
          if (row is! Map) continue;
          await txn.insert(table, <String, Object?>{
            for (final e in row.entries) '${e.key}': e.value,
          });
        }
      }
    });
  }
}
