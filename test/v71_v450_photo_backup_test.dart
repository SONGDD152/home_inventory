// V4.5.0（+49）照片随备份打包/还原专项测试。
//
// PM 真机反馈（2026-11-30）：「为什么恢复数据后照片没了」——查得根因：
// 衣橱/床品/餐饮的照片图片存在应用文档目录三个子目录，备份 JSON 里只有
// photo_path 相对文件名，没有图片本体；换机/清数据后恢复只剩路径。
//
// 修复：PhotoAttachment 导出时把引用到的照片 base64 内嵌 backup['photos']，
// 恢复时写回；生产网关 SystemBackupGateway 三个文件出入口统一接线。
//
// 范式：服务真往返 = 临时目录 + 真文件 + 纯 test()；
// 网关接线 = 源码级锁（codeOnly 剥行注释，V4.1.5「方法存在≠接线存在」）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:home_inventory/data/backup_gateway.dart';
import 'package:home_inventory/data/photo_attachment.dart';
import 'package:home_inventory/domain/backup_archiver.dart';

Directory _tmpDir(String tag) =>
    Directory.systemTemp.createTempSync('v71_${tag}_');

String codeOnly(String path) => File(path)
    .readAsStringSync()
    .split('\n')
    .map((l) => l.trim())
    .where((l) => !l.startsWith('//'))
    .join('\n');

