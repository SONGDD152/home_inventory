// V4.5.5（+54）图书馆体验重构专项测试（承接衣橱/仓储同构口径）。
//
// PM 二次回执验收重点：
// ① 列表撤两列网格改单列纵向卡片（左封面 1:1.4 圆角 + 右书名两行/作者单行/
//    状态胶囊绿橙灰 + 轻箭头，整卡进详情）；
// ② 详情取消居中 modal 改全屏 push 页（返回+书名+更多、大封面可点放大、
//    状态按钮横排不折行、遍数、关联条目可跳知识库、底部返回/记笔记/更新进度）；
// ③ 拍照/相册沿用 image_picker 存本地；搜索/语音精确命中书名作者直达详情；
// ④ 数据层零改动（library.db v1 三表/快照/遍数/备份全沿用），版号 +54。
//
// 全部源码级锁（剥行注释），不碰真库与 path_provider，零回归风险。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 剥行注释的源码级锁（与 v76 同源）。
String codeOnly(String path) => File(path)
    .readAsLinesSync()
    .where((l) => !l.trimLeft().startsWith('//'))
    .join('\n');

void main() {
  late String lib;
  late String knowledge;
  late String data;

  setUpAll(() {
    lib = codeOnly('lib/ui/library_page.dart');
    knowledge = codeOnly('lib/ui/knowledge_page.dart');
    data = codeOnly('lib/data/library_database.dart');
  });

  group('V80-+54 图书馆：列表单列卡片', () {
    test('① 单列 ListView 取代两列 GridView（key 复用但语义单列）', () {
      expect(lib, contains('ListView.builder('));
      expect(lib, contains("Key('library_grid')")); // 旧 key 保留兼容。
      // 不得再有 gridDelegate / crossAxisCount 两列网格口径。
      expect(lib, isNot(contains('crossAxisCount')));
      expect(lib, isNot(contains('SliverGridDelegate')));
    });

    test('② 卡片左图右文：封面 80×112 (1:1.4) 圆角 BoxFit.cover', () {
      expect(lib, contains('_coverThumb(b[\'cover_path\'] as String?, size: 80)'));
      expect(lib, contains('height: 112')); // 与封面同高对齐。
      expect(lib, contains('BoxFit.cover')); // 不拉伸不变形。
      expect(lib, contains('BorderRadius.circular(8)')); // 圆角。
      expect(lib, contains('const SizedBox(width: 12)'));
    });

    test('③ 书名两行省略加粗 + 作者单行灰 + 状态胶囊 + 轻箭头', () {
      expect(lib, contains('maxLines: 2'));
      expect(lib, contains('FontWeight.bold'));
      expect(lib, contains('maxLines: 1'));
      expect(lib, contains('Icons.chevron_right'));
      expect(lib, contains("Key('library_book_open_\$id')")); // 整卡可点。
    });

    test('④ 状态胶囊绿橙灰四色映射（想读橙/在读绿/读完青/弃读灰）', () {
      expect(lib, contains('static Color statusColor(String status)'));
      expect(lib, contains('Colors.orange'));
      expect(lib, contains('Colors.green'));
      expect(lib, contains('Colors.teal'));
      expect(lib, contains('Colors.grey'));
      expect(lib, contains('color.withAlpha(28)')); // 胶囊浅底。
    });

    test('⑤ 米白底绿点缀 + 顶部搜索/筛选 + 右下角 + 保留', () {
      expect(lib, contains('Color(0xFFFBF9F1)'));
      expect(lib, contains("Key('library_search')"));
      expect(lib, contains("Key('library_filters')"));
      expect(lib, contains("Key('library_add')"));
      expect(lib, contains('FloatingActionButton'));
    });
  });

  group('V80-+54 图书馆：详情全屏页', () {
    test('⑥ 取消 showDialog 改 Navigator.push 全屏（背景不漏列表）', () {
      expect(lib, contains('Navigator.of(context).push(MaterialPageRoute<void>('));
      // 详情不再走 showDialog 弹窗（知识条目选择器仍可用 dialog）。
      expect(lib, isNot(contains('showDialog<void>(\n      context: context,\n      builder: (context) => _BookDetailDialog')));
      expect(lib, contains('class _BookDetailPage extends StatefulWidget'));
      expect(lib, contains('backgroundColor: const Color(0xFFFBF9F1)'));
    });

    test('⑦ 顶栏返回 + 书名 + 更多菜单（编辑/删除）', () {
      expect(lib, contains("Key('library_detail_back')"));
      expect(lib, contains('Icons.arrow_back'));
      expect(lib, contains("Key('library_detail_more')"));
      expect(lib, contains("PopupMenuItem<String>(value: 'edit'"));
      expect(lib, contains("PopupMenuItem<String>(value: 'delete'"));
    });

    test('⑧ 大封面居中可点放大（占屏宽约 160，zoom 260）', () {
      expect(lib, contains("Key('library_cover_zoom')"));
      expect(lib, contains('size: 160'));
      expect(lib, contains('size: 260, square: true'));
      expect(lib, contains('void _zoomCover(String? relative)'));
    });

    test('⑨ 状态按钮横排不折行（Row + Expanded × 四档）', () {
      expect(lib, contains('Widget _statusButton(String status'));
      // 四档按钮在 Row 里 Expanded 等分，杜绝 Wrap 折行。
      expect(lib, contains('for (final s in LibraryCatalog.statuses)'));
      expect(lib, contains('Expanded(\n                          child: Padding('));
      expect(lib, isNot(contains("Wrap(\n                      spacing: 6,\n                      children: <Widget>[\n                        for (final s in LibraryCatalog.statuses)")));
      expect(lib, contains("Key('library_detail_status_\$status')"));
    });

    test('⑩ 遍数记录 + 底部返回/记笔记/更新进度', () {
      expect(lib, contains("Key('library_next_round')"));
      expect(lib, contains("Key('library_detail_bottom_back')"));
      expect(lib, contains("Key('library_note')"));
      expect(lib, contains("Key('library_progress')"));
      expect(lib, contains('bottomNavigationBar: SafeArea('));
    });

    test('⑪ 关联条目点标题跳知识库（回调注入 + 切页签）', () {
      expect(lib, contains('final ValueChanged<int>? onOpenEntry'));
      expect(lib, contains('Future<void> _openKnowledgeEntry(int nodeId)'));
      expect(lib, contains("Key('library_entry_open_\${ref['id']}')"));
      expect(lib, contains('widget.onOpenEntry?.call(nodeId)'));
      // 知识页注入：切知识系统页签（index 1）+ 打开条目详情。
      expect(knowledge, contains('onOpenEntry: (nodeId) {'));
      expect(knowledge, contains('_tabController.animateTo(1)'));
      expect(knowledge, contains('_openEntryDetail(nodeId)'));
    });
  });

  group('V80-+54 图书馆：拍照/直达/兼容', () {
    test('⑫ 拍照+相册二选一，沿用 image_picker 存本地', () {
      expect(lib, contains('ImageSource.camera'));
      expect(lib, contains('ImageSource.gallery'));
      expect(lib, contains("Key('library_cover_camera')"));
      expect(lib, contains("Key('library_cover_gallery')"));
      expect(lib, contains("Platform.pathSeparator}library_covers"));
      expect(lib, contains("final name = 'l_\${DateTime.now().millisecondsSinceEpoch}.jpg'"));
    });

    test('⑬ 搜索/语音精确命中书名作者 → 回车直达全屏详情', () {
      expect(lib, contains('Future<void> _openExactMatch(String value)'));
      expect(lib, contains('onSubmitted: _openExactMatch'));
      expect(lib, contains("(b['title'] as String?) == q || (b['author'] as String?) == q"));
      expect(lib, contains('exact.length == 1 && mounted'));
      expect(lib, contains('await _openBook(exact.first[\'id\'] as int)'));
    });

    test('⑭ 数据层零改动：library.db v1 三表/快照/遍数/备份全沿用', () {
      expect(data, contains('static const int version = 1'));
      expect(data, contains("static const String fileName = 'library.db'"));
      expect(data, contains('static const String tableBooks'));
      expect(data, contains('static const String tableReadings'));
      expect(data, contains('static const String tableEntries'));
      expect(data, contains('db.update(tableEntries'));
      expect(data, contains('planStatusChange'));
      expect(data, contains('exportBackup'));
      expect(data, contains('restoreBackup'));
    });

    test('⑮ 版号锁 +54（V4.5.5 图书馆体验重构版）', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 4.5.5+54'));
      expect(pubspec, isNot(contains('version: 4.5.4+53')));
    });
  });
}
