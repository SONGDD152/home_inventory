// V4.5.1（+50）推荐穿搭返工专项测试：PM 拍板「最起码做到上装+下装+鞋子/
// 套装+鞋子，其他的根据天气情况和场所可以搭配」。
//
// 锁三件事：
//  ① 行为级：必选三件套 / 套装替补 / 配件有则配 / 缺项不出套；
//  ② 口径级：原始细类分槽（不归一成 clothes）——+43 起丢上下装的根因；
//  ③ UI 级：规则说明 + 空状态文案 + 推荐入口不改（用户点得到）。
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
  group('V72-+50 推荐三件套口径（行为级）', () {
    Map<String, Object?> it(int id, String cat, {int? used}) =>
        <String, Object?>{
          'id': id,
          'name': '件$id',
          'category': cat,
          'season': 'all',
          'occasion': 'daily',
          'status': 'clean',
          'last_used_at': used,
          'created_at': id,
        };

    Map<String, Object?> catOf(Map<String, Object?> p) =>
        <String, Object?>{'category': p['category']};

    test('① 必选三件套：上装+下装+鞋出一套，顺序为主体在前鞋在后', () {
      final sets = WardrobeRecommender.recommend(<Map<String, Object?>>[
        it(1, 'top'), it(2, 'bottom'), it(3, 'shoes'),
      ]);
      expect(sets.length, 1);
      expect(sets.single.map(catOf).toList(), <Map<String, Object?>>[
        <String, Object?>{'category': 'top'},
        <String, Object?>{'category': 'bottom'},
        <String, Object?>{'category': 'shoes'},
      ]);
    });

    test('② 套装/连衣裙顶替上下装：单件+鞋也算一套', () {
      for (final c in <String>['dress', 'suit']) {
        final sets = WardrobeRecommender.recommend(<Map<String, Object?>>[
          it(1, c), it(2, 'shoes'),
        ]);
        expect(sets.length, 1, reason: '$c 顶替主体 + 鞋');
        expect(sets.single.first['category'], c);
        expect(sets.single.last['category'], 'shoes');
      }
    });

    test('③ 配件有则配：帽子/包/配饰/外套轮换，缺的不硬凑', () {
      final sets = WardrobeRecommender.recommend(<Map<String, Object?>>[
        it(1, 'top'), it(2, 'bottom'), it(3, 'shoes'),
        it(4, 'hat'), it(5, 'bag'), it(6, 'accessory'), it(7, 'outer'),
      ]);
      expect(sets.length, 1);
      final cats = sets.single.map((p) => p['category']).toList();
      for (final c in <String>['top', 'bottom', 'shoes', 'hat', 'bag', 'accessory', 'outer']) {
        expect(cats, contains(c));
      }
    });

    test('④ 主体不齐才不出套；缺鞋照常出套并提示缺项', () {
      // PM 补充口径：有上衣+下衣就推荐出来，鞋子提示缺项（不砍套）。
      final noShoes = WardrobeRecommender.recommend(
          <Map<String, Object?>>[it(1, 'top'), it(2, 'bottom')]);
      expect(noShoes.length, 1);
      expect(noShoes.single.map((p) => p['category']).toList(),
          <String>['top', 'bottom']);
      // +51 口径：缺项汇总四项（不再只报鞋）。
      expect(WardrobeRecommender.missingHint(noShoes.single),
          '缺上装内衣、缺下装内衣、缺鞋子、缺袜子');
      expect(WardrobeRecommender.missingHint(<Map<String, Object?>>[
        ...noShoes.single, it(3, 'shoes'), it(4, 'top_underwear'),
        it(5, 'bottom_underwear'), it(6, 'socks'),
      ]), isNull);
      // 套装缺项同理。
      final suitNoShoes = WardrobeRecommender.recommend(
          <Map<String, Object?>>[it(7, 'suit')]);
      expect(suitNoShoes.length, 1);
      expect(WardrobeRecommender.missingHint(suitNoShoes.single),
          '缺上装内衣、缺下装内衣、缺鞋子、缺袜子');
      // 主体不齐（只有上装 / 只有下装 / 只有普通衣服 / 只有鞋）→ 无可匹配。
      expect(WardrobeRecommender.recommend(
          <Map<String, Object?>>[it(5, 'top'), it(6, 'shoes')]), isEmpty);
      expect(WardrobeRecommender.recommend(
          <Map<String, Object?>>[it(7, 'bottom'), it(8, 'shoes')]), isEmpty);
      expect(WardrobeRecommender.recommend(<Map<String, Object?>>[
        it(9, 'clothes'), it(10, 'shoes'),
      ]), isEmpty);
      expect(WardrobeRecommender.recommend(
          <Map<String, Object?>>[it(11, 'shoes'), it(12, 'hat')]), isEmpty);
    });

    test('⑤ 多套轮换：2 上装 × 2 下装 + 鞋 → 2 套不重样', () {
      final sets = WardrobeRecommender.recommend(<Map<String, Object?>>[
        it(1, 'top'), it(2, 'top'), it(3, 'bottom'), it(4, 'bottom'),
        it(5, 'shoes'),
      ]);
      expect(sets.length, 2);
      final firstPairs = sets
          .map((s) => s.take(2).map((p) => p['id']).join('+'))
          .toSet();
      expect(firstPairs.length, 2, reason: '两套主体不重样');
      for (final s in sets) {
        expect(s.length, 3);
        expect(s.last['category'], 'shoes');
      }
    });

    test('⑥ 久未穿排前：last_used 早的上装先出套（确定性）', () {
      final sets = WardrobeRecommender.recommend(<Map<String, Object?>>[
        it(1, 'top', used: 500),
        it(2, 'top', used: 10),
        it(3, 'bottom'),
        it(4, 'shoes'),
      ], maxSets: 2);
      expect(sets.length, 2);
      expect(sets[0].first['id'], 2);
      expect(sets[1].first['id'], 1);
    });

    test('⑦ 鞋轮换：多双鞋按套序取模，不会全塞同一双', () {
      final sets = WardrobeRecommender.recommend(<Map<String, Object?>>[
        it(1, 'top'), it(2, 'top'), it(3, 'bottom'), it(4, 'bottom'),
        it(5, 'shoes'), it(6, 'shoes'),
      ]);
      expect(sets.length, 2);
      expect(sets[0].last['id'], 5);
      expect(sets[1].last['id'], 6);
    });

    test('⑧ maxSets 上限：再多衣服也只出指定套数', () {
      final sets = WardrobeRecommender.recommend(<Map<String, Object?>>[
        for (var i = 1; i <= 5; i++) it(i, 'top'),
        for (var i = 11; i <= 15; i++) it(i, 'bottom'),
        it(100, 'shoes'),
      ], maxSets: 2);
      expect(sets.length, 2);
    });
  });

  group('V72-+50 口径源码锁', () {
    test('⑨ 推荐器用原始细类分槽，不再归一成 clothes', () {
      final src = _readCode('lib/domain/wardrobe_catalog.dart');
      expect(src.contains("const top = 'top'"), isTrue);
      expect(src.contains("const bottom = 'bottom'"), isTrue);
      expect(src.contains("const dress = 'dress'"), isTrue);
      expect(src.contains("const suit = 'suit'"), isTrue);
      // of() 直接读原始 category（normalizeCategory 只在展示/统计用）。
      expect(src.contains("(i['category'] as String? ?? '') == rawCat"), isTrue);
      // 鞋子有则配（缺不拦）+ 主体成对 + 缺项提示同源。
      expect(src.contains('if (shoes.isNotEmpty) set.add(shoes[n % shoes.length])'),
          isTrue);
      expect(src.contains('tops.isNotEmpty && bottoms.isNotEmpty'), isTrue);
      expect(src.contains("static String? missingHint("), isTrue);
      // +51 口径：缺项汇总四项（上装内衣/下装内衣/鞋/袜）。
      expect(src.contains("'缺上装内衣'"), isTrue);
      expect(src.contains("'缺下装内衣'"), isTrue);
      expect(src.contains("'缺鞋子'"), isTrue);
      expect(src.contains("'缺袜子'"), isTrue);
    });

    test('⑩ UI 规则可解释 + 缺项提示 + 空状态「没有可匹配」（点得到）', () {
      final src = _readCode('lib/ui/wardrobe_page.dart');
      expect(src.contains("Key('wardrobe_rec_rule_hint')"), isTrue);
      expect(src.contains('缺哪件提示哪件'), isTrue);
      expect(src.contains("Key('wardrobe_rec_empty')"), isTrue);
      expect(src.contains('没有可匹配的穿搭'), isTrue);
      expect(src.contains('没分上/下装的衣服不算主体'), isTrue);
      // 缺项提示接了 missingHint（不是写死文案，两处同源）。
      expect(src.contains('WardrobeRecommender.missingHint(set)'), isTrue);
      expect(src.contains("Key('wardrobe_rec_missing_hint')"), isTrue);
      // 推荐入口未丢（+43 教训：改卡片防交互丢失）。
      expect(src.contains("Key('wardrobe_recommend_button')"), isTrue);
      expect(src.contains('onPressed: _recommend'), isTrue);
      expect(src.contains('onPressed: () => _wearOutfit(-1, set)'), isTrue);
    });
  });
}
