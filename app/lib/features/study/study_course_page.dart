import 'package:flutter/material.dart';

import '../../app_controller.dart';
import '../../core/study_courses.dart';
import '../../core/workspaces.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../workspace/workspace_picker.dart';

/// Create/edit one study course: name, workspace, and the per-course rubric.
class StudyCoursePage extends StatefulWidget {
  const StudyCoursePage({super.key, required this.controller, this.course});

  final AppController controller;
  final StudyCourse? course;

  @override
  State<StudyCoursePage> createState() => _StudyCoursePageState();
}

class _StudyCoursePageState extends State<StudyCoursePage> {
  late final TextEditingController _name;
  late final TextEditingController _rubric;
  WorkspaceRecord? _workspace;
  bool _busy = false;

  AppController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.course?.name ?? '');
    _rubric = TextEditingController(
      text: widget.course?.rubric ?? defaultStudyRubric,
    );
    final course = widget.course;
    _workspace = course == null
        ? controller.activeWorkspace
        : controller.workspaceForCourse(course);
  }

  @override
  void dispose() {
    _name.dispose();
    _rubric.dispose();
    super.dispose();
  }

  Future<void> _pickWorkspace() async {
    final selection = await showWorkspacePicker(
      context,
      controller,
      title: '选择课程工作区',
    );
    if (selection == null || !mounted) return;
    setState(() => _workspace = selection.workspace);
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final rubric = _rubric.text.trim();
    final workspace = _workspace;
    if (name.isEmpty) {
      _snack('请填写课程名称');
      return;
    }
    if (workspace == null) {
      _snack('请选择课程工作区');
      return;
    }
    if (rubric.isEmpty) {
      _snack('请填写评分规则');
      return;
    }
    setState(() => _busy = true);
    try {
      final saved = widget.course == null
          ? controller.createStudyCourse(
              name: name,
              workspaceId: workspace.id,
              rubric: rubric,
            )
          : controller.updateStudyCourse(
              widget.course!,
              name: name,
              workspaceId: workspace.id,
              rubric: rubric,
            );
      final written = await controller.writeCourseRubric(saved);
      if (!mounted) return;
      if (!written) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('课程已保存，但评分规则未能写入工作区；进入课程时会再次尝试'),
          ),
        );
      }
      Navigator.of(context).pop(saved);
    } catch (exception) {
      if (!mounted) return;
      _snack('保存课程失败：$exception');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final course = widget.course;
    if (course == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: context.palette.bg,
        title: Text('删除课程', style: TextStyle(color: context.palette.text)),
        content: Text(
          '只删除课程记录和 app 内的评分规则，不会删除工作区目录或会话。',
          style: TextStyle(color: context.palette.muted, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('删除', style: TextStyle(color: context.palette.danger)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    controller.deleteStudyCourse(course.id);
    Navigator.of(context).pop();
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final workspace = _workspace;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(
                children: [
                  CircleIconButton(
                    icon: Icons.arrow_back_ios_new_rounded,
                    iconSize: 18,
                    tooltip: '返回',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 14),
                  Text(
                    widget.course == null ? '新建课程' : '编辑课程',
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 32),
                children: [
                  TextField(
                    controller: _name,
                    style: TextStyle(color: palette.text, fontSize: 15),
                    decoration: InputDecoration(
                      labelText: '课程名称',
                      hintText: '例如：数学分析',
                      filled: true,
                      fillColor: palette.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(color: palette.hairline),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: _pickWorkspace,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                        child: Row(
                          children: [
                            Icon(
                              Icons.folder_outlined,
                              size: 20,
                              color: palette.muted,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '课程工作区',
                                    style: TextStyle(
                                      color: palette.faint,
                                      fontSize: 11,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    workspace?.name ?? '未选择',
                                    style: TextStyle(
                                      color: palette.text,
                                      fontSize: 14,
                                    ),
                                  ),
                                  if (workspace != null)
                                    Text(
                                      workspace.path,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: palette.faint,
                                        fontSize: 10.5,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: palette.faint,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Text(
                        '评分规则',
                        style: TextStyle(
                          color: palette.muted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () {
                          setState(() => _rubric.text = defaultStudyRubric);
                        },
                        child: const Text('恢复默认模板'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _rubric,
                    minLines: 12,
                    maxLines: null,
                    keyboardType: TextInputType.multiline,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 12.5,
                      height: 1.55,
                      fontFamily: 'monospace',
                      fontFamilyFallback: const ['ChillRound'],
                    ),
                    decoration: InputDecoration(
                      hintText: '逐题分值表、扣分规则、本课程范围…',
                      filled: true,
                      fillColor: palette.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(color: palette.hairline),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '进入课程时会写入工作区的 .dsh-study/rubric.md；Agent 阅卷前会读取它。',
                    style: TextStyle(
                      color: palette.faint,
                      fontSize: 11,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 22),
                  SizedBox(
                    height: 48,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.inverse,
                        foregroundColor: palette.onInverse,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: _busy ? null : _save,
                      child: _busy
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: palette.onInverse,
                              ),
                            )
                          : const Text('保存课程'),
                    ),
                  ),
                  if (widget.course != null) ...[
                    const SizedBox(height: 10),
                    TextButton(
                      onPressed: _busy ? null : _delete,
                      child: Text(
                        '删除课程',
                        style: TextStyle(color: palette.danger),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
