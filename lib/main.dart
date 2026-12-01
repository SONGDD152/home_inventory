// ignore_for_file: deprecated_member_use
import 'dart:async';

import 'package:flutter/material.dart';

import 'data/daily_report_service.dart';
import 'data/domain.dart';
import 'data/bedding_database.dart';
import 'data/dining_database.dart';
import 'data/inventory_database.dart';
import 'data/knowledge_database.dart';
import 'data/library_database.dart';
import 'data/report_state_store.dart';
import 'data/wardrobe_database.dart';
import 'data/storage_extension_database.dart';
import 'domain/domain_hub.dart';
import 'domain/domain_instance.dart';
import 'domain/knowledge_domain_instance.dart';
import 'domain/overview_reader.dart';
import 'domain/reminder_source.dart';
import 'domain/reminder_sources.dart';
import 'domain/wardrobe_reminder_source.dart';
import 'domain/dining_reminder_source.dart';
import 'domain/todo_state_writer.dart';
import 'ui/home_page.dart';

/// 应用入口：生产使用 sqflite 默认工厂，注入到界面。
///
/// 测试不走这里，而是直接构造 HomePage 并注入临时文件库。
///
/// **V4.0 多域（物理分库）**：生活域与工作域各持独立 `.db`——
/// 生活域沿用 `home_inventory.db`（路径不变，用户既有数据天然保留），
/// 工作域新建 `work_inventory.db`。两域共用同一套引擎代码，
/// 由 [DomainHub] 统一把守切域（切库守卫）。
///
/// **V4.2.0 三域骨架（PM 2026-11-28 终审拍板）**：知识系统提平为顶栏
/// 第四栏独立第三域——**只建壳不建库**（`ShellDomainInstance`：无连接、
/// 无仓储句柄，repository 访问即抛；能力开关全空）。knowledge.db 与
/// schema 随 +36 知识库功能版落地。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // V4.5.4（+53）仓储改造：每域一份独立扩展库（状态/位置树/流水），
  // home/work 主库仍 v14、一个字段不动。扩展库注入主库 → 写口统一记流水、
  // 域备份自动带三张扩展表；两库同构、分别独立备份恢复。
  final lifeExtension =
      StorageExtensionDatabase(domain: InventoryDomain.life);
  final workExtension =
      StorageExtensionDatabase(domain: InventoryDomain.work);
  final life = InventoryDatabase(
    domain: InventoryDomain.life,
    extensionStore: lifeExtension,
  );
  final work = InventoryDatabase(
    domain: InventoryDomain.work,
    extensionStore: workExtension,
  );
  // V4.3（+37 知识库功能）：知识域从壳形态转正——knowledge.db 首建
  // （schemaVersion=14，六表），种子 9 学科 + 创作表达 4 主题幂等写入。
  // 知识读写走 KnowledgeDatabase 独立接口（不塞 InventoryRepository）。
  final knowledge = KnowledgeDatabase();
  // V4.4.3（+42 衣橱）：独立第四物理库 wardrobe.db——**不进 InventoryDomain
  // 枚举、不注册进 hub**（顶栏分段与 partitionDomains 都是枚举注册表驱动，
  // 加枚举值会自动多出顶栏第五栏；衣橱入口定案=生活区底栏占位转正）。
  final wardrobe = WardrobeDatabase();
  // V4.4.5（+44 衣寝返工）：独立第五物理库 bedding.db——床品独立模块
  //（四类/独立位置/四态/催办/换季），与衣橱各自独立库、独立备份。
  final bedding = BeddingDatabase();
  // V4.4.5（+44 餐饮）：独立第六物理库 dining.db——餐饮独立模块
  //（四表：菜谱/食材/厨具/餐食记录），左抽屉四签（今日饮食默认）。
  final dining = DiningDatabase();
  // V4.5.4（+53 图书馆）：独立第七物理库 library.db（三表：图书/遍数/
  // 关联快照）——不进 InventoryDomain 枚举、不注册 hub（同 wardrobe 口径），
  // 入口嵌在知识区第 3 页签。知识库作快照源（刷新按引用 ID 重拉正文/批注/回顾）。
  final library = LibraryDatabase(snapshotSource: knowledge);
  final hub = DomainHub(
    life: life,
    work: work,
    additionalInstances: <InventoryDomain, DomainInstance>{
      InventoryDomain.knowledge: KnowledgeDomainInstance(store: knowledge),
    },
  );

  // 日报服务：每天第一次打开 App 时检查昨天有没有日报，没有就补生成
  // （判据：已处理过的日期集合，按设备本地日期；系统时间回拨不重复补生成）。
  final reportService = DailyReportService(
    storage: life,
    reminders: life,
    overview: InventoryOverviewReader(life: life, work: work),
    stateStore: FileReportStateStore(),
    // V4.1 批次 2：日报导出要带「已完成 / 未完成」两块内容，
    // 数据来自催办源 + todo_states 状态——与概览日报签**同一份口径**。
    //
    // **逐域注入**：`todo_states` 每库一张表，催办条目却跨两域，
    // 只给生活库 → 工作区条目的状态读不到 → 导出与界面对不上
    // （违反元宝 B6 的同源要求）。
    todoReaders: <InventoryDomain, TodoStateReader>{
      InventoryDomain.life: life,
      InventoryDomain.work: work,
    },
    todoSources: <ReminderSource>[
      LoanDueReminderSource(life, InventoryDomain.life),
      LoanDueReminderSource(work, InventoryDomain.work),
      // V4.5.4（+53）仓储状态催办：借出 >7 天 / 待修·待处理 >3 天，
      // 两域各接一份，按域进对应概览（漏接=日报/概览同源断裂）。
      StorageStatusReminderSource(life, lifeExtension, InventoryDomain.life),
      StorageStatusReminderSource(work, workExtension, InventoryDomain.work),
      ScheduleReminderSource(life, InventoryDomain.life),
      // V4.1.5 复验补丁：**工作域日程源此前漏接**——催办框两域都对
      // （home_page 组合根两域都接了），导出却只见生活区条目，
      // 工作区进行中/明日前瞻全部丢失（真机 2026-11-28 打回）。
      ScheduleReminderSource(work, InventoryDomain.work),
      // V4.4.3（+42 衣橱）→ V4.4.5（+44）衣寝催办源——衣橱+床品待处理项
      // **合并显示**，日报与概览**同一份口径**
      //（漏接=导出缺衣寝催办段，V4.1.5 同款教训）。
      WardrobeCareReminderSource(wardrobe, bedding),
      // V4.4.5（+44 餐饮）餐饮催办源——临期食材 + 三类厨具催办，
      // 日报与概览**同一份口径**（漏接=导出缺餐饮催办段，V4.1.5 同款教训）。
      DiningReminderSource(dining),
    ],
    // V4.3（+37）：日报知识段——单份跨域日报的知识系统段（有则显示）。
    knowledgeReader: knowledge,
  );

  runApp(HomeInventoryApp(
    database: life,
    hub: hub,
    reportService: reportService,
    knowledgeStore: knowledge,
    wardrobeStore: wardrobe,
    beddingStore: bedding,
    diningStore: dining,
    libraryStore: library,
    storageExtensions: <InventoryDomain, StorageExtensionDatabase>{
      InventoryDomain.life: lifeExtension,
      InventoryDomain.work: workExtension,
    },
  ));

  // 补生成不阻塞首帧：失败也不影响 App（日报只是附加功能）。
  unawaited(_fillYesterdayReport(reportService));
}

