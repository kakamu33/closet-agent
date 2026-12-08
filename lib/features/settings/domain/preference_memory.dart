/// Only explicit future instructions become long-term rules. Ordinary feedback
/// remains in the conversation, never inferred into the account profile.
String? explicitPreferenceRule(String message) {
  final value = message.trim();
  if (value.length > 200 ||
      !RegExp(r'^(?:请)?(?:记住[：:，,]?|以后都|以后请|今后都|今后请)').hasMatch(value)) {
    return null;
  }
  return value;
}
