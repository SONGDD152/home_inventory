import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'photo_attachment.dart';

/// 备份文件读写与系统交互的抽象边界。
///
/// UI 层只依赖本接口：导出 = 生成 JSON 文件路径并唤起系统分享；
/// 恢复 = 用户经系统文件选择器挑一个 .json 路径，UI 读出内容。
/// 测试注入假网关，不触碰分享面板与文件系统。
abstract class BackupGateway {
  /// 把备份 JSON 写入可分享的临时文件，返回文件绝对路径。
  Future<String> writeBackupFile(String json);

  /// 唤起系统分享面板（发微信 / 发邮箱等由用户选）。
  Future<void> shareFile(String path);

  /// V3.6.1：唤起系统「保存文件」对话框（Android SAF ACTION_CREATE_DOCUMENT /
  /// iOS UIDocumentPicker），把字节直接写到用户选择的位置（如下载、文档）。
  /// 返回保存后的绝对路径；用户取消返回 null；失败抛异常由调用方提示。
  /// 与 [shareFile] 区别：这条才是真正的「存到手机」，落盘且文件管理器可见。
  Future<String?> saveBytesToDevice(String fileName, Uint8List bytes);

  /// 唤起系统文件选择器，返回用户选中的备份文件路径；取消返回 null。
  Future<String?> pickBackupFile();

  /// 读取备份文件内容（与 [pickBackupFile] 返回的路径配对）。
  Future<String> readBackupFile(String path);
}

/// 生产实现：path_provider + share_plus + file_picker。
///
/// V4.5.0（+49）：三个文件出入口统一经过 [_withPhotos] / [_restorePhotos]——
/// 「方法存在≠接线存在」：所有备份导出/恢复（全系统 + 四区）都走本网关，
/// 照片内嵌一次接线全覆盖；测试注入假网关不碰文件系统。
class SystemBackupGateway implements BackupGateway {
  /// 照片附件服务；null（显式注入关闭）= 不附加照片。
  /// 默认自带实例：PhotoAttachment 构造是纯的（path_provider 只在
  /// attach/restore 时懒触发），生产 5 处 `SystemBackupGateway()` 空构造
  /// 也能覆盖；测试用假网关 `FakeGateway` 不构造本类，不受影响。
  final PhotoAttachment? photoAttachment;

  SystemBackupGateway({PhotoAttachment? photoAttachment})
      : photoAttachment = photoAttachment ?? PhotoAttachment();

  /// 导出：JSON 字符串 → 解析 → 内嵌照片 → 回写字符串。
  /// 解析失败原样返回（让上层照旧处理错误）。
  Future<String> _withPhotos(String json) async {
    final attachment = photoAttachment;
    if (attachment == null) return json;
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map<String, Object?>) return json;
      await attachment.attach(decoded);
      return jsonEncode(decoded);
    } catch (_) {
      return json; // 不因照片附件坏了整份备份导出。
    }
  }

  /// 恢复：读到的 JSON → 先落照片文件 → 返回原 JSON 给 DB 恢复流程。
  /// DB 层不认识顶层的 photos 键，忽略即可（旧备份无该键亦静默）。
  Future<void> _restorePhotos(String json) async {
    final attachment = photoAttachment;
    if (attachment == null) return;
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map<String, Object?>) return;
      await attachment.restore(decoded);
    } catch (_) {
      // 照片还原失败不让整份数据恢复失败（数据行才是主流程）。
    }
  }

  @override
  Future<String> writeBackupFile(String json) async {
    final enriched = await _withPhotos(json);
    final dir = await getTemporaryDirectory();
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final name = 'home_inventory_backup_'
        '${now.year}${two(now.month)}${two(now.day)}_'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}.json';
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    await file.writeAsString(enriched, encoding: utf8);
    return file.path;
  }

  @override
  Future<void> shareFile(String path) async {
    await Share.shareXFiles(<XFile>[XFile(path)]);
  }

  @override
  Future<String?> saveBytesToDevice(String fileName, Uint8List bytes) async {
    // V4.5.0（+49）：保存通道也要内嵌照片——bytes 解回 JSON → 附件 → 重编码。
    // 非 JSON 文件（Excel/Word）原样透传，不让附件逻辑破坏其它导出。
    var payload = bytes;
    if (photoAttachment != null && fileName.toLowerCase().endsWith('.json')) {
      try {
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map<String, Object?>) {
          await photoAttachment!.attach(decoded);
          payload = Uint8List.fromList(utf8.encode(jsonEncode(decoded)));
        }
      } catch (_) {
        payload = bytes; // 非 JSON 或附件失败：原样保存。
      }
    }
    // FilePicker.saveFile 在 Android 走 SAF ACTION_CREATE_DOCUMENT，
    // 在 iOS 走 UIDocumentPicker 导出；bytes 直接写入用户所选位置，
    // 用户取消返回 null，失败（权限/磁盘满/ROM 拒绝）抛异常。
    return FilePicker.platform.saveFile(
      dialogTitle: '保存到手机',
      fileName: fileName,
      bytes: payload,
    );
  }

  @override
  Future<String?> pickBackupFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: <String>['json'],
    );
    return result?.files.single.path;
  }

  @override
  Future<String> readBackupFile(String path) async {
    final json = await File(path).readAsString(encoding: utf8);
    // V4.5.0（+49）：DB 恢复前先把内嵌照片写回手机（旧备份无 photos 键
    // 静默跳过）；照片失败不阻断数据恢复（主流程是数据行）。
    await _restorePhotos(json);
    return json;
  }
}
