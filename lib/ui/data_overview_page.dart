// ignore_for_file: deprecated_member_use
// Flutter 3.50 将 material.dart 标记为 deprecated，Material 组件本版本仍可用。
import 'package:flutter/material.dart';

/// V4.4.0（+39 P2-6）数据概况快照。
///
/// 组合根（home_page）负责从各域仓储/知识库/备份目录汇总；本页只展示，
/// **不持任何仓储**（概览边界铁律沿用：UI 不写业务、只收数据）。
class DataOverviewStats {
  const DataOverviewStats({
    required this.itemCount,
    required this.stock,
    required this.lent,
    required this.trashCount,
    required this.knowledgeEntries,
    required this.unripe,
    required this.halfRipe,
    required this.ripe,
    required this.creativeEntries,
    required this.backupCount,
    required this.backupBytes,
    required this.dbBytes,
    this.subjectDistribution = const <String, int>{},
    this.tagDistribution = const <String, int>{},
    this.subjectFruitDistribution = const <String, Map<String, int>>{},
    this.wardrobeTotal = 0,
    this.wardrobeByCategory = const <String, int>{},
    this.wardrobeBySeason = const <String, int>{},
    this.wardrobeStaleCount = 0,
    // V4.4.5（+44 返工⑤）：床品段（独立 bedding.db，不跟衣橱混算）。
    this.beddingTotal = 0,
    this.beddingByCategory = const <String, int>{},
    this.beddingBySeason = const <String, int>{},
    this.beddingStaleCount = 0,
    // V4.4.5（+44 餐饮）：餐饮段（独立 dining.db，判空降级全 0）。
    this.diningRecipeCount = 0,
    this.diningIngredientTotal = 0,
    this.diningIngredientExpiring = 0,
    this.diningIngredientOut = 0,
    this.diningToolBroken = 0,
    this.diningToolToBuy = 0,
  });

  /// 物品总件数（生活+工作活跃物品）。
  final int itemCount;

  /// 在库数（items.quantity 权威口径）。
  final int stock;

  /// 在借数（loans 未还汇总，只展示）。
  final int lent;

  /// 回收站行数（物品 + 借出记录 + 部分废弃流水）。
  final int trashCount;

  /// 知识条目总数。
  final int knowledgeEntries;

  /// 成熟度三档分布（🟤青果 / 🟡半熟 / 🔴熟果，手动标）。
  final int unripe;
  final int halfRipe;
  final int ripe;

  /// 创作表达条目数。
  final int creativeEntries;

  /// 本地备份内档份数与总字节数。
  final int backupCount;
  final int backupBytes;

  /// 三本数据库文件大小（键=库文件名）。
  final Map<String, int> dbBytes;

  /// V4.4.1（+40 P1-7）：按学科分布（学科名→未删条目数，纯本地统计）。
  final Map<String, int> subjectDistribution;

  /// V4.4.1（+40 P1-7）：按标签分布（标签名→条目数，纯本地统计）。
  final Map<String, int> tagDistribution;

  /// V4.4.2（+41 P1-2）：每学科成熟度三档分布
  /// （学科名→{unripe/half/ripe/total}，纯本地统计）。有数据时按学科
  /// 分列三档；无数据回退到 +40 单行学科分布。
  final Map<String, Map<String, int>> subjectFruitDistribution;

  /// V4.4.3（+42 衣橱）：衣橱物品总件数（未删）。
  final int wardrobeTotal;

  /// V4.4.3（+42 衣橱）：四类分布（衣服/鞋/包/配饰→件数）。
  final Map<String, int> wardrobeByCategory;

  /// V4.4.3（+42 衣橱）：季节分布（春/夏/秋/冬/四季通用→件数）。
  final Map<String, int> wardrobeBySeason;

  /// V4.4.3（+42 衣橱）：久未用件数（clean 且超 90 天未用，含从未用）。
  final int wardrobeStaleCount;

  /// V4.4.5（+44 返工⑤）：床品总件数（未删，独立 bedding.db）。
  final int beddingTotal;

  /// V4.4.5（+44 返工⑤）：床品四类分布（被子/褥子/床垫/床单被套→件数，
  /// 只统计床品内部）。
  final Map<String, int> beddingByCategory;

  /// V4.4.5（+44 返工⑤）：床品季节分布。
  final Map<String, int> beddingBySeason;

  /// V4.4.5（+44 返工⑤）：床品久未用件数（clean 且超 90 天未按最近使用）。
  final int beddingStaleCount;

  /// V4.4.5（+44 餐饮）：菜谱总数（静态数据，未删）。
  final int diningRecipeCount;

  /// V4.4.5（+44 餐饮）：食材总数（未删）。
  final int diningIngredientTotal;

  /// V4.4.5（+44 餐饮）：临期食材数（过期日期 3 天内，PM 口径）。
  final int diningIngredientExpiring;

