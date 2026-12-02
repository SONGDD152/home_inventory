// V4.5.4（+53）启动首屏专项：PM 拍板「打开 apk 的界面要显示概览页」。
//
// 锁三件事：
// ① 多域形态（真机）启动首屏=概览页（顶栏选中、底栏隐藏、概览页在）；
// ② 首屏点生活仍能回仓储页（旧交互不丢）；
// ③ 单域形态（单测/降级，无 hub）顶栏无概览签、body 恒仓储页不受影响。
// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:home_inventory/data/domain.dart';
import 'package:home_inventory/domain/domain_hub.dart';
import 'package:home_inventory/ui/home_page.dart';

import 'fake_domain_repository.dart';

/// 剥行注释的源码级锁（防注释里的字面量蒙混过关）。
String codeOnly(String path) => File(path)
    .readAsLinesSync()
    .where((l) => !l.trimLeft().startsWith('//'))
    .join('\n');

void main() {
  test('① 源码级锁：顶栏初值 overview（多域形态生效，单域恒仓储）', () {
    final src = codeOnly('lib/ui/home_page.dart');
    expect(src, contains('_TopSection _section = _TopSection.overview;'));
    expect(src, contains('if (_multiDomain) {'),
        reason: '概览分支只挂多域形态');
    expect(src, contains('return _storageBody();'),
        reason: '单域兜底仍在');
    expect(src, contains('(!_multiDomain || _section != _TopSection.overview)'),
        reason: '单域仓储侧栏不能被概览态吃掉');
    expect(src, contains('if (_multiDomain && _section == _TopSection.overview)'),
        reason: '单域底栏不能被概览态吃掉');
  });

  testWidgets('② 多域启动首屏=概览页：顶栏在、底栏隐藏、概览内容在', (tester) async {
    final domains = fakeDomains();
    final hub = DomainHub(life: domains.life, work: domains.work);
    await tester.pumpWidget(MaterialApp(
      home: HomePage(repository: domains.life.repository, hub: hub),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('top_section_switch')), findsOneWidget);
    expect(find.byKey(const Key('overview_page')), findsOneWidget,
        reason: '打开 app 第一眼就是概览页');
    expect(find.byKey(const Key('home_bottom_nav')), findsNothing,
        reason: '概览页隐藏底栏是既有 PM 拍板');
    expect(find.text('概览'), findsOneWidget);
    expect(hub.currentDomain, InventoryDomain.life,
        reason: '首屏概览不切当前域，仍是生活库');
  });

  testWidgets('③ 首屏点生活回仓储页：旧交互不丢', (tester) async {
    final domains = fakeDomains();
    final hub = DomainHub(life: domains.life, work: domains.work);
    await tester.pumpWidget(MaterialApp(
      home: HomePage(repository: domains.life.repository, hub: hub),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('生活'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('overview_page')), findsNothing);
    expect(find.byKey(const Key('home_bottom_nav')), findsOneWidget);
    expect(find.byKey(const Key('phrase_field')), findsOneWidget);
  });

  testWidgets('④ 单域形态（无 hub）不受影响：顶栏无概览签、body 恒仓储页',
      (tester) async {
    final domains = fakeDomains();
    await tester.pumpWidget(MaterialApp(
      home: HomePage(repository: domains.life.repository),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('top_section_switch')), findsNothing);
    expect(find.byKey(const Key('phrase_field')), findsOneWidget);
    expect(find.byKey(const Key('home_bottom_nav')), findsOneWidget,
        reason: '单域形态底栏不能被启动首屏改动吃掉');
    expect(find.byKey(const Key('overview_page')), findsNothing);
  });

  test('⑤ 版号锁：4.5.6+55（首屏改动并入未上线版本，不升号）', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('version: 4.5.6+55'));
  });
}
