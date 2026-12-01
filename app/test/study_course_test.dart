import 'package:dsh_mobile/core/study_courses.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('study course JSON round-trips', () {
    const course = StudyCourse(
      id: 'course_1',
      name: '数学分析',
      workspaceId: 'ws_1',
      rubric: '# 分值\n概念题 3×3',
      createdAt: 1,
      updatedAt: 2,
    );
    final decoded = StudyCourse.decodeList(
      StudyCourse.encodeList(const [course]),
    );
    expect(decoded.length, 1);
    expect(decoded.single.id, 'course_1');
    expect(decoded.single.name, '数学分析');
    expect(decoded.single.workspaceId, 'ws_1');
    expect(decoded.single.rubric, contains('概念题'));
  });

  test('invalid or empty course lists decode to empty', () {
    expect(StudyCourse.decodeList(null), isEmpty);
    expect(StudyCourse.decodeList('not json'), isEmpty);
    expect(StudyCourse.decodeList('{}'), isEmpty);
    expect(StudyCourse.decodeList('[{"name":"x"}]'), isEmpty);
  });

  test('default rubric carries the grading rules', () {
    expect(defaultStudyRubric, contains('核心逻辑错误'));
    expect(defaultStudyRubric, contains('证明题按缺失步骤扣分'));
  });
}
