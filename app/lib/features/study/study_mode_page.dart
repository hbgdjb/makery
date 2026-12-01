import 'package:flutter/material.dart';

import '../../app_controller.dart';
import '../../core/study_courses.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../chat/chat_page.dart';
import '../workspace/workspace_picker.dart';
import 'study_course_page.dart';

/// Management surface for the study mode: enter it, explain it, and set the
/// new-session default. The actual toggle inside a session lives in ChatPage.
class StudyModePage extends StatefulWidget {
  const StudyModePage({super.key, required this.controller});

  final AppController controller;

  @override
  State<StudyModePage> createState() => _StudyModePageState();
}

class _StudyModePageState extends State<StudyModePage> {
  bool _busy = false;

  AppController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.addListener(_onChanged);
    if (!controller.studyAvailable && controller.connected) {
      controller.refreshStudyCapabilities();
    }
  }

  @override
  void dispose() {
    controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _start() async {
    if (_busy || !controller.studyAvailable) return;
    final selection = await showWorkspacePicker(
      context,
      controller,
      title: '选择学习工作区',
      studyOnly: true,
    );
    if (selection == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final id = await controller.enterStudy(
        workspaceId: selection.workspace.id,
      );
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatPage(
            controller: controller,
            sessionId: id,
            title: '新学习会话',
            workspaceLabel: selection.workspace.name,
          ),
        ),
      );
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('进入学习模式失败：$exception')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final available = controller.studyAvailable;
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
                    '学习模式',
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
                  Container(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.school_outlined,
                              size: 22,
                              color: palette.text,
                            ),
                            const SizedBox(width: 10),
                            Text(
                              '诊断式评分与追问',
                              style: TextStyle(
                                color: palette.text,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '先判断错在哪一步、为什么这一步不合法，再让你自己补上缺失的推理。'
                          '需要检验时才会追问；答错会换一个更小的问题继续问。',
                          style: TextStyle(
                            color: palette.muted,
                            fontSize: 13,
                            height: 1.7,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: available ? palette.text : palette.faint,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            available
                                ? '学习模式已就绪 · 可叠加在任意 Agent 预设上'
                                : '学习模式插件未启用 · 请确认网关与运行时已更新',
                            style: TextStyle(
                              color: available ? palette.text : palette.muted,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.inverse,
                        foregroundColor: palette.onInverse,
                        disabledBackgroundColor: palette.surfaceMuted,
                        disabledForegroundColor: palette.faint,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: available && !_busy ? _start : null,
                      child: _busy
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: palette.onInverse,
                              ),
                            )
                          : const Text('开始学习'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '进入后会先选择工作区；学习模式在会话内可随时退出。',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: palette.faint, fontSize: 11.5),
                  ),
                  const SizedBox(height: 26),
                  Container(
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: SwitchListTile(
                      value: controller.studyDefaultOnNewSession,
                      onChanged: available
                          ? (value) => controller.setStudyDefault(value)
                          : null,
                      title: Text(
                        '新会话默认进入学习模式',
                        style: TextStyle(color: palette.text, fontSize: 15),
                      ),
                      subtitle: Text(
                        '关闭后仍可在新建会话时手动选择「学习」',
                        style: TextStyle(
                          color: palette.muted,
                          fontSize: 11.5,
                          height: 1.4,
                        ),
                      ),
                      activeTrackColor: palette.text,
                      inactiveTrackColor: palette.hairline,
                      activeThumbColor: palette.onInverse,
                      contentPadding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                    ),
                  ),
                  const SizedBox(height: 26),
                  Row(
                    children: [
                      Text(
                        '课程',
                        style: TextStyle(
                          color: palette.muted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: available ? _newCourse : null,
                        child: const Text('新建课程'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  if (controller.studyCourses.isEmpty)
                    _emptyCourses(palette)
                  else
                    for (final course in controller.studyCourses)
                      _courseCard(palette, course),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyCourses(AppPalette palette) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        '还没有课程。新建课程后，评分规则会保存在该课程的工作区，进入时自动加载。',
        style: TextStyle(color: palette.muted, fontSize: 12, height: 1.55),
      ),
    );
  }

  Widget _courseCard(AppPalette palette, StudyCourse course) {
    final workspace = controller.workspaceForCourse(course);
    final preview = _rubricPreview(course);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _busy ? null : () => _editCourse(course),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 8, 11),
          child: Row(
            children: [
              Icon(Icons.menu_book_outlined, size: 19, color: palette.muted),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      course.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      workspace?.name ?? '工作区已移除',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: palette.muted, fontSize: 11.5),
                    ),
                    if (preview.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        preview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.faint, fontSize: 10.5),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              TextButton(
                onPressed: _busy || !available
                    ? null
                    : () => _enterCourse(course),
                child: const Text('进入'),
              ),
              Icon(Icons.chevron_right_rounded, color: palette.faint, size: 20),
            ],
          ),
        ),
      ),
    );
  }

  String _rubricPreview(StudyCourse course) {
    for (final line in course.rubric.split('\n')) {
      final text = line.trim();
      if (text.isEmpty) continue;
      return text.replaceFirst(RegExp(r'^#\s*'), '');
    }
    return '';
  }

  bool get available => controller.studyAvailable;

  Future<void> _newCourse() async {
    await Navigator.of(context).push<StudyCourse>(
      MaterialPageRoute(
        builder: (_) => StudyCoursePage(controller: controller),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _editCourse(StudyCourse course) async {
    await Navigator.of(context).push<StudyCourse>(
      MaterialPageRoute(
        builder: (_) =>
            StudyCoursePage(controller: controller, course: course),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _enterCourse(StudyCourse course) async {
    if (_busy || !available) return;
    final workspace = controller.workspaceForCourse(course);
    if (workspace == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('课程工作区已被移除，请编辑课程重新选择')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await controller.enterStudyCourse(course);
      if (!mounted) return;
      if (!result.rubricWritten) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('评分规则未写入工作区；Agent 可能退回通用规则'),
          ),
        );
      }
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatPage(
            controller: controller,
            sessionId: result.sessionId,
            title: course.name,
            workspaceLabel: workspace.name,
          ),
        ),
      );
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('进入课程失败：$exception')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