  /// V4.4.5（+44 餐饮）：已用完食材数。
  final int diningIngredientOut;

  /// V4.4.5（+44 餐饮）：损坏待修厨具数。
  final int diningToolBroken;

  /// V4.4.5（+44 餐饮）：待采买厨具数。
  final int diningToolToBuy;
}

/// 数据概况页：纯展示 + 刷新按钮，数据由 [loadStats] 注入。
///
/// V4.4.1（+40 P0-1）：[embedded] = true 时不自带 Scaffold/AppBar，
/// 作为概览「数据管理」签的整页内容（宿主已有 AppBar + TabBar）；
/// false（默认）= 独立页形态（抽屉入口 push），两种形态共用同一套
/// key 与数据加载逻辑，测试零回归。
class DataOverviewPage extends StatefulWidget {
  const DataOverviewPage({
    super.key,
    required this.loadStats,
    this.embedded = false,
  });

  final Future<DataOverviewStats> Function() loadStats;

  /// true = 内嵌到概览页签（不套 Scaffold）；false = 独立页。
  final bool embedded;

  @override
  State<DataOverviewPage> createState() => _DataOverviewPageState();
}

class _DataOverviewPageState extends State<DataOverviewPage> {
  DataOverviewStats? _stats;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final stats = await widget.loadStats();
      if (!mounted) return;
      setState(() {
        _stats = stats;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '加载失败：$e';
        _loading = false;
      });
    }
  }

  Widget _refreshButton() => IconButton(
        key: const Key('data_overview_refresh'),
        icon: const Icon(Icons.refresh),
        tooltip: '刷新',
        onPressed: _load,
      );

  Widget _buildContent() => SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    key: const Key('data_overview_error'),
                    child: Text(_error!),
                  )
                : _buildStats(_stats!),
      );

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      // 内嵌形态：整页就是数据概况（+40 P0-1），刷新按钮收在内容顶部，
      // 不放备份按钮、不铺其他操作区。
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Align(alignment: Alignment.centerRight, child: _refreshButton()),
          Expanded(child: _buildContent()),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('数据概况'),
        actions: <Widget>[_refreshButton()],
      ),
      body: _buildContent(),
    );
  }

  Widget _section(String key, String title, List<Widget> rows) {
    return Card(
      key: Key(key),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(title,
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            ...rows,
          ],
        ),
      ),
    );
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label, style: const TextStyle(fontSize: 13, color: Colors.grey)),
          const SizedBox(width: 8),
          // V4.5.2（+51）：五类/季节分布等长文本放 Expanded 自动折行，
          // 不再用裸 Row 撑出屏幕右缘（真机截图：冬 15 件被截断）。
          Expanded(
            child: Text(value,
                key: Key('data_overview_${label.replaceAll(' ', '_')}'),
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }

  Widget _buildStats(DataOverviewStats s) {
    return ListView(
      key: const Key('data_overview_list'),
      padding: const EdgeInsets.only(bottom: 24),
      children: <Widget>[
        _section('data_overview_items', '物品（生活 + 工作）', <Widget>[
          _row('物品总数', '${s.itemCount} 件'),
          _row('在库', '${s.stock} 个'),
          _row('借出', '${s.lent} 个'),
          _row('回收站', '${s.trashCount} 条'),
        ]),
        _section('data_overview_knowledge', '知识', <Widget>[
          _row('条目总数', '${s.knowledgeEntries} 条'),
          _row('青果', '${s.unripe} 条'),
          _row('半熟', '${s.halfRipe} 条'),
          _row('熟果', '${s.ripe} 条'),
          _row('创作表达', '${s.creativeEntries} 条'),
          // V4.4.1（+40 P1-7）：学科/标签维度（有数据才显示，纯本地）。
          // V4.4.2（+41 P1-2）：学科分布增强为每学科三档；无三档数据回退 +40 单行。
          if (s.subjectFruitDistribution.isNotEmpty)
            for (final entry in s.subjectFruitDistribution.entries)
              _row(
                '学科·${entry.key}',
                '🟤${entry.value['unripe'] ?? 0} 🟡${entry.value['half'] ?? 0} '
                '🔴${entry.value['ripe'] ?? 0} · 共 ${entry.value['total'] ?? 0} 条',
              )
          else if (s.subjectDistribution.isNotEmpty)
            _row('学科分布', s.subjectDistribution.entries
                .map((e) => '${e.key} ${e.value}').join(' · ')),
          if (s.tagDistribution.isNotEmpty)
            _row('标签分布', s.tagDistribution.entries
                .map((e) => '${e.key} ${e.value}').join(' · ')),
        ]),
        // V4.4.3（+42 衣橱）：衣橱统计区块（有数据才显示，纯本地）。
        // V4.4.5（+44）：五类平级分布（含帽子；旧细类归一聚合）。
        if (s.wardrobeTotal > 0)
          _section('data_overview_wardrobe', '衣橱', <Widget>[
            _row('物品总数', '${s.wardrobeTotal} 件'),
            if (s.wardrobeByCategory.isNotEmpty)
              _row('五类分布', s.wardrobeByCategory.entries
                  .map((e) => '${_wardrobeGroupLabel(e.key)} ${e.value} 件')
                  .join(' · ')),
            if (s.wardrobeBySeason.isNotEmpty)
              _row('季节分布', s.wardrobeBySeason.entries
                  .map((e) => '${_wardrobeSeasonLabel(e.key)} ${e.value} 件')
                  .join(' · ')),
            if (s.wardrobeStaleCount > 0)
              _row('久未用（90天+）', '${s.wardrobeStaleCount} 件'),
          ]),
        // V4.4.5（+44 返工⑤，PM 追加）：床品统计区块——独立 bedding.db，
        // 四类分布只统计床品内部，**不跟衣橱混算**。
        if (s.beddingTotal > 0)
          _section('data_overview_bedding', '床品', <Widget>[
            _row('总件数', '${s.beddingTotal} 件'),
            if (s.beddingByCategory.isNotEmpty)
              _row('四类分布', s.beddingByCategory.entries
                  .map((e) => '${_beddingCategoryLabel(e.key)} ${e.value} 件')
                  .join(' · ')),
            if (s.beddingBySeason.isNotEmpty)
              _row('季节分布', s.beddingBySeason.entries
                  .map((e) => '${_wardrobeSeasonLabel(e.key)} ${e.value} 件')
                  .join(' · ')),
            if (s.beddingStaleCount > 0)
              _row('久未用（90天+）', '${s.beddingStaleCount} 件'),
          ]),
        // V4.4.5（+44 餐饮，PM 完整回执）：餐饮统计区块——独立 dining.db。
        if (s.diningRecipeCount > 0 || s.diningIngredientTotal > 0)
          _section('data_overview_dining', '餐饮', <Widget>[
            if (s.diningRecipeCount > 0)
              _row('菜谱', '${s.diningRecipeCount} 道'),
            if (s.diningIngredientTotal > 0) ...<Widget>[
              _row('食材', '${s.diningIngredientTotal} 项'
                  '（临期 ${s.diningIngredientExpiring} · '
                  '已用完 ${s.diningIngredientOut}）'),
            ],
            if (s.diningToolBroken > 0)
              _row('损坏待修厨具', '${s.diningToolBroken} 件'),
            if (s.diningToolToBuy > 0)
              _row('待采买厨具', '${s.diningToolToBuy} 件'),
          ]),
        _section('data_overview_storage', '本地存储', <Widget>[
          _row('备份文件', '${s.backupCount} 份 · ${_mb(s.backupBytes)}'),
          for (final entry in s.dbBytes.entries)
            _row(entry.key, _kb(entry.value)),
        ]),
        // V4.4.2（+41 P2-1）：空状态全链路——全 0 时给起步引导，不破坏任何数字行。
        if (s.itemCount == 0 &&
            s.knowledgeEntries == 0 &&
            s.creativeEntries == 0 &&
            s.backupCount == 0)
          const Padding(
            key: Key('data_overview_empty_hint'),
            padding: EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Text(
              '还是一本空账。回首页说一句「XX放YY」记第一件物品，'
              '或到知识页从一句话核心开始积累。',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Text(
            '纯单机统计：备份只计应用内档目录（用户自选保存位置 App 无权枚举）；'
            '数据库大小为本机文件占用，不涉及联网。',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ),
      ],
    );
  }

  static String _mb(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  static String _kb(int bytes) =>
      '${(bytes / 1024).toStringAsFixed(1)} KB';

  /// V4.4.5（+44）：五类展示名（+44 五类平级，含帽子）。
  static const Map<String, String> _wardrobeGroupNames = <String, String>{
    'clothes': '衣服',
    'shoes': '鞋',
    'hat': '帽子',
    'bag': '包',
    'accessory': '配饰',
  };
  static String _wardrobeGroupLabel(String key) =>
      _wardrobeGroupNames[key] ?? key;

  /// V4.4.5（+44 返工⑤）：床品四类展示名。
  static const Map<String, String> _beddingCategoryNames = <String, String>{
    'quilt': '被子',
    'pad': '褥子',
    'mattress': '床垫',
    'bedding_set': '床单被套',
  };
  static String _beddingCategoryLabel(String key) =>
      _beddingCategoryNames[key] ?? key;

  /// V4.4.3（+42 衣橱）：季节展示名。
  static const Map<String, String> _wardrobeSeasonNames = <String, String>{
    'spring': '春',
    'summer': '夏',
    'autumn': '秋',
    'winter': '冬',
    'all': '四季通用',
  };
  static String _wardrobeSeasonLabel(String key) =>
      _wardrobeSeasonNames[key] ?? key;
}
