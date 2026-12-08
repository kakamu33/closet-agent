import 'dart:convert';

class OutfitProposal {
  const OutfitProposal({
    required this.id,
    required this.title,
    required this.reason,
    required this.itemIds,
    this.status = 'draft',
    this.feedback,
  });
  final String status;
  final String? feedback;
  final String id;
  final String title;
  final String reason;
  final List<String> itemIds;

  String get displayTitle => title.contains(' × ') ? '日常搭配' : title;

  String titleAfterReplacement(String name) {
    final occasion = RegExp(
      r'徒步|爬山|登山|通勤|周末|约会|旅行|运动|日常',
    ).firstMatch(displayTitle)?.group(0);
    final garment = RegExp(
      r'牛仔裤|工装裤|阔腿裤|西裤|连衣裙|半身裙|衬衫|卫衣|针织衫|冲锋衣|夹克|短裤|长裙|短裙|T恤|球鞋|靴',
      caseSensitive: false,
    ).firstMatch(name)?.group(0);
    if (occasion != null) {
      return switch (occasion) {
        '爬山' || '登山' || '徒步' => '轻装徒步',
        '通勤' => garment == '牛仔裤' ? '牛仔通勤' : '轻松通勤',
        '周末' => garment == '牛仔裤' ? '周末牛仔' : '周末休闲',
        '运动' => '轻便运动',
        '旅行' => '轻装出游',
        '约会' => '约会穿搭',
        _ => garment == '牛仔裤' ? '日常牛仔' : '日常搭配',
      };
    }
    final compact = name.trim();
    if (compact.isNotEmpty && compact.runes.length <= 6) return compact;
    return garment == null ? '日常搭配' : '$garment日常搭配';
  }

  OutfitProposal replaceItem(
    String itemId,
    String replacementId, {
    String? title,
  }) => OutfitProposal(
    id: id,
    title: title ?? this.title,
    reason: '',
    itemIds: [for (final id in itemIds) id == itemId ? replacementId : id],
  );

  factory OutfitProposal.fromJson(Map<String, Object?> json) => OutfitProposal(
    id: json['id']! as String,
    title: json['title']! as String,
    reason: json['reason']! as String,
    itemIds: (json['items']! as List)
        .map((item) => (item as Map)['id']! as String)
        .toList(),
  );
  OutfitProposal withStatus(
    String status, {
    String? feedback,
    bool clearFeedback = false,
    String? title,
  }) => OutfitProposal(
    id: id,
    title: title ?? this.title,
    reason: reason,
    itemIds: itemIds,
    status: status,
    feedback: clearFeedback ? null : feedback ?? this.feedback,
  );
  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'reason': reason,
    'item_ids': itemIds,
    'status': status,
    'feedback': feedback,
  };
  factory OutfitProposal.fromMap(Map<String, Object?> map) => OutfitProposal(
    id: map['id']! as String,
    title: map['title']! as String,
    reason: map['reason']! as String,
    itemIds: (map['item_ids'] as List).cast<String>(),
    status: map['status'] as String? ?? 'draft',
    feedback: map['feedback'] as String?,
  );
  Map<String, Object?> toContext() => {
    'id': id,
    'title': title,
    'reason': reason.length > 300 ? reason.substring(0, 300) : reason,
    'item_ids': itemIds,
    'status': status,
    if (feedback != null) 'feedback': feedback,
  };
}

class AssistantTurn {
  const AssistantTurn({
    required this.role,
    required this.text,
    this.proposals = const [],
    this.requestId,
  });
  final String? requestId;
  final String role;
  final String text;
  final List<OutfitProposal> proposals;

  Map<String, Object?> toMap() => {
    'role': role,
    if (requestId != null) 'request_id': requestId,
    'text': text,
    'proposals': proposals.map((p) => p.toMap()).toList(),
  };
  factory AssistantTurn.fromMap(Map<String, Object?> map) => AssistantTurn(
    role: map['role']! as String,
    requestId: map['request_id'] as String?,
    text: map['text']! as String,
    proposals: (map['proposals'] as List? ?? [])
        .map((v) => OutfitProposal.fromMap(Map<String, Object?>.from(v as Map)))
        .toList(),
  );
  AssistantTurn withProposals(List<OutfitProposal> values) => AssistantTurn(
    role: role,
    text: text,
    proposals: values,
    requestId: requestId,
  );
  Map<String, String> toContext() => {
    'role': role,
    'content': proposals.isEmpty
        ? (text.length > 3000 ? text.substring(0, 3000) : text)
        : jsonEncode({
            'message': text.length > 1500 ? text.substring(0, 1500) : text,
            'proposals': proposals
                .map((proposal) => proposal.toContext())
                .toList(),
          }),
  };
}
