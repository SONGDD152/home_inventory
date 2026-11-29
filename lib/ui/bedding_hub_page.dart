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
  });

  final WardrobeDatabase wardrobeStore;

  /// 床品库（null = 床品未启用，侧栏只显示衣橱；生产组合根必注入）。
  final BeddingDatabase? beddingStore;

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
