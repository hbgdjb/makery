import 'dart:convert';

/// One study course: a named workspace plus the per-course grading rubric.
///
/// The rubric is persisted in app preferences and also written to
/// `<workspace>/.dsh-study/rubric.md` before a course session starts, so the
/// agent can read it with its file tool.
class StudyCourse {
  const StudyCourse({
    required this.id,
    required this.name,
    required this.workspaceId,
    required this.rubric,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String workspaceId;
  final String rubric;
  final int createdAt;
  final int updatedAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'workspaceId': workspaceId,
    'rubric': rubric,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  static StudyCourse? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id']?.toString() ?? '';
    final name = value['name']?.toString() ?? '';
    final workspaceId = value['workspaceId']?.toString() ?? '';
    if (id.isEmpty || name.isEmpty || workspaceId.isEmpty) return null;
    return StudyCourse(
      id: id,
      name: name,
      workspaceId: workspaceId,
      rubric: value['rubric']?.toString() ?? '',
      createdAt: (value['createdAt'] as num?)?.toInt() ?? 0,
      updatedAt: (value['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }

  static List<StudyCourse> decodeList(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .map(StudyCourse.fromJson)
          .whereType<StudyCourse>()
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static String encodeList(List<StudyCourse> items) {
    return jsonEncode(items.map((item) => item.toJson()).toList());
  }
}

/// A concrete, editable starting point. The learner replaces the question
/// groups with their own paper's table.
const defaultStudyRubric = '''# 课程评分规则

- 课程范围：只评本课程大纲内的内容；超出范围的解法不额外加分。
- 总分：100 分；如果试卷自带分值，以试卷为准并说明。
- 逐题分值表：把每组题目、题号范围和单题分值写清楚。
- 核心逻辑错误（循环论证、隐含结论、无依据的蕴含）直接 0 分。
- 证明题按缺失步骤扣分：缺一个不等式、绝对值或量词步骤扣 1 分。
- 计算题方法正确但最终算错，按步骤给分。
- 知识与证明分开计：正确的知识点不能抵消无效的证明。
- 只用本课程的术语和定理名称；引用教材时写章节。

示例（数学分析回忆版）：
- 概念题 3 题 × 3 分 = 9
- 判断题 5 题 × 3 分 = 15
- 选择题 9 题 × 3 分 = 27
- 计算题 3 题 × 6 分 = 18
- 证明题 21–25 每题 5 分、第 26 题 6 分 = 31
''';
