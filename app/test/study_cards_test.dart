import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dsh_mobile/features/chat/study_cards.dart';
import 'package:dsh_mobile/ui/theme.dart';

Widget host(Widget child) {
  return MaterialApp(
    theme: buildTheme(Brightness.light),
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: child,
      ),
    ),
  );
}

void main() {
  testWidgets('report card derives totals and renders sections', (tester) async {
    await tester.pumpWidget(
      host(
        const StudyReportCard(
          payload: {
            'kind': 'report',
            'total': 91,
            'max': 100,
            'grade': '优秀',
            'elapsed': 55,
            'limit': 120,
            'sections': [
              {'name': '概念题', 'range': '1—3', 'score': 9, 'max': 9, 'note': '全对'},
              {'name': '证明题', 'range': '21—26', 'score': 24, 'max': 31, 'note': '两处需要改进'},
            ],
            'items': [
              {
                'q': '18',
                'score': 4,
                'max': 6,
                'verdict': '方法正确，最后计算错误',
                'mechanism': '运算准确性问题，不是概念问题。',
              },
              {
                'q': '26',
                'score': 0,
                'max': 6,
                'verdict': '核心逻辑错误',
                'mechanism': '把原数列当作收敛子列，隐含假定了要证明的结论。',
              },
            ],
            'dimensions': [
              {'name': '基础概念掌握', 'score': 9.5, 'max': 10, 'note': '定义与定理稳定'},
              {'name': '书写严密性', 'score': 8, 'max': 10, 'note': '量词与前提有疏漏'},
            ],
            'strengths': ['反例意识强', '能自主选择证明工具'],
            'next': '把“知道一个定理”提升为“知道为什么用这个定理”。',
          },
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('评分报告'), findsOneWidget);
    expect(find.text('失分题'), findsOneWidget);
    expect(find.text('水平维度'), findsOneWidget);
  });

  testWidgets('question and verdict cards render', (tester) async {
    await tester.pumpWidget(
      host(
        const Column(
          children: [
            StudyQuestionCard(
              active: true,
              question: {
                'kind': 'question',
                'ref': '第26题',
                'prompt': '如果原数列不收敛于 A，能否找到一个子列，使它与 A 的距离不小于某个 ε0？',
                'hint': '从极限定义的否定开始。',
              },
            ),
            StudyVerdictCard(
              verdict: {
                'kind': 'verdict',
                'correct': false,
                'gap': '缺少致密性定理这一步。',
                'attempts': 1,
              },
            ),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('待作答'), findsOneWidget);
    expect(find.text('判定 · 还差一步'), findsOneWidget);
  });
}
