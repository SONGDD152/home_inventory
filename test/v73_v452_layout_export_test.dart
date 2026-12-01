// V4.5.2（+51）三处真机返工专项锁：
//  ① 日报导出点按钮弹日历选日期（不改页面查看日期，取消不导出）；
//  ② 数据概况长值文本放 Expanded 折行（真机：季节分布被右缘截断）；
//  ③ 衣橱物品页筛选默认折叠 + 缩略图放大（真机：列表可视区太小）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:home_inventory/domain/wardrobe_catalog.dart';

/// 剥行注释读源码（源码级锁查实现、不被注释里的字面量骗）。
String _readCode(String path) => File(path)
    .readAsStringSync()
    .split('\n')
    .where((l) => !l.trimLeft().startsWith('//'))
    .join('\n');

void main() {
  group('V73-+51 ① 日报导出弹日期', () {
    test('导出 md/docx 前先选日期，用选中日期生成字节与文件名', () {
      final src = _readCode('lib/ui/daily_report_page.dart');
      // 独立的导出日期选择口（与查看日期 _pickDate 分开）。
      expect(src.contains('Future<DateTime?> _pickExportDate()'), isTrue);
      expect(src.contains('final exportDate = await _pickExportDate();'), isTrue);
      // 取消 = 不导出；选中日期参与字节与文件名，不碰页面 _date。
      expect(src.contains('if (exportDate == null || !mounted) return;'), isTrue);
      // +51 周期版：导出带 period 参数，文件名走 _fileName（日报格式不变）。
      expect(src.contains('widget.service.buildMarkdown(exportDate,\n          period: _period)'), isTrue);
      expect(src.contains('widget.service.buildDocx(exportDate,\n          period: _period)'), isTrue);
      expect(src.contains("final name = _fileName(exportDate, 'md');"), isTrue);
      expect(src.contains("final name = _fileName(exportDate, 'docx');"), isTrue);
    });
  });

  group('V73-+51 ② 数据概况长文本不溢出', () {
    test('_row 值放 Expanded + 右对齐折行，key 与标签保留', () {
      final src = _readCode('lib/ui/data_overview_page.dart');
      expect(src.contains('crossAxisAlignment: CrossAxisAlignment.start,'), isTrue);
      expect(src.contains('Expanded(\n            child: Text(value,'), isTrue);
      expect(src.contains('textAlign: TextAlign.right,'), isTrue);
      expect(src.contains("Key('data_overview_\${label.replaceAll(' ', '_')}')"),
          isTrue);
    });
  });

  group('V73-+51 ③ 衣橱物品页筛选折叠 + 大图', () {
    test('折叠头默认收起，开关四处 key 保留，缩略图放大', () {
      final src = _readCode('lib/ui/wardrobe_page.dart');
      expect(src.contains('bool _filtersExpanded = false;'), isTrue);
      expect(src.contains("Key('wardrobe_filter_toggle')"), isTrue);
      expect(src.contains("Key('wardrobe_filter_summary')"), isTrue);
      expect(src.contains('if (_filtersExpanded) ...<Widget>['), isTrue);
      // 四行 chips 与换季卡收进展开区，一个不删。
      for (final key in <String>[
        'wardrobe_season_card',
        'wardrobe_filter_group',
        'wardrobe_filter_season',
        'wardrobe_filter_occasion',
        'wardrobe_filter_status',
      ]) {
        expect(src.contains("Key('$key')"), isTrue, reason: '$key 仍在展开区');
      }
      // 缩略图 72（原 48），无照片占位图标同步放大。
      expect(src.contains('width: 72, height: 72, fit: BoxFit.cover'), isTrue);
      expect(src.contains('const Icon(Icons.checkroom, size: 40,'), isTrue);
      // 旧交互不丢（+43 教训）。
      expect(src.contains('onLongPress: () => _confirmDeleteItem(it)'), isTrue);
      expect(src.contains('onTap: () => _showItemDetail(it)'), isTrue);
    });
  });

  group('V73-+51 全系统筛查两处同类隐患', () {
    test('④ 床品页筛选也默认折叠，key 与 chips 保留', () {
      final src = _readCode('lib/ui/bedding_page.dart');
      expect(src.contains('bool _filtersExpanded = false;'), isTrue);
      expect(src.contains("Key('bedding_filter_toggle')"), isTrue);
      expect(src.contains("Key('bedding_filter_summary')"), isTrue);
      expect(src.contains('if (_filtersExpanded) ...<Widget>['), isTrue);
      for (final key in <String>[
        'bedding_season_card',
        'bedding_season_selector',
        'bedding_filter_category',
        'bedding_filter_status',
      ]) {
        expect(src.contains("Key('$key')"), isTrue, reason: '$key 仍在展开区');
      }
      // 摘要行用 Expanded + ellipsis（不自身溢出）。
      expect(src.contains('overflow: TextOverflow.ellipsis,'), isTrue);
    });

    test('⑤ 餐饮餐次卡标题长菜名放 Expanded + 省略', () {
      final src = _readCode('lib/ui/dining_pages.dart');
      // 餐次卡标题（meal_type · recipe_name）那处有 Expanded + maxLines 1。
      expect(src.contains("Text('\${m['meal_type']} · \${m['recipe_name']}'"),
          isTrue);
      expect(src.contains('maxLines: 1,\n                  overflow: TextOverflow.ellipsis,'),
          isTrue);
    });
  });

  group('V73-+51 位置联动与两级管理', () {
    test('⑥ 表单一级/二级下拉：二级只列所选一级下的，换一级清空二级', () {
      final src = _readCode('lib/ui/wardrobe_page.dart');
      expect(src.contains("Key('wardrobe_location_top')"), isTrue);
      expect(src.contains("Key('wardrobe_location_sub')"), isTrue);
      // 二级 items 按 parent_id == topLocationId 过滤，且一级为空不列。
      expect(
          src.contains('topLocationId != null &&\n                        (x[\'parent_id\'] as num?)?.toInt() == topLocationId'),
          isTrue);
      // 换父清子（防止残留子 id 挂到别的一级下）。
      expect(src.contains('subLocationId = null;\n                    locationId = v;'),
          isTrue);
      // 表单不再有「新建位置」入口。
      expect(src.contains("Key('wardrobe_location_add')"), isFalse);
    });

    test('⑦ 位置页签一级列表 + 点一级进二级管理；加位置固定层级', () {
      final src = _readCode('lib/ui/wardrobe_page.dart');
      expect(src.contains("Key('wardrobe_sub_location_add')"), isTrue);
      expect(src.contains("Key('wardrobe_sub_edit_\${sub['id']}')"), isTrue);
      expect(src.contains("Key('wardrobe_sub_del_\${sub['id']}')"), isTrue);
      expect(src.contains("Key('wardrobe_location_tab_add')"), isTrue);
      // 加一级 parent=null、加二级 parent=topId；弹窗只填名称不挑上级。
      expect(src.contains('_showLocationForm(null, parentId: null)'), isTrue);
      expect(src.contains('_showLocationForm(null, parentId: topId)'), isTrue);
      expect(src.contains("labelText: '挂在哪层（可选，柜→层→格）'"), isFalse);
      // 旧 key 仍保留（v70 回归锁）。
      expect(src.contains("'wardrobe_location_edit_\${l['id']}'"), isTrue);
      expect(src.contains("'wardrobe_location_del_\${l['id']}'"), isTrue);
    });
  });

  group('V73-+51 ⑧ 衣服新增内搭两件 + 推荐按需可选', () {
    test('品类目录含上装内搭/下装内搭（衣服子类，归一到 clothes）', () {
      final src = _readCode('lib/domain/wardrobe_catalog.dart');
      for (final c in <String>['top_inner', 'bottom_inner']) {
        expect(WardrobeCatalog.clothesSubCategories, contains(c));
        expect(WardrobeCatalog.isClothesSub(c), isTrue);
        expect(WardrobeCatalog.normalizeCategory(c), 'clothes');
      }
      expect(WardrobeCatalog.displayLabel('top_inner'), '衣服·上装内搭');
      expect(WardrobeCatalog.displayLabel('bottom_inner'), '衣服·下装内搭');
      expect(src.contains("const topInner = 'top_inner'"), isTrue);
      expect(src.contains("const bottomInner = 'bottom_inner'"), isTrue);
    });

    test('推荐六件套：上装内衣/下装内衣/鞋/袜有则配，缺项汇总提示', () {
      Map<String, Object?> it(int id, String cat) => <String, Object?>{
        'id': id, 'name': '件$id', 'category': cat, 'season': 'all',
        'occasion': 'daily', 'status': 'clean', 'last_used_at': null,
        'created_at': id,
      };
      final sets = WardrobeRecommender.recommend(<Map<String, Object?>>[
        it(1, 'top'), it(2, 'bottom'), it(3, 'top_underwear'),
        it(4, 'bottom_underwear'), it(5, 'shoes'), it(6, 'socks'),
      ]);
      expect(sets.length, 1);
      final cats = sets.single.map((p) => p['category']).toList();
      for (final c in <String>[
        'top', 'bottom', 'top_underwear', 'bottom_underwear', 'shoes', 'socks',
      ]) {
        expect(cats, contains(c), reason: '六件套缺 $c');
      }
      // 缺鞋+缺袜 → 汇总提示两项。
      final partial = WardrobeRecommender.recommend(<Map<String, Object?>>[
        it(1, 'top'), it(2, 'bottom'),
      ]);
      expect(WardrobeRecommender.missingHint(partial.single),
          '缺上装内衣、缺下装内衣、缺鞋子、缺袜子');
    });

    test('内搭/配饰默认不推，勾选才纳入（需要才推、不需要就不推）', () {
      Map<String, Object?> it(int id, String cat) => <String, Object?>{
        'id': id, 'name': '件$id', 'category': cat, 'season': 'all',
        'occasion': 'daily', 'status': 'clean', 'last_used_at': null,
        'created_at': id,
      };
      final pool = <Map<String, Object?>>[
        it(1, 'top'), it(2, 'bottom'), it(3, 'shoes'),
        it(4, 'top_inner'), it(5, 'bottom_inner'), it(6, 'hat'),
      ];
      // UI 默认不勾（显式传 false）：只有主体+鞋，没有内搭/配饰。
      // 注意数据层 includeAccessories 默认 true 仅为兼容 +50 旧测试口径；
      // UI 永远显式传勾选值，故这里也显式传 false 模拟真实调用。
      final plain = WardrobeRecommender.recommend(pool,
          includeInner: false, includeAccessories: false).single;
      expect(plain.any((p) => p['category'] == 'top_inner'), isFalse);
      expect(plain.any((p) => p['category'] == 'bottom_inner'), isFalse);
      expect(plain.any((p) => p['category'] == 'hat'), isFalse);
      // 勾内搭：内搭两件进套，配饰仍不进。
      final withInner = WardrobeRecommender.recommend(pool,
          includeInner: true, includeAccessories: false).single;
      expect(withInner.any((p) => p['category'] == 'top_inner'), isTrue);
      expect(withInner.any((p) => p['category'] == 'bottom_inner'), isTrue);
      expect(withInner.any((p) => p['category'] == 'hat'), isFalse);
      // 勾配饰：帽子进套。
      final withAcc = WardrobeRecommender.recommend(pool,
          includeInner: false, includeAccessories: true).single;
      expect(withAcc.any((p) => p['category'] == 'hat'), isTrue);
      expect(withAcc.any((p) => p['category'] == 'top_inner'), isFalse);
    });

    test('UI 勾选 chip 接进 _recommend，默认不勾，规则文案更新', () {
      final src = _readCode('lib/ui/wardrobe_page.dart');
      expect(src.contains('bool _includeInner = false;'), isTrue);
      expect(src.contains('bool _includeAccessories = false;'), isTrue);
      expect(src.contains("Key('wardrobe_rec_include_inner')"), isTrue);
      expect(src.contains("Key('wardrobe_rec_include_accessories')"), isTrue);
      expect(src.contains('onSelected: (v) => setState(() => _includeInner = v)'),
          isTrue);
      expect(
          src.contains(
              'onSelected: (v) => setState(() => _includeAccessories = v)'),
          isTrue);
      expect(src.contains('includeInner: _includeInner,'), isTrue);
      expect(src.contains('includeAccessories: _includeAccessories,'), isTrue);
      // 规则说明含六件套 + 按需勾选口径（用户看得到）。
      expect(src.contains('缺哪件提示哪件'), isTrue);
      expect(src.contains('内搭/配饰按需勾选才纳入'), isTrue);
      // 录入页内搭两件 chip 可见。
      expect(src.contains('WardrobeCatalog.clothesSubCategories'), isTrue);
    });
  });

  group('V73-+51 ⑨ 日报正文拍板格式（中文编号六段式）', () {
    test('md 与 docx 同一套段标题：一~六带冒号、条目无 `- ` 前缀', () {
      final src = _readCode('lib/data/daily_report_service.dart');
      // 六段标题字面（md 与 docx 各出现一次，故 count 至少 2）。
      for (final heading in <String>[
        '一、未完成 · 今日待办未完成：',
        '二、今日进行中：',
        '三、已完成 · 今日完成：',
        '四、明日前瞻 · 明日待办（只读）：',
        '五、仓储动态：',
        '六、账目快照：',
      ]) {
        expect(src.contains(heading), isTrue, reason: '缺段标题 $heading');
      }
      // 旧 Markdown 段标记全清（正文里不应再有 `## ` 段标题）。
      expect(src.contains("buffer.writeln('## "), isFalse);
      expect(src.contains("DocxLine('## "), isFalse);
      // 条目前缀去掉：空状态文案不再带 `- `。
      expect(src.contains("writeln('- 今日没有待办未完成的条目')"), isFalse);
      expect(src.contains("DocxLine('· 今日没有待办未完成的条目')"), isFalse);
      expect(src.contains("writeln('今日没有待办未完成的条目')"), isTrue);
      // 账目快照行不带 `- ` 前缀（截图：生活区：在库 0｜...）。
      expect(src.contains("writeln('\${snapshot.domain.label}：在库"), isTrue);
      // 知识段有则显示，排第七不挤占六段。
      expect(src.contains("buffer.writeln('七、今日学习：')"), isTrue);
      expect(src.contains("DocxLine('七、今日学习：')"), isTrue);
    });

    test('页面日期标签独立渲染，不进正文；导出仍按选中的日期', () {
      final ui = _readCode('lib/ui/daily_report_page.dart');
      expect(ui.contains("Key('report_date_label')"), isTrue);
      // +51 周期版：标签走 periodTitle（日报=日期、周/月/年=区间）。
      expect(ui.contains('DailyReportService.periodTitle(_period, _date)'),
          isTrue);
      // 正文框内容仍来自 buildContent / 已保存正文，导出按 exportDate。
      expect(ui.contains('widget.service.buildContent(_date)'), isTrue);
      expect(ui.contains('widget.service.buildMarkdown(exportDate,\n          period: _period)'), isTrue);
      expect(ui.contains('widget.service.buildDocx(exportDate,\n          period: _period)'), isTrue);
    });
  });

  group('V73-+51 版号锁', () {
    test('pubspec 4.5.4+53（+52 品类白名单修复、+51 布局与日报导出版已上线）', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 4.5.4+53'));
    });
  });
}
