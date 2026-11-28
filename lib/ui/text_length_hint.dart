/// V4.4.0（+39 P1-4）长文本长度提示。
///
/// PM 清单口径：单条输入超过 2000 字时提示「内容较长，建议拆分多条」；
/// **不强制截断、不拦截保存**，PM 自己决定（本仓无「评论区」，
/// 映射到提醒备注 / 日报正文 / 知识条目文本等现有输入框）。
library;

const int longTextThreshold = 2000;
const String longTextHintText = '内容较长，建议拆分多条';

bool isLongText(String text) => text.length > longTextThreshold;

/// 需要显示提示时返回提示文案，否则返回 null（可直接作条件 Text 的内容）。
String? longTextHint(String text) => isLongText(text) ? longTextHintText : null;
