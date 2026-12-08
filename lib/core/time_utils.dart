/// 把云端/本地存储的时间值转换为毫秒级时间戳（`int`，UTC）。
///
/// 项目里所有与 CloudBase 同步的时间字段统一使用毫秒级时间戳存储，而不是
/// `timestamptz`/ISO8601 字符串：一来避免不同数据库驱动、不同展示工具对
/// 时区的呈现差异造成"时间看起来不对"的困惑（时间戳本身不含时区，由
/// 客户端按需转换为本地时区展示）；二来数值比较、排序、索引效率更高。
int toTimestamp(DateTime time) => time.toUtc().millisecondsSinceEpoch;

/// 把云端/本地存储的时间值解析为 [DateTime]。
///
/// 优先按毫秒级时间戳（`int`/`num`）解析；为兼容个别遗留数据（旧版本写入
/// 的 ISO8601 字符串）保留字符串解析作为后备。解析失败或值缺失时返回
/// `null`，由调用方决定兜底策略。
DateTime? parseTimestamp(Object? value) {
  if (value is int) {
    return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
  }
  if (value is num) {
    return DateTime.fromMillisecondsSinceEpoch(value.toInt(), isUtc: true);
  }
  if (value is String && value.isNotEmpty) return DateTime.tryParse(value);
  return null;
}
