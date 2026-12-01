// ignore_for_file: deprecated_member_use
// V4.4.9（+48）四库区备份双通道专项测试。
//
// PM 真机反馈（2026-11-30）：数据管理签里知识区/衣橱区/床品区/餐饮区的
// 「备份」按钮只能分享、不能导出到手机——生活/工作区是「点击=保存到手机
// （SAF）+ 长按=分享」双通道，四区却只接了分享一条路。
//
// 修复：四区备份按钮对齐生活/工作区同款双通道——
//   点击备份 = saveBytesToDevice（SAF 保存对话框，文件名「小本本-区名-时间戳.json」）；
//   长按备份 = 原分享链路一字不改（writeBackupFile + shareFile）。
//
// 测试形态：源码级锁（codeOnly 剥行注释查接线，V4.1.5「方法存在≠接线存在」
// 教训——锁 onPressed/onLongPress 的实际指向）；分享通道的行为验证由 v60
// 知识备份长按用例盖（本版已改长按触发）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String codeOnly(String path) => File(path)
      .readAsStringSync()
      .split('\n')
      .map((l) => l.trim())
      .where((l) => !l.startsWith('//'))
      .join('\n');

  final src = codeOnly('lib/ui/data_management_page.dart');

  test('⑴ 保存通道：_saveModuleBackup 通用实现 + saveBytesToDevice 落地', () {
    // 通用保存实现：导出 → 编码 → SAF 保存对话框（点击备份按钮的落点）。
    expect(src, contains('Future<void> _saveModuleBackup('));
    expect(src, contains('await _gateway.saveBytesToDevice(fileName, bytes)'));
    // 文件名带区名分得清是哪本账（与 BackupActions._backupFileName 同款口径）。
    expect(src, contains("String _moduleBackupFileName(String label"));
    expect(src, contains("'小本本-\$label-'"));
    // 用户取消（SAF 自带取消）静默；失败明确提示并指路长按分享。
    expect(src, contains('return; // 用户取消：静默。'));
    expect(src, contains("'无法保存，请改用分享（长按备份按钮）'"));
    // 成功提示带大小提示（与分区导出同款）。
    expect(src, contains("'已保存：\$fileName · "));
  });

  test('⑵ 四区保存方法齐全：知识/衣橱/床品/餐饮各一，未注入即返回', () {
    for (final region in <String>['Knowledge', 'Wardrobe', 'Bedding', 'Dining']) {
      expect(src, contains('Future<void> _save${region}Backup() async {'),
          reason: '$region 区保存方法必须存在');
      expect(src, contains('if (store == null) return;'),
          reason: '$region 区未注入库实例时不触发保存');
    }
    expect(src, contains("await _saveModuleBackup('知识', store.exportBackup);"));
    expect(src, contains("await _saveModuleBackup('衣橱', store.exportBackup);"));
    expect(src, contains("await _saveModuleBackup('床品', store.exportBackup);"));
    expect(src, contains("await _saveModuleBackup('餐饮', store.exportBackup);"));
  });

  test('⑶ 四区接线齐全：onPressed=保存、onLongPress=分享（双通道不丢一头）', () {
    // 「方法存在≠接线存在」：锁四个按钮的实际指向，不是只看方法定义。
    // 缩进/换行不参与比较（源码格式演化不误伤），压平空白后再比。
    final flat = src.replaceAll(RegExp(r'\s+'), '');
    for (final region in <String>['knowledge', 'wardrobe', 'bedding', 'dining']) {
      final cap =
          '${region[0].toUpperCase()}${region.substring(1)}';
      expect(flat,
          contains('onPressed:(widget.${region}Store!=null&&!_busy)'
              '?_save${cap}Backup'),
          reason: '$region 备份按钮点击必须接保存通道');
      expect(flat,
          contains('onLongPress:(widget.${region}Store!=null&&!_busy)'
              '?_share${cap}Backup'),
          reason: '$region 备份按钮长按必须接分享通道');
    }
  });

  test('⑷ 五区提示文案：双通道用法说清（点击=保存 / 长按=分享）×5', () {
    expect('点击备份=保存到手机 · 长按=分享给好友'.allMatches(src).length, 5,
        reason: 'V4.5.4 +53 起：知识/衣橱/床品/餐饮/图书馆五区各一条提示');
  });

  test('⑸ 衣橱搭配表单：选物品行带照片缩略图（PM 反馈「只显示名称没有图片」）', () {
    final wsrc = codeOnly('lib/ui/wardrobe_page.dart');
    // 共用缩略图渲染器存在（照片/占位两态）。
    expect(wsrc, contains('Widget _thumb(Map<String, Object?> it, {double size = 44})'));
    expect(wsrc, contains("Key('wardrobe_photo_img_\${it['id']}')"));
    // 搭配表单 CheckboxListTile 接上缩略图（secondary+trailing=图左框右），
    // 不再纯文字。
    expect(wsrc, contains('secondary: _thumb(it),'),
        reason: '新建搭配的选物品列表必须带照片缩略图');
    expect(wsrc, contains('controlAffinity: ListTileControlAffinity.trailing'));
    // 搭配卡/推荐卡既有渲染统一走 _thumb（单一渲染口径，+43 口径不丢）。
    expect(wsrc, contains('_thumb(piece, size: size),'),
        reason: '_pieceRow 内部改走 _thumb，推荐/搭配照片渲染口径不变');
  });
}
