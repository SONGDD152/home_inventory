// ignore_for_file: deprecated_member_use
// Flutter 3.50 将 material.dart 标记为 deprecated，Material 组件本版本仍可用。
import 'package:flutter/material.dart';

import '../data/bedding_database.dart';
import '../data/wardrobe_database.dart';
import 'bedding_page.dart';
import 'wardrobe_page.dart';

/// V4.4.5（+44 衣寝返工）：衣寝容器页（生活区底栏「衣寝」主体）。
///
/// **结构（PM 四条合并回执第四条）**：底栏「衣寝」→ 衣橱（五类，
/// wardrobe.db）与床品（四类，bedding.db）各自独立库、独立位置、
/// 独立备份——容器只做导航壳，不碰数据。
///
/// V4.4.7（+46 返工，PM 拍板）：**模块自己的 AppBar（☰+标题）与
/// 绿顶侧栏（衣橱/床品两签）整体删除**——进模块直接显示子页内容，
/// 子页切换统一走左上角 ☰ 的全局侧栏子签（+45 已接线：home_page
/// 全局抽屉渲染「衣橱/床品」两签 tile，点击经 tabSignal 通知本页
/// 切子页）。本页不再持有 Scaffold/抽屉/自动弹出逻辑。
class BeddingHubPage extends StatefulWidget {
  const BeddingHubPage({
    super.key,
    required this.wardrobeStore,
    this.beddingStore,
    this.tabSignal,
  });

  final WardrobeDatabase wardrobeStore;

  /// 床品库（null = 床品未启用；全局侧栏床品签同步置灰，生产组合根必注入）。
  final BeddingDatabase? beddingStore;

  /// V4.4.6（+45 返工）：全局侧栏 → hub 子页切换信号（0=衣橱 1=床品）。
  /// ValueNotifier 同值不通知（已在目标页时无副作用，恰好符合预期）。
  final ValueNotifier<int>? tabSignal;

  @override
  State<BeddingHubPage> createState() => _BeddingHubPageState();
}

class _BeddingHubPageState extends State<BeddingHubPage> {
  /// 当前子页：true=衣橱，false=床品。
  bool _showWardrobe = true;

  @override
  void initState() {
    super.initState();
    // V4.4.6（+45 返工）：全局侧栏子签信号接线（漏接 = 点了没反应，
    // V4.1.5「接线存在」教训三现，这里源码级锁盯死）。
    widget.tabSignal?.addListener(_onTabSignal);
  }

  @override
  void dispose() {
    widget.tabSignal?.removeListener(_onTabSignal);
    super.dispose();
  }

  /// 全局侧栏点了衣橱/床品子签 → 切本页子页
  ///（+46：模块侧栏已删，不再需要 closeDrawer）。
  void _onTabSignal() {
    if (!mounted) return;
    final int v = widget.tabSignal!.value;
    setState(() => _showWardrobe = v == 0);
  }

  @override
  Widget build(BuildContext context) {
    // +46：返回纯子页内容（子页自带 Scaffold），模块顶栏/侧栏不复存在。
    return KeyedSubtree(
      key: const Key('bedding_hub_page'),
      child: _showWardrobe
          ? WardrobePage(store: widget.wardrobeStore)
          : BeddingPage(store: widget.beddingStore!),
    );
  }
}
