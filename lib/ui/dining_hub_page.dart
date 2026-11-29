// ignore_for_file: deprecated_member_use
// Flutter 3.50 将 material.dart 标记为 deprecated，Material 组件本版本仍可用。
import 'package:flutter/material.dart';

import '../data/dining_database.dart';
import 'dining_pages.dart';

/// V4.4.5（+44 餐饮模块）：餐饮容器页（生活区底栏「餐饮」主体）。
///
/// **结构（PM 完整回执第三部分）**：底栏「餐饮」→ 开侧栏 → 四个标签：
/// 「今日饮食」（默认首页）+「菜谱」+「食材库」+「厨具管理」——
/// 全部挂独立 dining.db（四表），容器只做导航壳，不碰数据。
///
/// 交互：点底栏「餐饮」进入时**自动弹出侧栏**（与衣寝 BeddingHubPage
/// 同款模式）；关掉侧栏默认显示今日饮食；AppBar 菜单按钮可随时再开。
class DiningHubPage extends StatefulWidget {
  const DiningHubPage({super.key, required this.store, this.tabSignal});

  final DiningDatabase store;

  /// V4.4.6（+45 返工）：全局侧栏 → hub 子页切换信号
  /// （0=今日饮食 1=菜谱 2=食材库 3=厨具管理，与 _DiningTab 枚举序
  /// 一一对应）。真机验收 bug：全局 ☰ 抽屉对本模块仍渲染「建设中」
  /// 占位——修复后全局抽屉渲染四签子项，点击 → pop 全局抽屉 →
  /// 通知本页切子页；同值不通知无副作用。
  final ValueNotifier<int>? tabSignal;

  @override
  State<DiningHubPage> createState() => _DiningHubPageState();
}

/// 四个子页签的下标。
enum _DiningTab { today, recipes, ingredients, tools }

class _DiningHubPageState extends State<DiningHubPage> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  /// 当前子页（默认今日饮食——PM 回执「今日饮食默认首页」）。
  _DiningTab _tab = _DiningTab.today;

  @override
  void initState() {
    super.initState();
    // 进入即自动开侧栏（首帧后触发，等 Scaffold 挂载完）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _scaffoldKey.currentState?.openDrawer();
      }
    });
    // V4.4.6（+45 返工）：全局侧栏四签信号接线（漏接 = 点了没反应）。
    widget.tabSignal?.addListener(_onTabSignal);
  }

  @override
  void dispose() {
    widget.tabSignal?.removeListener(_onTabSignal);
    super.dispose();
  }

  /// 全局侧栏点了四签之一 → 切本页子页；侧栏若还开着同步关掉。
  void _onTabSignal() {
    if (!mounted) return;
    final int v = widget.tabSignal!.value;
    setState(() => _tab = _DiningTab.values[v]);
    _scaffoldKey.currentState?.closeDrawer();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // Scaffold key 用 GlobalKey<ScaffoldState>（openDrawer 用）；
      // 页面级测试 Key 落在 body 的 KeyedSubtree 上。
      key: _scaffoldKey,
      appBar: AppBar(
        title: const Text('餐饮'),
        leading: IconButton(
          key: const Key('dining_hub_menu'),
          icon: const Icon(Icons.menu),
          tooltip: '餐饮侧栏',
          onPressed: () => _scaffoldKey.currentState?.openDrawer(),
        ),
      ),
      drawer: Drawer(
        key: const Key('dining_hub_drawer'),
        child: SafeArea(
          child: ListView(
            padding: EdgeInsets.zero,
            children: <Widget>[
              const DrawerHeader(
                decoration: BoxDecoration(color: Colors.deepOrange),
                child: Text('餐饮',
                    style: TextStyle(color: Colors.white, fontSize: 22)),
              ),
              ListTile(
                key: const Key('dining_hub_tab_today'),
                leading: const Icon(Icons.today),
                title: const Text('今日饮食'),
                subtitle: const Text('按库存推/想吃就推 · 随手记'),
                selected: _tab == _DiningTab.today,
                onTap: () {
                  Navigator.pop(context); // 关侧栏。
                  setState(() => _tab = _DiningTab.today);
                },
              ),
              ListTile(
                key: const Key('dining_hub_tab_recipes'),
                leading: const Icon(Icons.menu_book),
                title: const Text('菜谱'),
                subtitle: const Text('菜名/食材/步骤/口味/厨具 · 静态数据'),
                selected: _tab == _DiningTab.recipes,
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _tab = _DiningTab.recipes);
                },
              ),
              ListTile(
                key: const Key('dining_hub_tab_ingredients'),
                leading: const Icon(Icons.egg),
                title: const Text('食材库'),
                subtitle: const Text('八品类 · 过期日期 · 临期催办'),
                selected: _tab == _DiningTab.ingredients,
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _tab = _DiningTab.ingredients);
                },
              ),
              ListTile(
                key: const Key('dining_hub_tab_tools'),
                leading: const Icon(Icons.soup_kitchen),
                title: const Text('厨具管理'),
                subtitle: const Text('五品类 · 五态 · 待洗/损坏/待采买催办'),
                selected: _tab == _DiningTab.tools,
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _tab = _DiningTab.tools);
                },
              ),
            ],
          ),
        ),
      ),
      body: KeyedSubtree(
        key: const Key('dining_hub_page'),
        child: switch (_tab) {
          _DiningTab.today => DiningTodayPage(store: widget.store),
          _DiningTab.recipes => DiningRecipesPage(store: widget.store),
          _DiningTab.ingredients =>
            DiningIngredientsPage(store: widget.store),
          _DiningTab.tools => DiningToolsPage(store: widget.store),
        },
      ),
    );
  }
}