/// 补生成昨天日报（失败不影响 App：日报只是附加功能）。
Future<void> _fillYesterdayReport(DailyReportService service) async {
  try {
    await service.ensureYesterdayReport();
  } catch (_) {
    // 静默：日报补生成失败不该挡住用户记账。
  }
}

class HomeInventoryApp extends StatelessWidget {
  const HomeInventoryApp({
    super.key,
    required this.database,
    this.hub,
    this.reportService,
    this.knowledgeStore,
    this.wardrobeStore,
    this.beddingStore,
    this.diningStore,
    this.libraryStore,
    this.storageExtensions,
  });

  final InventoryDatabase database;

  /// V4.0 域中枢（null = 单域形态）。
  final DomainHub? hub;

  /// V4.0 日报服务（null = 无日报能力）。
  final DailyReportService? reportService;

  /// V4.3（+37）知识库读写口（null = 知识域保持壳页）。
  final KnowledgeDatabase? knowledgeStore;

  /// V4.4.3（+42）衣橱读写口（null = 衣橱模块保持占位页）。
  final WardrobeDatabase? wardrobeStore;

  /// V4.4.5（+44 衣寝返工）床品读写口（null = 侧栏床品项置灰）。
  final BeddingDatabase? beddingStore;

  /// V4.4.5（+44 餐饮）餐饮读写口（null = 餐饮模块保持占位页）。
  final DiningDatabase? diningStore;

  /// V4.5.4（+53）图书馆读写口（null = 知识区不显示图书馆页签）。
  final LibraryDatabase? libraryStore;

  /// V4.5.4（+53）仓储扩展库（每域一份）。
  final Map<InventoryDomain, StorageExtensionDatabase>? storageExtensions;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '小本本',
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.green),
      // V4.1 批次 2：日报服务往下传到 HomePage → 概览日报签的「日报」入口
      // 才能打开日报页（此前 DailyReportPage 是孤儿页，全仓无引用）。
      home: HomePage(
        repository: database,
        hub: hub,
        reportService: reportService,
        knowledgeStore: knowledgeStore,
        wardrobeStore: wardrobeStore,
        beddingStore: beddingStore,
        diningStore: diningStore,
        libraryStore: libraryStore,
        storageExtensions: storageExtensions,
      ),
    );
  }
}
