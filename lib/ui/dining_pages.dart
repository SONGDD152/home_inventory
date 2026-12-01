// ignore_for_file: deprecated_member_use
// Flutter 3.50 将 material.dart 标记为 deprecated，Material 组件本版本仍可用。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../data/dining_database.dart';
import '../domain/dining_catalog.dart';

/// V4.5.4（+53）：餐饮照片采集的单一实现（今日饮食/菜谱/食材/厨具四页共用）。
/// 图片存应用内档 `dining_photos/`，文件名带毫秒时间戳防撞名；
/// 选图取消或权限拒绝返回 null（不弹错、不中断录入）。
Future<String?> _pickDiningPhoto() async {
  try {
    final x = await ImagePicker().pickImage(
        source: ImageSource.gallery, maxWidth: 1200, imageQuality: 80);
    if (x == null) return null;
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/dining_photos');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final name = 'd_${DateTime.now().millisecondsSinceEpoch}.jpg';
    await File(x.path).copy('${dir.path}/$name');
    return name;
  } catch (_) {
    return null;
  }
}

/// 相对文件名 → 应用内档的实际图片（不存在/无路径返回 null）。
File? _diningPhotoFile(String? relativeName, String? docsPath) {
  if (relativeName == null || relativeName.isEmpty || docsPath == null) {
    return null;
  }
  final f = File('$docsPath/dining_photos/$relativeName');
  return f.existsSync() ? f : null;
}

/// V4.4.5（+44 餐饮模块）：餐饮页集合（左抽屉四签的页内容）。
///
/// 四页：今日饮食（默认首页）/ 菜谱 / 食材库 / 厨具管理。
/// 红线：纯本地不联网（照片存应用内档）、推荐纯函数**手动点生成**
/// （不自动生成）、数据只进 dining.db。
///
/// 条目编辑同 +44 返工②口径：详情带「编辑」入口、编辑不碰状态字段。
class DiningTodayPage extends StatefulWidget {
  const DiningTodayPage({super.key, required this.store});

  final DiningDatabase store;

  @override
  State<DiningTodayPage> createState() => _DiningTodayPageState();
}

class _DiningTodayPageState extends State<DiningTodayPage> {
  /// 顶端页签：true=按库存推，false=想吃就推。
  bool _byStock = true;

  String _customTaste = '';
  String _taste = '辣';

  /// 推荐结果（点「生成推荐」才填——红线：不自动生成）。
  Map<String, List<Map<String, Object?>>> _stockResult =
      const <String, List<Map<String, Object?>>>{};
  List<Map<String, Object?>> _tasteResult =
      const <Map<String, Object?>>[];
  bool _generated = false;

  List<Map<String, Object?>> _meals = const <Map<String, Object?>>[];
  String? _docsPath;

  @override
  void initState() {
    super.initState();
    _ensureDocsPath();
    _reload();
  }