void main() {
  test('⑴ 单域分区备份：照片内嵌→JSON 往返→还原，字节逐字一致', () async {
    final dir = _tmpDir('single');
    final photoDir = Directory('${dir.path}${Platform.pathSeparator}wardrobe_photos');
    await photoDir.create(recursive: true);
    final bytes = <int>[0xff, 0xd8, 0xff, 1, 2, 3, 0xff, 0xd9];
    await File('${photoDir.path}${Platform.pathSeparator}w_1.jpg')
        .writeAsBytes(bytes);
    final attachment = PhotoAttachment(docsPathProvider: () async => dir.path);

    final backup = <String, Object?>{
      'app': 'home_inventory',
      'domain': 'wardrobe',
      'kind': 'wardrobe',
      'schemaVersion': 1,
      'wardrobe_items': <Map<String, Object?>>[
        <String, Object?>{'id': 1, 'name': '外套', 'photo_path': 'w_1.jpg'},
      ],
    };
    final count = await attachment.attach(backup);
    expect(count, 1);
    final photos = backup[PhotoAttachment.key] as Map;
    expect((photos['wardrobe'] as Map)['w_1.jpg'], base64Encode(bytes));
    // 真 JSON 往返。
    final decoded = jsonDecode(jsonEncode(backup)) as Map<String, Object?>;
    // 删掉手机照片模拟换机。
    await File('${photoDir.path}${Platform.pathSeparator}w_1.jpg').delete();
    expect(
        File('${photoDir.path}${Platform.pathSeparator}w_1.jpg').existsSync(),
        isFalse);
    final restored = await attachment.restore(decoded);
    expect(restored, 1);
    final back = await File('${photoDir.path}${Platform.pathSeparator}w_1.jpg')
        .readAsBytes();
    expect(back, bytes, reason: '还原后照片字节必须与原件逐字一致');
    dir.deleteSync(recursive: true);
  });

  test('⑵ 全系统备份：三域照片各自隔离，目录不混写', () async {
    final dir = _tmpDir('full');
    final attachment = PhotoAttachment(docsPathProvider: () async => dir.path);
    final payload = <int>[1, 2, 3];
    // V4.5.4（+53 图书馆）：本例覆盖四域（新增 library 封面域）。
    const domainsUnderTest = <String>['wardrobe', 'bedding', 'dining', 'library'];
    for (final domain in domainsUnderTest) {
      final folder = PhotoAttachment.domainFolders[domain]!;
      final d = Directory('${dir.path}${Platform.pathSeparator}$folder');
      await d.create(recursive: true);
      // 三域用同名文件，验证隔离不覆盖。
      await File('${d.path}${Platform.pathSeparator}same.jpg')
          .writeAsBytes(<int>[...payload, domain.codeUnitAt(0)]);
    }
    final backup = <String, Object?>{
      'app': 'home_inventory',
      'kind': 'full_system',
      'domains': <String, Object?>{
        'wardrobe': <String, Object?>{
          'wardrobe_items': <Map<String, Object?>>[
            <String, Object?>{'photo_path': 'same.jpg'},
          ],
        },
        'bedding': <String, Object?>{
          'bedding_items': <Map<String, Object?>>[
            <String, Object?>{'photo_path': 'same.jpg'},
          ],
        },
        'dining': <String, Object?>{
          'dining_recipes': <Map<String, Object?>>[
            <String, Object?>{'photo_path': 'same.jpg'},
          ],
        },
        // V4.5.4（+53）：图书馆分区封面随包打包。
        'library': <String, Object?>{
          'library_books': <Map<String, Object?>>[
            <String, Object?>{'photo_path': 'same.jpg'},
          ],
        },
      },
    };
    expect(await attachment.attach(backup), 4);
    for (final d in PhotoAttachment.domainFolders.values) {
      final folder = Directory('${dir.path}${Platform.pathSeparator}$d');
      for (final f in folder.listSync()) {
        await f.delete();
      }
    }
    final decoded = jsonDecode(jsonEncode(backup)) as Map<String, Object?>;
    expect(await attachment.restore(decoded), 4);
    for (final domain in domainsUnderTest) {
      final folder = PhotoAttachment.domainFolders[domain]!;
      final back = await File('${dir.path}${Platform.pathSeparator}$folder'
              '${Platform.pathSeparator}same.jpg')
          .readAsBytes();
      expect(back.last, domain.codeUnitAt(0),
          reason: '$domain 同名照片不能被别的域覆盖');
    }
    dir.deleteSync(recursive: true);
  });

  test('⑶ 旧备份无 photos 键：静默跳过不报错、不删现有照片', () async {
    final dir = _tmpDir('legacy');
    final attachment = PhotoAttachment(docsPathProvider: () async => dir.path);
    final d = Directory('${dir.path}${Platform.pathSeparator}wardrobe_photos');
    await d.create(recursive: true);
    final keep = File('${d.path}${Platform.pathSeparator}keep.jpg');
    await keep.writeAsBytes(<int>[9, 9, 9]);
    final legacy = <String, Object?>{'app': 'home_inventory', 'kind': 'wardrobe'};
    expect(await attachment.restore(legacy), 0);
    expect(keep.existsSync(), isTrue, reason: '旧备份恢复不能误删手机现有照片');
    // 空 photos 节点同理。
    expect(
        await attachment.restore(<String, Object?>{
          'photos': <String, Object?>{},
        }),
        0);
    dir.deleteSync(recursive: true);
  });

  test('⑷ 缺文件/路径穿越/坏 base64：逐张跳过不炸整份备份', () async {
    final dir = _tmpDir('bad');
    final attachment = PhotoAttachment(docsPathProvider: () async => dir.path);
    final backup = <String, Object?>{
      'domain': 'wardrobe',
      'wardrobe_items': <Map<String, Object?>>[
        <String, Object?>{'photo_path': 'missing.jpg'}, // 缺文件
        <String, Object?>{'photo_path': '../../etc/passwd'}, // 穿越
      ],
    };
    expect(await attachment.attach(backup), 0);
    expect(backup.containsKey(PhotoAttachment.key), isFalse,
        reason: '无一张成功时不写 photos 节点');
    final broken = <String, Object?>{
      'photos': <String, Object?>{
        'wardrobe': <String, Object?>{
          '../../evil.jpg': 'not-base64!!!',
          'ok.jpg': base64Encode(<int>[4, 5]),
        },
      },
    };
    expect(await attachment.restore(broken), 1,
        reason: '坏项跳过、正常项照常还原');
    dir.deleteSync(recursive: true);
  });

  test('⑸ 内网关三个文件出入口全接线（写/存/读缺一不可）', () {
    final src = codeOnly('lib/data/backup_gateway.dart');
    // writeBackupFile：写分享临时文件前内嵌。
    expect(src, contains('Future<String> writeBackupFile(String json) async {'));
    expect(src, contains('final enriched = await _withPhotos(json);'));
    expect(src, contains('await file.writeAsString(enriched, encoding: utf8)'));
    // saveBytesToDevice：SAF 保存前内嵌（含 .json 限定，不误伤 Excel/Word）。
    expect(src, contains("fileName.toLowerCase().endsWith('.json')"));
    expect(src, contains('await photoAttachment!.attach(decoded)'));
    expect(src, contains('bytes: payload'));
    // readBackupFile：DB 恢复前先还原照片。
    expect(src, contains('Future<String> readBackupFile(String path) async {'));
    expect(src, contains('await _restorePhotos(json);'));
    // 生产网关默认自带附件实例（5 处空构造不漏接）。
    expect(src, contains('SystemBackupGateway({PhotoAttachment? photoAttachment})'));
    expect(src, contains(': photoAttachment = photoAttachment ?? PhotoAttachment();'));
  });

  test('⑹ 照片服务红线：三域目录表 + 只读引用 + 缺文件跳过', () {
    final src = codeOnly('lib/data/photo_attachment.dart');
    expect(src, contains("static const String key = 'photos';"));
    expect(src, contains("'wardrobe': 'wardrobe_photos'"));
    expect(src, contains("'bedding': 'bedding_photos'"));
    expect(src, contains("'dining': 'dining_photos'"));
    expect(src, contains("if (!file.existsSync()) continue;"),
        reason: '缺文件跳过不炸备份');
    expect(src, contains("final name = _safeName(photo);"),
        reason: '只取 basename 防路径穿越');
    expect(src, contains("if (photos is! Map) return 0;"),
        reason: '旧备份无 photos 键静默跳过');
  });

  test('⑺ 生产网关默认构造带照片附件（纯构造不碰 path_provider）', () {
    // 构造本身不该抛（path_provider 只在 attach/restore 懒触发）。
    final gateway = SystemBackupGateway();
    expect(gateway.photoAttachment, isNotNull);
  });

  test('⑻ 内档轮转也带照片：内档恢复不再丢图（行为级）', () async {
    // 独立 import 延迟加载避免顶层循环依赖噪声。
    final dir = _tmpDir('archive');
    final photoDir = Directory('${dir.path}${Platform.pathSeparator}wardrobe_photos');
    await photoDir.create(recursive: true);
    final bytes = <int>[8, 7, 6, 5];
    await File('${photoDir.path}${Platform.pathSeparator}w.jpg')
        .writeAsBytes(bytes);
    final backupDir = Directory('${dir.path}${Platform.pathSeparator}backups');
    await backupDir.create(recursive: true);
    final archiver = BackupArchiver(
      directoryResolver: () async => backupDir,
      photoAttachment:
          PhotoAttachment(docsPathProvider: () async => dir.path),
    );
    final json = jsonEncode(<String, Object?>{
      'app': 'home_inventory',
      'kind': 'full_system',
      'domains': <String, Object?>{
        'wardrobe': <String, Object?>{
          'wardrobe_items': <Map<String, Object?>>[
            <String, Object?>{'photo_path': 'w.jpg'},
          ],
        },
      },
    });
    await archiver.archiveAndRotate(json);
    final written = backupDir.listSync().whereType<File>().single;
    final archived = jsonDecode(await written.readAsString()) as Map<String, Object?>;
    expect(archived[PhotoAttachment.key], isNotNull,
        reason: '内档 json 必须含照片附件');
    await File('${photoDir.path}${Platform.pathSeparator}w.jpg').delete();
    await PhotoAttachment(docsPathProvider: () async => dir.path)
        .restore(archived);
    expect(
        await File('${photoDir.path}${Platform.pathSeparator}w.jpg')
            .readAsBytes(),
        bytes);
    dir.deleteSync(recursive: true);
  });

  test('⑼ 内档接线源码锁：archiver 内嵌 + 组合根注入', () {
    final src = codeOnly('lib/domain/backup_archiver.dart');
    expect(src, contains('await attachment.attach(decoded)'));
    expect(src, contains('writeAsStringSync(payload, flush: true)'));
    final ui = codeOnly('lib/ui/data_management_page.dart');
    expect(ui, contains('archiver: BackupArchiver('));
    expect(ui, contains('photoAttachment: PhotoAttachment()'));
  });
}
