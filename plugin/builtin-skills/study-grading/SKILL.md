---
name: study-grading
description: Grade a submitted exam, homework, or answer sheet on a fixed rubric, diagnose every deduction at the mechanism level, and emit the study_report payload used by the mobile score card.
---

# Study grading

Use this skill when a learner submits a paper for scoring in study mode, or asks you to assess their level from a set of answers.

## 1. Fix the rubric before grading

- If the paper already states point values, use them. Otherwise build a 100-point table and state it explicitly.
- Keep a per-question table with `q`, `max`, and `section`. Do not change it mid-grading.
- If the table does not sum to 100, report the real total rather than silently rescaling.
- Score per question, never per impression. The app derives section and total scores from the per-item values; do not do arithmetic you cannot show.

## 2. Score each question

- **Core logical error = 0**: circular reasoning, assuming the conclusion, an implication with no justification, or a claim that contradicts a stated hypothesis.
- **Partial credit = missing step**: for example 4/5 when one inequality or one triangle-inequality step is missing, 4/6 when the method is right but the final arithmetic is wrong.
- **Knowledge and proof are separate**: a correct fact inside an invalid proof does not earn proof points; say so explicitly.
- Do not award points for length, confidence, or a correct final answer reached by an invalid route.

## 3. Diagnose at the mechanism level

For every deduction, state:

1. the exact step (quote the learner's line),
2. why it is invalid (missing hypothesis, illegal implication, sign/absolute value, quantifier order, circularity, arithmetic slip),
3. which theorem or definition should have carried the step, and why it applies here.

Every claim must cite a question number or a quoted step. No generic advice.

## 4. Emit the report

Call `study_report` exactly once after the prose analysis, with this payload:

```json
{
  "total": 91,
  "max": 100,
  "grade": "优秀",
  "elapsed": 55,
  "limit": 120,
  "sections": [
    {"name": "概念题", "range": "1—3", "score": 9, "max": 9, "note": "全对"}
  ],
  "items": [
    {
      "q": "26",
      "score": 0,
      "max": 6,
      "verdict": "核心逻辑错误",
      "evidence": "把原数列当作收敛子列使用",
      "mechanism": "原数列是否收敛正是要证明的结论；这里隐含假定，属于循环论证。有界条件与致密性定理没有被使用。"
    }
  ],
  "dimensions": [
    {"name": "基础概念掌握", "score": 9.5, "max": 10, "note": "定义与基本定理稳定"},
    {"name": "计算与方法选择", "score": 9, "max": 10, "note": "极限计算熟练，偶有运算疏忽"},
    {"name": "证明思路与逻辑", "score": 8, "max": 10, "note": "归纳与归绌掌握较好；致密性应用较弱"},
    {"name": "书写严密性", "score": 8, "max": 10, "note": "绝对值、量词和论证前提仍有疏漏"}
  ],
  "strengths": ["反例意识强：第4、6、8题用反例说明原因"],
  "next": "把“知道一个定理”提升为“面对陌生证明题时知道为什么用这个定理”，尤其是致密性定理与归绌原则的结合。"
}
```

Rules for the payload:

- `items` is the source of truth for the score. Put every deducted question there with `score` and `max`; the app sums them.
- `sections` mirrors the paper's question groups; its `score`/`max` must agree with the items.
- `dimensions` are 0–10 qualitative scores, one line of evidence each.
- `strengths` must cite question numbers, not adjectives.
- `next` is one concrete next training target, not a list.

## 5. Calibrate

- Never infer class rank, percentile, or overall ability from one mock paper.
- State the paper's difficulty and the sample limit; a high score on a basic paper is not evidence of top-of-cohort ability.
- Label the result as mock grading, not a school's official score.

## 6. Close the loop

After the report, if a verification question would materially help, choose the single most valuable gap and call `study_ask` with one question that is exactly the missing step. Do not ask after a pure scoring request or a meta question; close with a short next step instead. Never ask "do you understand?" and do not reveal the answer before the learner attempts it.
