// ignore_for_file: deprecated_member_use
// Flutter 3.50 将 material.dart 标记为 deprecated，Material 组件本版本仍可用。
import 'package:flutter/material.dart';

import '../data/dining_database.dart';
import 'dining_pages.dart';

/// V4.4.5（+44 餐饮模块）：餐饮容器页（生活区底栏「餐饮」主体）。
///
/// **结构（PM 完整回执第三部分）**：底栏「餐饮」→ 四个子页：
/// 「今日饮食」（默认首页）+「菜谱」+「食材库」+「厨具管理」——
/// 全部挂独立 dining.db（四表），容器只做导航壳，不碰数据。
///
/// V4.4.7（+46 返工，PM 拍板）：**模块自己的 AppBar（☰+标题）与
/// 橙顶侧栏（四签）整体删除**——进模块直接显示今日饮食，子页切换
/// 统一走左上角 ☰ 的全局侧栏四签（+45 已接线：home_page 全局抽屉
/// 渲染四签 tile，点击经 tabSignal 通知本页切子页）。本页不再持有
/// Scaffold/抽屉/自动弹出逻辑。
class DiningHubPage extends StatefulWidget {
  const DiningHubPage({super.key, required this.store, this.tabSignal});

  final DiningDatabase store;

  /// V4.4.6（+45 返工）：全局侧栏 → hub 子页切换信号
  /// （0=今日饮食 1=菜谱 2=食材库 3=厨具管理，与 _DiningTab 枚举序
  /// 一一对应）。ValueNotifier 同值不通知无副作用。
  final ValueNotifier<int>? tabSignal;

  @override
  State<DiningHubPage> createState() => _DiningHubPageState();
}

/// 四个子页签的下标。
enum _DiningTab { today, recipes, ingredients, tools }

class _DiningHubPageState extends State<DiningHubPage> {
  /// 当前子页（默认今日饮食——PM 回执「今日饮食默认首页」）。
  _DiningTab _tab = _DiningTab.today;

  @override
  void initState() {
    super.initState();
    // V4.4.6（+45 返工）：全局侧栏四签信号接线（漏接 = 点了没反应）。
    widget.tabSignal?.addListener(_onTabSignal);
  }

  @override
  void dispose() {
    widget.tabSignal?.removeListener(_onTabSignal);
    super.dispose();
  }

  /// 全局侧栏点了四签之一 → 切本页子页
  ///（+46：模块侧栏已删，不再需要 closeDrawer）。
  void _onTabSignal() {
    if (!mounted) return;
    final int v = widget.tabSignal!.value;
    setState(() => _tab = _DiningTab.values[v]);
  }

  @override
  Widget build(BuildContext context) {
    // +46：返回纯子页内容（子页自带 Scaffold），模块顶栏/侧栏不复存在。
    return KeyedSubtree(
      key: const Key('dining_hub_page'),
      child: switch (_tab) {
        _DiningTab.today => DiningTodayPage(store: widget.store),
        _DiningTab.recipes => DiningRecipesPage(store: widget.store),
        _DiningTab.ingredients =>
          DiningIngredientsPage(store: widget.store),
        _DiningTab.tools => DiningToolsPage(store: widget.store),
      },
    );
  }
}
