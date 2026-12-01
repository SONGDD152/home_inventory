import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// V4.5.0（+49）：照片随备份打包/还原——纯 Dart 服务（生产由
/// [SystemBackupGateway] 调用；测试直接注入 docs 目录，不碰 path_provider）。
///
/// 背景：衣橱/床品/餐饮的照片图片一直存在应用文档目录的
/// `wardrobe_photos` / `bedding_photos` / `dining_photos` 三个子目录，
/// 备份 JSON 里只有 `photo_path` 相对文件名、没有图片本体——换机/清数据
/// 后恢复只剩路径、照片全丢（PM 2026-11-30 反馈「恢复数据后照片没了」）。
///
/// 方案：导出时把备份引用到的照片文件读成 base64 内嵌到
/// `backup['photos'][domain][fileName]`；恢复时先写回文件，DB 恢复流程
/// 照旧（未知顶层键不影响已有校验/分区恢复）。**旧备份无 photos 节点
/// 时静默跳过**，不报错、不误删手机上现存照片。
///
/// 红线：只读备份引用到的文件（不扫整个目录）、文件名只取 basename
/// 防路径穿越、缺文件跳过不炸备份、三域目录隔离不混写。
class PhotoAttachment {
  PhotoAttachment({Future<String> Function()? docsPathProvider})
      : _docsPathProvider = docsPathProvider ?? _defaultDocsPath;

  /// 备份 JSON 里照片附件的顶层键（与 domains / kind 平级）。
  static const String key = 'photos';

  /// 域 → 照片子目录（三域各自隔离，文件名可重名不冲突）。
  static const Map<String, String> domainFolders = <String, String>{
    'wardrobe': 'wardrobe_photos',
    'bedding': 'bedding_photos',
    'dining': 'dining_photos',
    // V4.5.4（+53 图书馆）：封面随备份打包（PM 完整回执第五部分）。
    'library': 'library_covers',
  };

  final Future<String> Function() _docsPathProvider;

  static Future<String> _defaultDocsPath() async =>
      (await getApplicationDocumentsDirectory()).path;

  /// 导出：扫描备份内所有 `photo_path` 引用，读文件转 base64 挂到
  /// `backup['photos']`。返回嵌入文件数。缺文件/无引用不写节点。
  Future<int> attach(Map<String, Object?> backup) async {
    final refs = _collectRefs(backup);
    if (refs.isEmpty) return 0;
    final docs = await _docsPathProvider();
    final attached = <String, Object?>{};
    for (final entry in refs.entries) {
      final domain = entry.key;
      final folder = domainFolders[domain];
      if (folder == null) continue;
      final names = entry.value;
      if (names.isEmpty) continue;
      final saved = <String, Object?>{};
      for (final name in names) {
        final file = File('$docs${Platform.pathSeparator}$folder'
            '${Platform.pathSeparator}$name');
        if (!file.existsSync()) continue; // 缺文件跳过（不炸备份）。
        try {
          saved[name] = base64Encode(await file.readAsBytes());
        } catch (_) {
          // 读失败（权限/占用）跳过这一张，其余照常打包。
        }
      }
      if (saved.isNotEmpty) attached[domain] = saved;
    }
    if (attached.isEmpty) return 0;
    backup[key] = attached; // 原地挂到备份 map，由调用方 jsonEncode。
    return attached.values
        .whereType<Map<String, Object?>>()
        .fold<int>(0, (n, m) => n + m.length);
  }

  /// 恢复：从 `backup['photos']` 写回手机文档目录（目录不存在则建）。
  /// 旧备份无 photos 节点 → 返回 0 静默跳过。返回还原文件数。
  /// 故意**不删除**目录里已有的照片（旧备份恢复时手机上的照片还在）。
  Future<int> restore(Map<String, Object?> backup) async {
    final photos = backup[key];
    if (photos is! Map) return 0;
    final docs = await _docsPathProvider();
    var count = 0;
    for (final entry in photos.entries) {
      final domain = '${entry.key}';
      final folder = domainFolders[domain];
      if (folder == null) continue;
      final files = entry.value;
      if (files is! Map) continue;
      final dir = Directory('$docs${Platform.pathSeparator}$folder');
      if (!dir.existsSync()) await dir.create(recursive: true);
      for (final fileEntry in files.entries) {
        final name = _safeName('${fileEntry.key}');
        final encoded = fileEntry.value;
        if (name.isEmpty || encoded is! String) continue;
        try {
          await File('${dir.path}${Platform.pathSeparator}$name')
              .writeAsBytes(base64Decode(encoded));
          count++;
        } catch (_) {
          // 单张坏 base64 跳过，不阻断整份恢复。
        }
      }
    }
    return count;
  }

  /// 扫描备份里所有 `photo_path` 引用，按域分组（去重）。
  /// 同时兼容全系统（domains 下多分区）与单域（顶层就是分区）两种形态。
  Map<String, Set<String>> _collectRefs(Map<String, Object?> backup) {
    final result = <String, Set<String>>{};
    void scanBody(String domain, Object? body) {
      if (!domainFolders.containsKey(domain) || body is! Map) return;
      final names = result.putIfAbsent(domain, () => <String>{});
      for (final value in body.values) {
        // 分区表的行数组（List<Map>）里找 photo_path 字段。
        if (value is! List) continue;
        for (final row in value) {
          if (row is! Map) continue;
          final photo = row['photo_path'];
          if (photo is! String) continue;
          final name = _safeName(photo);
          if (name.isNotEmpty) names.add(name);
        }
      }
    }

    final domains = backup['domains'];
    if (domains is Map) {
      // 全系统备份：domains 下每个 key 是域名，value 是分区 body。
      for (final entry in domains.entries) {
        scanBody('${entry.key}', entry.value);
      }
    } else {
      // 单域分区备份：顶层 domain/kind 即域名。
      final domain = '${backup['domain'] ?? backup['kind'] ?? ''}';
      scanBody(domain, backup);
    }
    // 去掉空集合。
    result.removeWhere((_, names) => names.isEmpty);
    return result;
  }

  /// 防路径穿越：只取末段文件名，拒绝 '.' / '..' / 空。
  static String _safeName(String raw) {
    final normalized = raw.replaceAll('\\', '/');
    final parts = normalized.split('/').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '';
    final name = parts.last;
    if (name == '.' || name == '..') return '';
    return name;
  }
}