  Future<void> _ensureDocsPath() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      if (!mounted) return;
      setState(() => _docsPath = docs.path);
    } catch (_) {
      // 降级：路径拿不到就不显示缩略图。
    }
  }

  // V4.5.4（+53）：采集/读取委托给四页共用的单一实现（路径同源）。
  File? _photoFile(String? relativeName) =>
      _diningPhotoFile(relativeName, _docsPath);

  Future<String?> _pickPhoto() => _pickDiningPhoto();

  Future<void> _reload() async {
    final meals =
        await widget.store.mealsOfDay(DiningDatabase.todayStart());
    if (!mounted) return;
    setState(() {
      _meals = meals;
    });
  }

  /// 选菜后弹出所需厨具逐个显示状态（PM 口径）。
  Future<void> _showToolsFor(Map<String, Object?> recipe) async {
    final toolIds = DiningDatabase.decodeToolIds(
        recipe['tool_ids_json'] as String? ?? '');
    final rows = <Map<String, Object?>>[];
    for (final tid in toolIds) {
      final t = await widget.store.toolById(tid);
      if (t != null) rows.add(t);
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            Text('「${recipe['name']}」所需厨具',
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            if (rows.isEmpty)
              const Text('没勾选厨具或厨具已删',
                  style: TextStyle(fontSize: 13, color: Colors.grey)),
            for (final t in rows)
              ListTile(
                dense: true,
                title: Text('${t['name']}'),
                subtitle: Text(
                    '${DiningCatalog.toolCategoryLabels[t['category']] ?? t['category']}'
                    ' · ${DiningCatalog.toolStatusLabel(t['status'] as String)}'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(sheetContext),
              child: const Text('关闭'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _eatThis(Map<String, Object?> recipe, String mealType) async {
    await widget.store.addMeal(
      mealDate: DiningDatabase.todayStart(),
      mealType: mealType,
      recipeId: recipe['id'] as int?,
      recipeName: recipe['name'] as String? ?? '',
    );
    await _reload();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('已记入$mealType待做：${recipe['name']}')));
    await _showToolsFor(recipe);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const Key('dining_today_page'),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('dining_meal_add'),
        heroTag: 'dining_meal_add',
        onPressed: () => _showManualMealForm(null),
        label: const Text('随手记'),
        icon: const Icon(Icons.add),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
        children: <Widget>[
          // 顶端页签：按库存推 | 想吃就推。
          SegmentedButton<bool>(
            key: const Key('dining_mode_segments'),
            segments: const <ButtonSegment<bool>>[
              ButtonSegment<bool>(value: true, label: Text('按库存推')),
              ButtonSegment<bool>(value: false, label: Text('想吃就推')),
            ],
            selected: <bool>{_byStock},
            onSelectionChanged: (s) =>
                setState(() => _byStock = s.first),
          ),
          const SizedBox(height: 10),
          _buildRecoSection(),
          const SizedBox(height: 12),
          Text('今天吃啥（${_meals.length} 条 · 餐次随手记不限顿数）',
              style: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w600)),
          if (_meals.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(
                key: Key('dining_meals_empty'),
                child: Text('还没记今天吃的，点「今天吃这个」或随手记',
                    style: TextStyle(fontSize: 13, color: Colors.grey)),
              ),
            )
          else
            for (final m in _meals) _mealCard(m),
        ],
      ),
    );
  }

  Widget _buildRecoSection() {
    return Card(
      key: const Key('dining_reco_card'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _byStock
                        ? '按库存推：对照食材库，够的推、不够标「缺XX」'
                        : '想吃就推：选口味，不看食材库',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                FilledButton.tonal(
                  key: const Key('dining_generate_button'),
                  onPressed: _generate,
                  child: const Text('生成推荐'),
                ),
              ],
            ),
            // 想吃就推：口味选择（固定五项 + 自定义输入）。
            if (!_byStock) ...<Widget>[
              const SizedBox(height: 8),
              Wrap(
                key: const Key('dining_taste_chips'),
                spacing: 6,
                children: <Widget>[
                  for (final t in DiningDatabase.tastes)
                    ChoiceChip(
                      label: Text(t, style: const TextStyle(fontSize: 12)),
                      selected: _taste == t && _customTaste.isEmpty,
                      onSelected: (_) =>
                          setState(() { _taste = t; _customTaste = ''; }),
                    ),
                ],
              ),
              SizedBox(
                width: 220,
                child: TextField(
                  key: const Key('dining_custom_taste_field'),
                  decoration: const InputDecoration(
                      hintText: '自定义口味', isDense: true,
                      border: OutlineInputBorder()),
                  onChanged: (v) => setState(() => _customTaste = v.trim()),
                ),
              ),
            ],
            const SizedBox(height: 8),
            if (!_generated)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('点「生成推荐」出菜（纯本地，不自动生成）',
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
              )
            else if (_byStock)
              for (final mealType in <String>['早餐', '午餐', '晚餐'])
                _stockMealSection(mealType, _stockResult[mealType] ?? const [])
            else
              _tasteSection(_tasteResult),
          ],
        ),
      ),
    );
  }

  Future<void> _generate() async {
    final recipes = await widget.store.recipes();
    final effectiveTaste = _customTaste.isNotEmpty ? _customTaste : _taste;
    if (_byStock) {
      final ingredients = await widget.store.ingredients();
      if (!mounted) return;
      setState(() {
        _stockResult =
            DiningRecommender.byStock(recipes, ingredients);
        _generated = true;
      });
    } else {
      if (!mounted) return;
      setState(() {
        _tasteResult =
            DiningRecommender.byTaste(recipes, effectiveTaste);
        _generated = true;
      });
    }
  }

  Widget _stockMealSection(
      String mealType, List<Map<String, Object?>> entries) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(mealType,
              style: const TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w600)),
          if (entries.isEmpty)
            const Text('（没有菜谱可推）',
                style: TextStyle(fontSize: 12, color: Colors.grey)),
          for (final e in entries) _recoRow(e, mealType),
        ],
      ),
    );
  }

  Widget _tasteSection(List<Map<String, Object?>> entries) {
    if (entries.isEmpty) {
      return const Padding(
        key: Key('dining_taste_empty'),
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('这个口味还没有菜谱，去菜谱页记一道',
            style: TextStyle(fontSize: 12, color: Colors.grey)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final e in entries) _recoRow(e, _customTaste.isNotEmpty ? _customTaste : _taste),
      ],
    );
  }

  Widget _recoRow(Map<String, Object?> e, String mealType) {
    final recipe = e['recipe'] as Map<String, Object?>;
    final missing = e['missing'] as List<String>;
    final ok = missing.isEmpty;
    return ListTile(
      key: Key('dining_reco_${recipe['id']}'),
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(
        '${recipe['name']}',
        style: TextStyle(
            fontSize: 14,
            color: ok ? null : Colors.grey,
            fontWeight: ok ? FontWeight.w600 : FontWeight.normal),
      ),
      subtitle: Text(
        ok
            ? '${recipe['taste'] ?? ''} '
                '${recipe['difficulty'] ?? ''} '
                '${recipe['minutes'] != null ? '${recipe['minutes']}分钟' : ''}'
            : '缺${missing.join('、')}',
        style: TextStyle(fontSize: 12, color: ok ? Colors.grey : Colors.orange),
      ),
      trailing: TextButton(
        key: Key('dining_eat_${recipe['id']}'),
        onPressed: () => _eatThis(recipe, mealType),
        child: const Text('今天吃这个', style: TextStyle(fontSize: 12)),
      ),
    );
  }

  Widget _mealCard(Map<String, Object?> m) {
    final id = m['id'] as int;
    final eaten = m['status'] == DiningDatabase.mealEaten;
    final photo = _photoFile(m['photo_path'] as String?);
    return Card(
      key: Key('dining_meal_card_$id'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        onLongPress: () => _confirmDeleteMeal(m),
        title: Row(
          children: <Widget>[
            // V4.5.2（+51）：菜名用户自建可任意长，放 Expanded 内省略，
            // 不再让裸 Text 把状态标签挤出屏幕右缘。
            Expanded(
              child: Text('${m['meal_type']} · ${m['recipe_name']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      decoration:
                          eaten ? TextDecoration.lineThrough : null)),
            ),
            const SizedBox(width: 8),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: (eaten ? Colors.green : Colors.orange).withAlpha(30),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                DiningCatalog.mealStatusLabel(m['status'] as String),
                style: TextStyle(
                    fontSize: 11,
                    color: eaten ? Colors.green : Colors.orange),
              ),
            ),
          ],
        ),
        subtitle: Text(
          '${(m['portion'] as String).isEmpty ? '' : '份量：${m['portion']}  '}'
          '${(m['note'] as String).isEmpty ? '' : '备注：${m['note']}'}',
          style: const TextStyle(fontSize: 12),
        ),
        leading: photo != null
            ? ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.file(photo,
                    width: 44, height: 44, fit: BoxFit.cover))
            : const Icon(Icons.restaurant_menu, size: 24, color: Colors.grey),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (!eaten)
              TextButton(
                key: Key('dining_meal_eat_$id'),
                onPressed: () async {
                  await widget.store.setMealStatus(
                      id, DiningDatabase.mealEaten);
                  await _reload();
                },
                child: const Text('吃了', style: TextStyle(fontSize: 12)),
              )
            else
              TextButton(
                key: Key('dining_meal_undo_$id'),
                onPressed: () async {
                  await widget.store.setMealStatus(
                      id, DiningDatabase.mealTodo);
                  await _reload();
                },
                child: const Text('撤回', style: TextStyle(fontSize: 12)),
              ),
            IconButton(
              key: Key('dining_meal_edit_$id'),
              icon: const Icon(Icons.edit, size: 18),
              onPressed: () => _showManualMealForm(m),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDeleteMeal(Map<String, Object?> m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('dining_meal_delete_confirm'),
        title: const Text('删除记录'),
        content: Text('删除「${m['meal_type']} · ${m['recipe_name']}」？'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.store.deleteMeal(m['id'] as int);
    await _reload();
  }

  /// 随手记/编辑餐次记录（编辑不碰状态字段——流转不丢）。
  Future<void> _showManualMealForm(Map<String, Object?>? existing) async {
    final nameC = TextEditingController(
        text: existing?['recipe_name'] as String? ?? '');
    final portionC =
        TextEditingController(text: existing?['portion'] as String? ?? '');
    final noteC =
        TextEditingController(text: existing?['note'] as String? ?? '');
    String mealType = existing?['meal_type'] as String? ??
        DiningDatabase.mealTypes.first;
    // V4.4.5（+44 餐饮，PM 口径「可改份量/照片/备注」）：照片可换——
    // null=不动，String=新照片文件名（_pickPhoto 采集），''=清空。
    String? pendingPhoto;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
              16, 16, 16, MediaQuery.of(sheetContext).viewInsets.bottom + 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(existing == null ? '随手记一餐' : '编辑餐次记录',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              TextField(
                key: const Key('dining_meal_name_field'),
                controller: nameC,
                decoration: const InputDecoration(
                    labelText: '菜名', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 8),
              Wrap(
                key: const Key('dining_meal_type_chips'),
                spacing: 6,
                children: <Widget>[
                  for (final t in DiningDatabase.mealTypes)
                    ChoiceChip(
                      label: Text(t, style: const TextStyle(fontSize: 12)),
                      selected: mealType == t,
                      onSelected: (_) =>
                          setSheetState(() => mealType = t),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('dining_meal_portion_field'),
                controller: portionC,
                decoration: const InputDecoration(
                    labelText: '份量（如：一碗/半盘）',
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('dining_meal_note_field'),
                controller: noteC,
                decoration: const InputDecoration(
                    labelText: '备注', border: OutlineInputBorder()),
              ),
              // 照片行：已有照片显示文件名 + 换照片/清空（编辑态才有）。
              if (existing != null)
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Builder(builder: (rowContext) {
                        final savedPhoto =
                            existing['photo_path'] as String?;
                        final hasNew =
                            pendingPhoto != null && pendingPhoto!.isNotEmpty;
                        return Text(
                          hasNew
                              ? '照片：$pendingPhoto（保存后生效）'
                              : (savedPhoto != null && savedPhoto.isNotEmpty)
                                  ? '已有照片'
                                  : '未拍照',
                          style: const TextStyle(
                              fontSize: 12, color: Colors.grey),
                        );
                      }),
                    ),
                    TextButton(
                      key: const Key('dining_meal_pick_photo'),
                      onPressed: () async {
                        final name = await _pickPhoto();
                        if (name == null) return;
                        setSheetState(() => pendingPhoto = name);
                      },
                      child: const Text('换照片'),
                    ),
                  ],
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('dining_meal_save'),
                    onPressed: () async {
                      try {
                        if (existing == null) {
                          await widget.store.addMeal(
                            mealDate: DiningDatabase.todayStart(),
                            mealType: mealType,
                            recipeName: nameC.text,
                            portion: portionC.text,
                            note: noteC.text,
                          );
                        } else {
                          await widget.store.updateMeal(
                            existing['id'] as int,
                            mealType: mealType,
                            portion: portionC.text,
                            note: noteC.text,
                            photoPath: pendingPhoto ??
                                existing['photo_path'] as String?,
                          );
                        }
                      } on ArgumentError catch (e) {
                        if (sheetContext.mounted) {
                          ScaffoldMessenger.of(sheetContext).showSnackBar(
                              SnackBar(content: Text('${e.message}')));
                        }
                        return;
                      }
                      Navigator.pop(sheetContext);
                      await _reload();
                    },
                    child: const Text('保存'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================== 菜谱页（静态数据，无状态流转） ====================

class DiningRecipesPage extends StatefulWidget {
  const DiningRecipesPage({super.key, required this.store});

  final DiningDatabase store;

  @override
  State<DiningRecipesPage> createState() => _DiningRecipesPageState();
}

class _DiningRecipesPageState extends State<DiningRecipesPage> {
  List<Map<String, Object?>> _recipes = const <Map<String, Object?>>[];
  List<Map<String, Object?>> _tools = const <Map<String, Object?>>[];
  String? _docsPath;

  @override
  void initState() {
    super.initState();
    _ensureDocsPath();
    _reload();
  }

  Future<void> _ensureDocsPath() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      if (!mounted) return;
      setState(() => _docsPath = docs.path);
    } catch (_) {}
  }

  File? _photoFile(String? relativeName) =>
      _diningPhotoFile(relativeName, _docsPath);

  Future<String?> _pickPhoto() => _pickDiningPhoto();

  Future<void> _reload() async {
    final recipes = await widget.store.recipes();
    final tools = await widget.store.tools();
    if (!mounted) return;
    setState(() {
      _recipes = recipes;
      _tools = tools;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const Key('dining_recipes_page'),
      floatingActionButton: FloatingActionButton(
        key: const Key('dining_recipe_add'),
        heroTag: 'dining_recipe_add',
        onPressed: () => _showRecipeForm(null),
        child: const Icon(Icons.add),
      ),
      body: _recipes.isEmpty
          ? Center(
              key: const Key('dining_recipes_empty'),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Text('还没有菜谱',
                      style: TextStyle(color: Colors.grey)),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => _showRecipeForm(null),
                    child: const Text('记第一道菜'),
                  ),
                ],
              ),
            )
          : ListView.builder(
              key: const Key('dining_recipe_list'),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
              itemCount: _recipes.length,
              itemBuilder: (context, index) =>
                  _recipeCard(_recipes[index]),
            ),
    );
  }

  Widget _recipeCard(Map<String, Object?> r) {
    final id = r['id'] as int;
    final ingredients = DiningDatabase.decodeIngredients(
        r['ingredients_json'] as String? ?? '');
    final steps = (r['steps'] as String? ?? '').split('\n')
        .where((s) => s.trim().isNotEmpty)
        .toList();
    final photo = _photoFile(r['photo_path'] as String?);
    return Card(
      key: Key('dining_recipe_card_$id'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        onLongPress: () => _confirmDelete(r),
        title: Text('${r['name']}',
            style: const TextStyle(
                fontSize: 15, fontWeight: FontWeight.w600)),
        subtitle: Text(
          '${(r['taste'] as String).isEmpty ? '' : '口味：${r['taste']}  '}'
          '${(r['difficulty'] as String).isEmpty ? '' : '难度：${r['difficulty']}  '}'
          '${r['minutes'] != null ? '耗时：${r['minutes']}分钟  ' : ''}'
          '${(r['cuisine'] as String).isEmpty ? '' : '菜系：${r['cuisine']}'}\n'
          '食材：${ingredients.map((i) => '${i['name']}${(i['amount'] ?? '').isEmpty ? '' : ' ${i['amount']}'}').join('、')}',
          style: const TextStyle(fontSize: 12),
        ),
        isThreeLine: true,
        leading: photo != null
            ? ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.file(photo,
                    width: 48, height: 48, fit: BoxFit.cover))
            : const Icon(Icons.menu_book, size: 28, color: Colors.grey),
        onTap: () => _showDetail(r, steps),
      ),
    );
  }

  Future<void> _showDetail(
      Map<String, Object?> r, List<String> steps) async {
    final id = r['id'] as int;
    final ingredients = DiningDatabase.decodeIngredients(
        r['ingredients_json'] as String? ?? '');
    final toolIds = DiningDatabase.decodeToolIds(
        r['tool_ids_json'] as String? ?? '');
    final toolNames = <String>[];
    for (final tid in toolIds) {
      final t = await widget.store.toolById(tid);
      if (t != null) toolNames.add('${t['name']}');
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('菜谱详情',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Text('${r['name']}',
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              _row('食材清单',
                  ingredients
                      .map((i) =>
                          '${i['name']}${(i['amount'] ?? '').isEmpty ? '' : ' ${i['amount']}'}')
                      .join('、')),
              _row('做法步骤',
                  steps.isEmpty
                      ? '（未填）'
                      : steps.asMap().entries
                          .map((e) => '${e.key + 1}. ${e.value}')
                          .join('\n')),
              _row('口味', '${r['taste']}'),
              _row('难度', '${r['difficulty']}'),
              _row('耗时',
                  r['minutes'] != null ? '${r['minutes']}分钟' : '（未填）'),
              _row('菜系', '${r['cuisine']}'),
              _row('所需厨具',
                  toolNames.isEmpty ? '（未勾选）' : toolNames.join('、')),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('关闭'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: Key('dining_recipe_edit_$id'),
                    icon: const Icon(Icons.edit, size: 16),
                    label: const Text('编辑'),
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      _showRecipeForm(r);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
                width: 68,
                child: Text(label,
                    style: const TextStyle(
                        fontSize: 13, color: Colors.grey))),
            Expanded(
                child: Text(value, style: const TextStyle(fontSize: 14))),
          ],
        ),
      );

  Future<void> _confirmDelete(Map<String, Object?> r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('dining_recipe_delete_confirm'),
        title: const Text('删除菜谱'),
        content: Text('删除「${r['name']}」？'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.store.deleteRecipe(r['id'] as int);
    await _reload();
  }

  Future<void> _showRecipeForm(Map<String, Object?>? existing) async {
    final nameC =
        TextEditingController(text: existing?['name'] as String? ?? '');
    final ingredientsC = TextEditingController(
        text: DiningDatabase.decodeIngredients(
                existing?['ingredients_json'] as String? ?? '')
            .map((i) =>
                '${i['name']}|${i['amount'] ?? ''}')
            .join('\n'));
    final stepsC = TextEditingController(
        text: existing?['steps'] as String? ?? '');
    final tasteC =
        TextEditingController(text: existing?['taste'] as String? ?? '');
    final difficultyC = TextEditingController(
        text: existing?['difficulty'] as String? ?? '');
    final minutesC = TextEditingController(
        text: existing?['minutes'] != null
            ? '${existing?['minutes']}'
            : '');
    final cuisineC =
        TextEditingController(text: existing?['cuisine'] as String? ?? '');
    final selectedToolIds = DiningDatabase.decodeToolIds(
        existing?['tool_ids_json'] as String? ?? '').toSet();
    // V4.5.4（+53）：菜谱照片可加/可换，编辑态预填原文件名。
    String? pendingPhoto = existing?['photo_path'] as String?;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
              16, 16, 16, MediaQuery.of(sheetContext).viewInsets.bottom + 16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(existing == null ? '记一道菜谱' : '编辑菜谱',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('dining_recipe_name_field'),
                  controller: nameC,
                  decoration: const InputDecoration(
                      labelText: '菜名', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('dining_recipe_ingredients_field'),
                  controller: ingredientsC,
                  maxLines: 3,
                  decoration: const InputDecoration(
                      labelText: '食材清单（每行：名称|用量）',
                      border: OutlineInputBorder()),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('dining_recipe_steps_field'),
                  controller: stepsC,
                  maxLines: 4,
                  decoration: const InputDecoration(
                      labelText: '做法步骤（每行一步）',
                      border: OutlineInputBorder()),
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const Key('dining_recipe_taste_field'),
                        controller: tasteC,
                        decoration: const InputDecoration(
                            labelText: '口味', border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        key: const Key('dining_recipe_difficulty_field'),
                        controller: difficultyC,
                        decoration: const InputDecoration(
                            labelText: '难度', border: OutlineInputBorder()),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const Key('dining_recipe_minutes_field'),
                        controller: minutesC,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                            labelText: '耗时（分钟）',
                            border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        key: const Key('dining_recipe_cuisine_field'),
                        controller: cuisineC,
                        decoration: const InputDecoration(
                            labelText: '菜系', border: OutlineInputBorder()),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text('所需厨具（从厨具管理勾选）',
                    style: TextStyle(fontSize: 13, color: Colors.grey)),
                Wrap(
                  key: const Key('dining_recipe_tool_chips'),
                  spacing: 6,
                  children: <Widget>[
                    for (final t in _tools)
                      FilterChip(
                        label: Text('${t['name']}',
                            style: const TextStyle(fontSize: 12)),
                        selected: selectedToolIds.contains(t['id']),
                        onSelected: (sel) => setSheetState(() {
                          sel
                              ? selectedToolIds.add(t['id'] as int)
                              : selectedToolIds.remove(t['id']);
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text('照片（选填）',
                    style: TextStyle(fontSize: 13, color: Colors.grey)),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        (pendingPhoto?.isEmpty ?? true)
                            ? '未添加照片'
                            : '照片：$pendingPhoto'
                                '${existing != null ? '（保存后生效）' : ''}',
                        style: const TextStyle(
                            fontSize: 12, color: Colors.grey),
                      ),
                    ),
                    TextButton(
                      key: const Key('dining_recipe_pick_photo'),
                      onPressed: () async {
                        final name = await _pickPhoto();
                        if (name == null) return;
                        setSheetState(() => pendingPhoto = name);
                      },
                      child: Text(existing == null ? '添加照片' : '换照片'),
                    ),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    TextButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const Key('dining_recipe_save'),
                      onPressed: () async {
                        final minutes = int.tryParse(minutesC.text.trim());
                        final ingredients = <Map<String, String>>[];
                        for (final line in ingredientsC.text.split('\n')) {
                          if (line.trim().isEmpty) continue;
                          final parts = line.split('|');
                          ingredients.add(<String, String>{
                            'name': parts[0].trim(),
                            'amount':
                                parts.length > 1 ? parts[1].trim() : '',
                          });
                        }
                        try {
                          if (existing == null) {
                            await widget.store.addRecipe(
                              name: nameC.text,
                              ingredients: ingredients,
                              steps: stepsC.text
                                  .split('\n')
                                  .where((s) => s.trim().isNotEmpty)
                                  .toList(),
                              taste: tasteC.text.trim(),
                              difficulty: difficultyC.text.trim(),
                              minutes: minutes,
                              cuisine: cuisineC.text.trim(),
                              toolIds: selectedToolIds.toList(),
                              photoPath: pendingPhoto,
                            );
                          } else {
                            await widget.store.updateRecipe(
                              existing['id'] as int,
                              name: nameC.text,
                              ingredients: ingredients,
                              steps: stepsC.text
                                  .split('\n')
                                  .where((s) => s.trim().isNotEmpty)
                                  .toList(),
                              taste: tasteC.text.trim(),
                              difficulty: difficultyC.text.trim(),
                              minutes: minutes,
                              cuisine: cuisineC.text.trim(),
                              toolIds: selectedToolIds.toList(),
                              photoPath: pendingPhoto,
                            );
                          }
                        } on ArgumentError catch (e) {
                          if (sheetContext.mounted) {
                            ScaffoldMessenger.of(sheetContext).showSnackBar(
                                SnackBar(content: Text('${e.message}')));
                          }
                          return;
                        }
                        Navigator.pop(sheetContext);
                        await _reload();
                      },
                      child: const Text('保存'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ==================== 食材库页 ====================

class DiningIngredientsPage extends StatefulWidget {
  const DiningIngredientsPage({super.key, required this.store});

  final DiningDatabase store;

  @override
  State<DiningIngredientsPage> createState() =>
      _DiningIngredientsPageState();
}

class _DiningIngredientsPageState extends State<DiningIngredientsPage> {
  List<Map<String, Object?>> _items = const <Map<String, Object?>>[];
  String? _docsPath;

  @override
  void initState() {
    super.initState();
    _ensureDocsPath();
    _reload();
  }

  // V4.5.4（+53）：食材照片（四页共用的单一采集实现）。
  Future<void> _ensureDocsPath() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      if (!mounted) return;
      setState(() => _docsPath = docs.path);
    } catch (_) {}
  }

  File? _photoFile(String? relativeName) =>
      _diningPhotoFile(relativeName, _docsPath);

  Future<String?> _pickPhoto() => _pickDiningPhoto();

  Future<void> _reload() async {
    final items = await widget.store.ingredients();
    if (!mounted) return;
    setState(() => _items = items);
  }

  @override
  Widget build(BuildContext context) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    return Scaffold(
      key: const Key('dining_ingredients_page'),
      floatingActionButton: FloatingActionButton(
        key: const Key('dining_ingredient_add'),
        heroTag: 'dining_ingredient_add',
        onPressed: () => _showForm(null),
        child: const Icon(Icons.add),
      ),
      body: _items.isEmpty
          ? Center(
              key: const Key('dining_ingredients_empty'),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Text('食材库是空的',
                      style: TextStyle(color: Colors.grey)),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => _showForm(null),
                    child: const Text('记一样食材'),
                  ),
                ],
              ),
            )
          : ListView.builder(
              key: const Key('dining_ingredient_list'),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
              itemCount: _items.length,
              itemBuilder: (context, index) =>
                  _ingCard(_items[index], nowMs),
            ),
    );
  }

  Widget _ingCard(Map<String, Object?> it, int nowMs) {
    final id = it['id'] as int;
    final status = it['status'] as String;
    // V4.5.4（+53）：录入的照片在列表直接可见（否则等于没加）。
    final photo = _photoFile(it['photo_path'] as String?);
    final label = DiningCatalog.ingredientStatusLabel(it, nowMs);
    final isSoon = DiningCatalog.isExpiringSoon(it, nowMs);
    final out = status == DiningDatabase.ingOut;
    final expireAt = (it['expire_at'] as num?)?.toInt();
    final expireText = expireAt == null
        ? ''
        : ' 过期：${_fmtDate(expireAt)}';
    return Card(
      key: Key('dining_ingredient_card_$id'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        leading: photo != null
            ? ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.file(photo,
                    width: 48, height: 48, fit: BoxFit.cover))
            : const Icon(Icons.eco_outlined, size: 28, color: Colors.grey),
        onLongPress: () => _confirmDelete(it),
        onTap: () => _showDetail(it, nowMs),
        title: Text(
          '${it['name']}  ${it['quantity'] == 0 ? '' : '${_fmtQty(it['quantity'] as double)}${it['unit']}'}',
          style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: out ? Colors.grey : null,
              decoration: out ? TextDecoration.lineThrough : null),
        ),
        subtitle: Text(
          '${DiningCatalog.ingredientCategoryLabels[it['category']] ?? it['category']}'
          '${(it['location'] as String).isEmpty ? '' : ' · 存放：${it['location']}'}'
          '$expireText · $label',
          style: TextStyle(
              fontSize: 12,
              color: isSoon ? Colors.orange.shade800 : Colors.grey),
        ),
        trailing: out
            ? const Icon(Icons.remove_shopping_cart,
                size: 20, color: Colors.grey)
            : IconButton(
                key: Key('dining_ingredient_useup_$id'),
                icon: const Icon(Icons.cleaning_services, size: 20),
                tooltip: '标已用完',
                onPressed: () => _markUsedUp(it),
              ),
      ),
    );
  }

  String _fmtQty(double q) =>
      q == q.roundToDouble() ? q.toInt().toString() : q.toString();

  String _fmtDate(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
  }

  /// 用完弹窗自选「删除」或「留着等采买」（PM 口径）。
  Future<void> _markUsedUp(Map<String, Object?> it) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('dining_useup_dialog'),
        title: Text('「${it['name']}」用完了？'),
        actions: <Widget>[
          TextButton(
            key: const Key('dining_useup_delete'),
            onPressed: () => Navigator.pop(context, 'delete'),
            child: const Text('删除'),
          ),
          FilledButton(
            key: const Key('dining_useup_keep'),
            onPressed: () => Navigator.pop(context, 'keep'),
            child: const Text('留着等采买'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'delete') {
      await widget.store.deleteIngredient(it['id'] as int);
    } else if (choice == 'keep') {
      await widget.store.markIngredientOut(it['id'] as int);
    } else {
      return;
    }
    await _reload();
  }

  Future<void> _confirmDelete(Map<String, Object?> it) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除「${it['name']}」？'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.store.deleteIngredient(it['id'] as int);
    await _reload();
  }

  Future<void> _showDetail(Map<String, Object?> it, int nowMs) async {
    final id = it['id'] as int;
    final expireAt = (it['expire_at'] as num?)?.toInt();
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('食材详情',
                  style: TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              _row('名称', '${it['name']}'),
              _row('品类',
                  DiningCatalog.ingredientCategoryLabels[it['category']] ??
                      '${it['category']}'),
              _row('数量',
                  '${_fmtQty(it['quantity'] as double)}${it['unit']}'),
              _row('过期日期', expireAt == null ? '（未填）' : _fmtDate(expireAt)),
              _row('存放位置', '${it['location']}'),
              _row('状态', DiningCatalog.ingredientStatusLabel(it, nowMs)),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('关闭'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: Key('dining_ingredient_edit_$id'),
                    icon: const Icon(Icons.edit, size: 16),
                    label: const Text('编辑'),
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      _showForm(it);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: <Widget>[
            SizedBox(
                width: 72,
                child: Text(label,
                    style: const TextStyle(
                        fontSize: 13, color: Colors.grey))),
            Expanded(
                child: Text(value, style: const TextStyle(fontSize: 14))),
          ],
        ),
      );

  /// 录入/编辑。**加量必须改过期日期**（数据层强制：quantity>0 时
  /// expireAt 必填）。
  Future<void> _showForm(Map<String, Object?>? existing) async {
    final nameC =
        TextEditingController(text: existing?['name'] as String? ?? '');
    final qtyC = TextEditingController(
        text: existing != null
            ? _fmtQty(existing['quantity'] as double)
            : '');
    final unitC =
        TextEditingController(text: existing?['unit'] as String? ?? '');
    final locC =
        TextEditingController(text: existing?['location'] as String? ?? '');
    // V4.4.9（+48）：位置表选填 chips（legacy location 文本不动——
    // 旧数据没选新位置时保存原样保留，零迁移口径）。
    var locations = await widget.store.allLocations();
    int? locationId = (existing?['location_id'] as num?)?.toInt();
    final String legacyLoc = existing?['location'] as String? ?? '';
    final expireC = TextEditingController(
        text: existing?['expire_at'] != null
            ? _fmtDate((existing?['expire_at'] as num).toInt())
            : '');
    String category = existing?['category'] as String? ??
        DiningDatabase.ingredientCategories.first;
    // V4.5.4（+53）：食材照片可加/可换，编辑态预填原文件名。
    String? pendingPhoto = existing?['photo_path'] as String?;
    DateTime? pickedExpire;
    Future<void> pickDate(StateSetter setSheetState) async {
      final initial = pickedExpire ?? DateTime.now();
      final d = await showDatePicker(
        context: context,
        initialDate: initial,
        firstDate: DateTime(initial.year - 5),
        lastDate: DateTime(initial.year + 5),
      );
      if (d != null) {
        setSheetState(() {
          pickedExpire = d;
          expireC.text = _fmtDate(d.millisecondsSinceEpoch);
        });
      }
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
              16, 16, 16, MediaQuery.of(sheetContext).viewInsets.bottom + 16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(existing == null ? '记一样食材' : '编辑食材',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('dining_ing_name_field'),
                  controller: nameC,
                  decoration: const InputDecoration(
                      labelText: '名称', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 8),
                Wrap(
                  key: const Key('dining_ing_category_chips'),
                  spacing: 6,
                  children: <Widget>[
                    for (final c in DiningDatabase.ingredientCategories)
                      ChoiceChip(
                        label: Text(
                            DiningCatalog.ingredientCategoryLabels[c] ?? c,
                            style: const TextStyle(fontSize: 12)),
                        selected: category == c,
                        onSelected: (_) =>
                            setSheetState(() => category = c),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const Key('dining_ing_qty_field'),
                        controller: qtyC,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(
                            labelText: '数量', border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 80,
                      child: TextField(
                        key: const Key('dining_ing_unit_field'),
                        controller: unitC,
                        decoration: const InputDecoration(
                            labelText: '单位', border: OutlineInputBorder()),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const Key('dining_ing_expire_field'),
                        controller: expireC,
                        readOnly: true,
                        decoration: const InputDecoration(
                            labelText: '过期日期（有数量必填）',
                            border: OutlineInputBorder()),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.calendar_today, size: 20),
                      onPressed: () => pickDate(setSheetState),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text('存放位置（选填，名称自建）',
                    style: TextStyle(fontSize: 13, color: Colors.grey)),
                Wrap(
                  key: const Key('dining_ing_location_chips'),
                  spacing: 6,
                  children: <Widget>[
                    ChoiceChip(
                      label: const Text('不指定',
                          style: TextStyle(fontSize: 12)),
                      selected: locationId == null,
                      onSelected: (_) =>
                          setSheetState(() => locationId = null),
                    ),
                    for (final l in locations)
                      ChoiceChip(
                        label: Text('${l['name']}',
                            style: const TextStyle(fontSize: 12)),
                        selected: locationId == l['id'],
                        onSelected: (_) => setSheetState(
                            () => locationId = l['id'] as int),
                      ),
                  ],
                ),
                Row(
                  children: <Widget>[
                    TextButton.icon(
                      key: const Key('dining_ing_location_add'),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('新建位置'),
                      onPressed: () async {
                        final id = await _showDiningLocationCreate(
                            context, widget.store);
                        if (id != null) {
                          locations = await widget.store.allLocations();
                          setSheetState(() => locationId = id);
                        }
                      },
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      key: const Key('dining_ing_location_manage'),
                      icon: const Icon(Icons.settings, size: 16),
                      label: const Text('管理位置'),
                      onPressed: () async {
                        await _showDiningLocationManager(
                            context, widget.store);
                        locations = await widget.store.allLocations();
                        setSheetState(() {});
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text('照片（选填）',
                    style: TextStyle(fontSize: 13, color: Colors.grey)),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        (pendingPhoto?.isEmpty ?? true)
                            ? '未添加照片'
                            : '照片：$pendingPhoto'
                                '${existing != null ? '（保存后生效）' : ''}',
                        style: const TextStyle(
                            fontSize: 12, color: Colors.grey),
                      ),
                    ),
                    TextButton(
                      key: const Key('dining_ing_pick_photo'),
                      onPressed: () async {
                        final name = await _pickPhoto();
                        if (name == null) return;
                        setSheetState(() => pendingPhoto = name);
                      },
                      child: Text(existing == null ? '添加照片' : '换照片'),
                    ),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    TextButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const Key('dining_ing_save'),
                      onPressed: () async {
                        final qty =
                            double.tryParse(qtyC.text.trim()) ?? 0;
                        final expire = pickedExpire?.millisecondsSinceEpoch ??
                            (expireC.text.trim().isEmpty
                                ? null
                                : DateTime.tryParse(expireC.text.trim())
                                    ?.millisecondsSinceEpoch);
                        // 位置快照：选了新位置 = 位置名；没选 = 保留原文本
                        //（legacy 自由文本零迁移）。
                        final String locationSnapshot = locationId != null
                            ? (_diningLocationNameAt(locations, locationId) ??
                                locC.text)
                            : legacyLoc;
                        try {
                          if (existing == null) {
                            await widget.store.addIngredient(
                              name: nameC.text,
                              category: category,
                              quantity: qty,
                              unit: unitC.text,
                              expireAt: expire,
                              location: locationSnapshot,
                              locationId: locationId,
                              photoPath: pendingPhoto,
                            );
                          } else {
                            // 编辑 = 全量更新（含数量+过期日期——加量
                            // 必须改过期日期由数据层强制）。
                            await widget.store.updateIngredientStock(
                              existing['id'] as int,
                              quantity: qty,
                              expireAt: expire,
                              unit: unitC.text,
                              location: locationSnapshot,
                              locationId: locationId,
                            );
                            // 名称/品类走通用编辑口径：若名称有变，
                            // 走 updateIngredientStock 之外的字段——
                            // 数据层提供 updateIngredientMeta。
                            await widget.store.updateIngredientMeta(
                              existing['id'] as int,
                              name: nameC.text,
                              category: category,
                              photoPath: pendingPhoto,
                            );
                          }
                        } on ArgumentError catch (e) {
                          if (sheetContext.mounted) {
                            ScaffoldMessenger.of(sheetContext).showSnackBar(
                                SnackBar(content: Text('${e.message}')));
                          }
                          return;
                        }
                        Navigator.pop(sheetContext);
                        await _reload();
                      },
                      child: const Text('保存'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ==================== 厨具管理页 ====================

class DiningToolsPage extends StatefulWidget {
  const DiningToolsPage({super.key, required this.store});

  final DiningDatabase store;

  @override
  State<DiningToolsPage> createState() => _DiningToolsPageState();
}

class _DiningToolsPageState extends State<DiningToolsPage> {
  List<Map<String, Object?>> _tools = const <Map<String, Object?>>[];
  String? _docsPath;

  @override
  void initState() {
    super.initState();
    _ensureDocsPath();
    _reload();
  }

  // V4.5.4（+53）：厨具照片（四页共用的单一采集实现）。
  Future<void> _ensureDocsPath() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      if (!mounted) return;
      setState(() => _docsPath = docs.path);
    } catch (_) {}
  }

  File? _photoFile(String? relativeName) =>
      _diningPhotoFile(relativeName, _docsPath);

  Future<String?> _pickPhoto() => _pickDiningPhoto();

  Future<void> _reload() async {
    final tools = await widget.store.tools();
    if (!mounted) return;
    setState(() => _tools = tools);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const Key('dining_tools_page'),
      floatingActionButton: FloatingActionButton(
        key: const Key('dining_tool_add'),
        heroTag: 'dining_tool_add',
        onPressed: () => _showForm(null),
        child: const Icon(Icons.add),
      ),
      body: _tools.isEmpty
          ? Center(
              key: const Key('dining_tools_empty'),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Text('还没有厨具',
                      style: TextStyle(color: Colors.grey)),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => _showForm(null),
                    child: const Text('记一件厨具'),
                  ),
                ],
              ),
            )
          : ListView.builder(
              key: const Key('dining_tool_list'),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
              itemCount: _tools.length,
              itemBuilder: (context, index) => _toolCard(_tools[index]),
            ),
    );
  }

  Widget _toolCard(Map<String, Object?> t) {
    final id = t['id'] as int;
    final status = t['status'] as String;
    // V4.5.4（+53）：录入的照片在列表直接可见（否则等于没加）。
    final photo = _photoFile(t['photo_path'] as String?);
    return Card(
      key: Key('dining_tool_card_$id'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        leading: photo != null
            ? ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.file(photo,
                    width: 48, height: 48, fit: BoxFit.cover))
            : const Icon(Icons.kitchen_outlined, size: 28, color: Colors.grey),
        onLongPress: () => _confirmDelete(t),
        onTap: () => _showDetail(t),
        title: Text('${t['name']}',
            style: const TextStyle(
                fontSize: 15, fontWeight: FontWeight.w600)),
        subtitle: Text(
          '${DiningCatalog.toolCategoryLabels[t['category']] ?? t['category']}'
          '${(t['location'] as String).isEmpty ? '' : ' · ${t['location']}'}'
          ' · ${DiningCatalog.toolStatusLabel(status)}',
          style: const TextStyle(fontSize: 12),
        ),
        trailing: PopupMenuButton<String>(
          key: Key('dining_tool_status_$id'),
          tooltip: '改状态',
          onSelected: (s) async {
            await widget.store.setToolStatus(id, s);
            await _reload();
          },
          itemBuilder: (context) => <PopupMenuEntry<String>>[
            for (final s in <String>[
              DiningDatabase.toolClean,
              DiningDatabase.toolWashing,
              DiningDatabase.toolWashed,
              DiningDatabase.toolBroken,
              DiningDatabase.toolBuy,
            ])
              PopupMenuItem<String>(
                value: s,
                child: Text(DiningCatalog.toolStatusLabel(s)),
              ),
          ],
          icon: const Icon(Icons.more_vert, size: 20),
        ),
      ),
    );
  }

  Future<void> _showDetail(Map<String, Object?> t) async {
    final id = t['id'] as int;
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('厨具详情',
                  style: TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              _row('名称', '${t['name']}'),
              _row('品类',
                  DiningCatalog.toolCategoryLabels[t['category']] ?? '${t['category']}'),
              _row('位置', '${t['location']}'),
              _row('状态',
                  DiningCatalog.toolStatusLabel(t['status'] as String)),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('关闭'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: Key('dining_tool_edit_$id'),
                    icon: const Icon(Icons.edit, size: 16),
                    label: const Text('编辑'),
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      _showForm(t);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: <Widget>[
            SizedBox(
                width: 56,
                child: Text(label,
                    style: const TextStyle(
                        fontSize: 13, color: Colors.grey))),
            Expanded(
                child: Text(value, style: const TextStyle(fontSize: 14))),
          ],
        ),
      );

  Future<void> _confirmDelete(Map<String, Object?> t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除「${t['name']}」？'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.store.deleteTool(t['id'] as int);
    await _reload();
  }

  Future<void> _showForm(Map<String, Object?>? existing) async {
    final nameC =
        TextEditingController(text: existing?['name'] as String? ?? '');
    final locC =
        TextEditingController(text: existing?['location'] as String? ?? '');
    String category =
        existing?['category'] as String? ?? DiningDatabase.toolCategories.first;
    // V4.5.4（+53）：厨具照片可加/可换，编辑态预填原文件名。
    String? pendingPhoto = existing?['photo_path'] as String?;
    // V4.4.9（+48）：位置表选填 chips（legacy 文本零迁移口径同食材）。
    var locations = await widget.store.allLocations();
    int? locationId = (existing?['location_id'] as num?)?.toInt();
    final String legacyLoc = existing?['location'] as String? ?? '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
              16, 16, 16, MediaQuery.of(sheetContext).viewInsets.bottom + 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(existing == null ? '记一件厨具' : '编辑厨具',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              TextField(
                key: const Key('dining_tool_name_field'),
                controller: nameC,
                decoration: const InputDecoration(
                    labelText: '名称', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 8),
              Wrap(
                key: const Key('dining_tool_category_chips'),
                spacing: 6,
                children: <Widget>[
                  for (final c in DiningDatabase.toolCategories)
                    ChoiceChip(
                      label: Text(
                          DiningCatalog.toolCategoryLabels[c] ?? c,
                          style: const TextStyle(fontSize: 12)),
                      selected: category == c,
                      onSelected: (_) =>
                          setSheetState(() => category = c),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              const Text('位置（选填，名称自建）',
                  style: TextStyle(fontSize: 13, color: Colors.grey)),
              Wrap(
                key: const Key('dining_tool_location_chips'),
                spacing: 6,
                children: <Widget>[
                  ChoiceChip(
                    label: const Text('不指定',
                        style: TextStyle(fontSize: 12)),
                    selected: locationId == null,
                    onSelected: (_) =>
                        setSheetState(() => locationId = null),
                  ),
                  for (final l in locations)
                    ChoiceChip(
                      label: Text('${l['name']}',
                          style: const TextStyle(fontSize: 12)),
                      selected: locationId == l['id'],
                      onSelected: (_) => setSheetState(
                          () => locationId = l['id'] as int),
                    ),
                ],
              ),
              Row(
                children: <Widget>[
                  TextButton.icon(
                    key: const Key('dining_tool_location_add'),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('新建位置'),
                    onPressed: () async {
                      final id = await _showDiningLocationCreate(
                          context, widget.store);
                      if (id != null) {
                        locations = await widget.store.allLocations();
                        setSheetState(() => locationId = id);
                      }
                    },
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    key: const Key('dining_tool_location_manage'),
                    icon: const Icon(Icons.settings, size: 16),
                    label: const Text('管理位置'),
                    onPressed: () async {
                      await _showDiningLocationManager(
                          context, widget.store);
                      locations = await widget.store.allLocations();
                      setSheetState(() {});
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text('照片（选填）',
                  style: TextStyle(fontSize: 13, color: Colors.grey)),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      (pendingPhoto?.isEmpty ?? true)
                          ? '未添加照片'
                          : '照片：$pendingPhoto'
                              '${existing != null ? '（保存后生效）' : ''}',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ),
                  TextButton(
                    key: const Key('dining_tool_pick_photo'),
                    onPressed: () async {
                      final name = await _pickPhoto();
                      if (name == null) return;
                      setSheetState(() => pendingPhoto = name);
                    },
                    child: Text(existing == null ? '添加照片' : '换照片'),
                  ),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('dining_tool_save'),
                    onPressed: () async {
                      // 位置快照：选了新位置 = 位置名；没选 = 保留原文本。
                      final String locationSnapshot = locationId != null
                          ? (_diningLocationNameAt(locations, locationId) ??
                              locC.text)
                          : legacyLoc;
                      try {
                        if (existing == null) {
                          await widget.store.addTool(
                            name: nameC.text,
                            category: category,
                            location: locationSnapshot,
                            locationId: locationId,
                            photoPath: pendingPhoto,
                          );
                        } else {
                          // 编辑不碰状态字段。
                          await widget.store.updateTool(
                            existing['id'] as int,
                            name: nameC.text,
                            category: category,
                            location: locationSnapshot,
                            locationId: locationId,
                            photoPath: pendingPhoto,
                          );
                        }
                      } on ArgumentError catch (e) {
                        if (sheetContext.mounted) {
                          ScaffoldMessenger.of(sheetContext).showSnackBar(
                              SnackBar(content: Text('${e.message}')));
                        }
                        return;
                      }
                      Navigator.pop(sheetContext);
                      await _reload();
                    },
                    child: const Text('保存'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------- 位置共用弹窗（V4.4.9 +48：食材/厨具两页共用） ----------

/// 位置名快照查找（选中的位置 id → 名称；找不到回退原文本）。
String? _diningLocationNameAt(List<Map<String, Object?>> locations, int? id) {
  if (id == null) return null;
  for (final l in locations) {
    if (l['id'] == id) return l['name'] as String?;
  }
  return null;
}

/// 新建位置小弹窗：名称自由填写（PM 口径「不要限制」）+ 上级可选。
/// 返回新位置 id（取消返回 null）。
Future<int?> _showDiningLocationCreate(
    BuildContext context, DiningDatabase store) async {
  final nameC = TextEditingController();
  int? parentId;
  final locations = await store.allLocations();
  return showDialog<int>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) => AlertDialog(
        key: const Key('dining_location_create'),
        title: const Text('新建位置'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              key: const Key('dining_location_name'),
              controller: nameC,
              decoration:
                  const InputDecoration(labelText: '名称（如 冰箱冷藏/灶台）'),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<int?>(
              initialValue: parentId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '挂在哪层（可选）'),
              items: <DropdownMenuItem<int?>>[
                const DropdownMenuItem<int?>(
                    value: null, child: Text('顶级')),
                for (final l in locations)
                  DropdownMenuItem<int?>(
                    value: l['id'] as int,
                    child: Text('${l['name']}'),
                  ),
              ],
              onChanged: (v) => setDialogState(() => parentId = v),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消')),
          FilledButton(
            key: const Key('dining_location_save'),
            onPressed: () async {
              try {
                final id =
                    await store.addLocation(nameC.text, parentId: parentId);
                if (dialogContext.mounted) Navigator.pop(dialogContext, id);
              } on ArgumentError catch (e) {
                if (dialogContext.mounted) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                      SnackBar(content: Text('${e.message}')));
                }
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
}

/// 位置管理弹窗：列表 + 新增 + 删除（占用拦截文案走数据层）。
Future<void> _showDiningLocationManager(
    BuildContext context, DiningDatabase store) async {
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) {
        final nameC = TextEditingController();
        return FutureBuilder<List<Map<String, Object?>>>(
          future: store.allLocations(),
          builder: (futureContext, snap) {
            final locations =
                snap.data ?? const <Map<String, Object?>>[];
            return AlertDialog(
              key: const Key('dining_location_manager'),
              title: const Text('位置管理'),
              content: SizedBox(
                width: double.maxFinite,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextField(
                            key: const Key('dining_location_manager_name'),
                            controller: nameC,
                            decoration: const InputDecoration(
                                labelText: '新位置名称', isDense: true),
                          ),
                        ),
                        IconButton(
                          key: const Key('dining_location_manager_add'),
                          icon: const Icon(Icons.add),
                          tooltip: '新增',
                          onPressed: () async {
                            try {
                              await store.addLocation(nameC.text);
                              nameC.clear();
                              setDialogState(() {});
                            } on ArgumentError catch (e) {
                              ScaffoldMessenger.of(dialogContext)
                                  .showSnackBar(SnackBar(
                                      content: Text('${e.message}')));
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: <Widget>[
                          for (final l in locations)
                            ListTile(
                              key: Key('dining_location_row_${l['id']}'),
                              dense: true,
                              title: Text('${l['name']}',
                                  style: const TextStyle(fontSize: 14)),
                              trailing: IconButton(
                                key: Key('dining_location_del_${l['id']}'),
                                icon: const Icon(Icons.delete_outline,
                                    size: 20),
                                tooltip: '删除',
                                onPressed: () async {
                                  try {
                                    await store
                                        .deleteLocation(l['id'] as int);
                                    setDialogState(() {});
                                  } on ArgumentError catch (e) {
                                    ScaffoldMessenger.of(dialogContext)
                                        .showSnackBar(SnackBar(
                                            content:
                                                Text('${e.message}')));
                                  }
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: const Text('完成')),
              ],
            );
          },
        );
      },
    ),
  );
}
