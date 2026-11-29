// ignore_for_file: deprecated_member_use
// Flutter 3.50 将 material.dart 标记为 deprecated，Material 组件本版本仍可用。
import 'package:flutter/material.dart';

import '../data/bedding_database.dart';
import '../data/wardrobe_database.dart';
import 'bedding_page.dart';
import 'wardrobe_page.dart';

/// V4.4.5（+44 衣寝返工）：衣寝容器页（生活区底栏「衣寝」主体）。
///
/// **结构（PM 四条合并回执第四条）**：底栏「衣寝」→ 开侧栏 → 两个标签
/// 「衣橱」+「床品」；衣橱（五类，wardrobe.db）与床品（四类，bedding.db）
/// **各自独立库、独立位置、独立备份**——容器只做导航壳，不碰数据。
///
/// 交互：点底栏「衣寝」进入时**自动弹出侧栏**让 PM 选子模块；关掉侧栏
/// 默认显示衣橱；AppBar 菜单按钮可随时再开侧栏。
class BeddingHubPage extends StatefulWidget {
  const BeddingHubPage({
    super.key,
    required this.wardrobeStore,
    this.beddingStore,
    this.tabSignal,
  });

  final WardrobeDatabase wardrobeStore;

  /// 床品库（null = 床品未启用，侧栏只显示衣橱；生产组合根必注入）。
  final BeddingDatabase? beddingStore;

  /// V4.4.6（+45 返工）：全局侧栏 → hub 子页切换信号（0=衣橱 1=床品）。
  /// 真机验收 bug：左上角 ☰ 的全局抽屉对本模块仍渲染「建设中」占位
  /// （V3.5 老逻辑，+42 转正时被 hub 抽屉自动打开掩盖）。修复后全局
  /// 抽屉渲染衣橱/床品子签，点击 → pop 全局抽屉 → 通知本页切子页。
  /// ValueNotifier 同值不通知（已在目标页时无副作用，恰好符合预期）。
  final ValueNotifier<int>? tabSignal;

  @override
  State<BeddingHubPage> createState() => _BeddingHubPageState();
}

class _BeddingHubPageState extends State<BeddingHubPage> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  /// 当前子页：true=衣橱，false=床品。
  bool _showWardrobe = true;

  @override
  void initState() {
    super.initState();
    // PM 口径「点『衣寝』→ 侧栏显示『衣橱』『床品』两个标签」：
    // 进入即自动开侧栏（首帧后触发，等 Scaffold 挂载完）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _scaffoldKey.currentState?.openDrawer();
      }
    });
    // V4.4.6（+45 返工）：全局侧栏子签信号接线（漏接 = 点了没反应，
    // V4.1.5「接线存在」教训三现，这里源码级锁盯死）。
    widget.tabSignal?.addListener(_onTabSignal);
  }

  @override
  void dispose() {
    widget.tabSignal?.removeListener(_onTabSignal);
    super.dispose();
  }

  /// 全局侧栏点了衣橱/床品子签 → 切本页子页；若进页自动弹出的侧栏
  /// 还开着，同步关掉（两层抽屉不叠着）。
  void _onTabSignal() {
    if (!mounted) return;
    final int v = widget.tabSignal!.value;
    setState(() => _showWardrobe = v == 0);
    _scaffoldKey.currentState?.closeDrawer();
  }

  @override
  Widget build(BuildContext context) {
    final hasBedding = widget.beddingStore != null;
    return Scaffold(
      // Scaffold key 用 GlobalKey<ScaffoldState>（openDrawer 用）；
      // 页面级测试 Key 落在 body 的 KeyedSubtree 上。
      key: _scaffoldKey,
      appBar: AppBar(
        title: const Text('衣寝'),
        leading: IconButton(
          key: const Key('bedding_hub_menu'),
          icon: const Icon(Icons.menu),
          tooltip: '衣寝侧栏',
          onPressed: () => _scaffoldKey.currentState?.openDrawer(),
        ),
      ),
      drawer: Drawer(
        key: const Key('bedding_hub_drawer'),
        child: SafeArea(
          child: ListView(
            padding: EdgeInsets.zero,
            children: <Widget>[
              const DrawerHeader(
                decoration: BoxDecoration(color: Colors.green),
                child: Text('衣寝',
                    style: TextStyle(color: Colors.white, fontSize: 22)),
              ),
              ListTile(
                key: const Key('bedding_hub_tab_wardrobe'),
                leading: const Icon(Icons.checkroom),
                title: const Text('衣橱'),
                subtitle: const Text('衣服/鞋/帽子/包/配饰 · wardrobe.db'),
                selected: _showWardrobe,
                onTap: () {
                  Navigator.pop(context); // 关侧栏。
                  setState(() => _showWardrobe = true);
                },
              ),
              ListTile(
                key: const Key('bedding_hub_tab_bedding'),
                leading: const Icon(Icons.king_bed),
                title: const Text('床品'),
                subtitle: const Text('被子/褥子/床垫/床单被套 · bedding.db'),
                enabled: hasBedding,
                onTap: hasBedding
                    ? () {
                        Navigator.pop(context);
                        setState(() => _showWardrobe = false);
                      }
                    : null,
              ),
            ],
          ),
        ),
      ),
      body: KeyedSubtree(
        key: const Key('bedding_hub_page'),
        child: _showWardrobe
            ? WardrobePage(store: widget.wardrobeStore)
            : BeddingPage(store: widget.beddingStore!),
      ),
    );
  }
}
