from pathlib import Path

p = Path(r'G:/dsh-harness-mobile-work/app/lib/features/chat/chat_page.dart')
s = p.read_text(encoding='utf-8')
s = s.replace(
    "  Map<String, dynamic>? _permissionData;\n  Map<String, dynamic>? _usageData;\n  bool _permissionBusy = false;\n",
    "  Map<String, dynamic>? _permissionData;\n  Map<String, dynamic>? _usageData;\n  Map<String, dynamic>? _agentPresetData;\n  bool _permissionBusy = false;\n  bool _agentPresetBusy = false;\n",
)
s = s.replace(
    "    unawaited(_refreshPermission());\n    unawaited(_refreshUsage());\n",
    "    unawaited(_refreshPermission());\n    unawaited(_refreshUsage());\n    unawaited(_refreshAgentPresets());\n",
)
old = "  Map<String, dynamic>? _mapOf(Object? value) {\n"
new = '''  Future<void> _refreshAgentPresets() async {
    try {
      final data = await _client.agentPresets(widget.sessionId);
      if (mounted) setState(() => _agentPresetData = data);
    } catch (_) {
      // Older gateways do not expose the preset roster.
    }
  }

  String get _agentPresetId {
    final current = _agentPresetData?['current']?.toString();
    if (current != null && current.isNotEmpty) return current;
    for (final row in _agentPresetRows) {
      if (row['isDefault'] == true) return row['id']?.toString() ?? 'standard';
    }
    return 'standard';
  }

  bool get _agentPresetLocked => _agentPresetData?['locked'] == true;

  String _presetLabel(String id, [Map<String, dynamic>? row]) {
    final published = row?['name']?.toString();
    if (published != null && published.trim().isNotEmpty) return published;
    return switch (id) {
      'standard' => '标准',
      'minimal' => '极简',
      'ptc' => 'PTC',
      'cordis' => 'Cordis',
      _ => id,
    };
  }

  String _presetDescription(String id, [Map<String, dynamic>? row]) {
    final published = row?['description']?.toString();
    if (published != null && published.trim().isNotEmpty) return published;
    return switch (id) {
      'standard' => '完整工具、技能与子 Agent',
      'minimal' => '只读优先，轻量工具',
      'ptc' => '并行工具调用与工作流',
      'cordis' => '插件、技能与运行时编排',
      _ => 'DSH Agent 预设',
    };
  }

  IconData _presetIcon(String id) => switch (id) {
    'standard' => Icons.widgets_outlined,
    'minimal' => Icons.filter_none_rounded,
    'ptc' => Icons.account_tree_outlined,
    'cordis' => Icons.hub_outlined,
    _ => Icons.tune_rounded,
  };

  List<Map<String, dynamic>> get _agentPresetRows {
    final raw = _agentPresetData?['presets'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>())
        .toList();
  }

  Map<String, dynamic>? _presetRow(String id) {
    for (final row in _agentPresetRows) {
      if (row['id']?.toString() == id) return row;
    }
    return null;
  }

  Map<String, dynamic>? _mapOf(Object? value) {
'''
assert old in s
s = s.replace(old, new)
old2 = """                children: [
                  _modeChip(palette),
                  const Spacer(),
                  if (_contextPercent != null) _usageChip(palette),
                ],
"""
new2 = """                children: [
                  _modeChip(palette),
                  const SizedBox(width: 6),
                  _agentPresetChip(palette),
                  const Spacer(),
                  if (_contextPercent != null) _usageChip(palette),
                ],
"""
assert old2 in s
s = s.replace(old2, new2)
old3 = "  Widget _usageChip(AppPalette palette) {\n"
new3 = '''  Widget _agentPresetChip(AppPalette palette) {
    final id = _agentPresetId;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _agentPresetBusy ? null : _showAgentPresetSheet,
        child: Container(
          padding: const EdgeInsets.fromLTRB(9, 5, 7, 5),
          decoration: BoxDecoration(
            border: Border.all(color: palette.hairline),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_presetIcon(id), size: 14, color: palette.muted),
              const SizedBox(width: 5),
              Text(
                _presetLabel(id, _presetRow(id)),
                style: TextStyle(
                  color: palette.text,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.expand_more_rounded, size: 14, color: palette.faint),
            ],
          ),
        ),
      ),
    );
  }

  Widget _usageChip(AppPalette palette) {
'''
assert old3 in s
s = s.replace(old3, new3)
marker = "  Future<void> _showPermissionSheet() async {\n"
assert marker in s
methods = '''  Future<void> _showAgentPresetSheet() async {
    await _refreshAgentPresets();
    if (!mounted) return;
    final rows = _agentPresetRows;
    if (rows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前运行时没有可用的 Agent 预设')),
      );
      return;
    }
    final current = _agentPresetId;
    final locked = _agentPresetLocked;
    final selection = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        final palette = sheetContext.palette;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 4, 24, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Agent 预设',
                        style: TextStyle(
                          color: palette.text,
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (locked)
                      Text(
                        '会话已开始',
                        style: TextStyle(color: palette.faint, fontSize: 11),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(
                  locked
                      ? 'DSH 只允许在首轮开始前切换 Agent 预设；新建会话后可重新选择。'
                      : '选择这个会话使用的 DSH Agent 组合。',
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ),
              for (final row in rows)
                _agentPresetRow(
                  palette,
                  row,
                  selected: row['id']?.toString() == current,
                  locked: locked,
                  onTap: () => Navigator.of(sheetContext).pop(row['id']?.toString()),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (selection == null || !mounted) return;
    if (locked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('会话已开始，无法切换 Agent 预设；请新建会话')),
      );
      return;
    }
    await _applyAgentPreset(selection);
  }

  Widget _agentPresetRow(
    AppPalette palette,
    Map<String, dynamic> row, {
    required bool selected,
    required bool locked,
    required VoidCallback onTap,
  }) {
    final id = row['id']?.toString() ?? 'standard';
    final broken = row['broken'] != null;
    return InkWell(
      onTap: onTap,
      child: Opacity(
        opacity: broken ? 0.45 : 1,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 11, 22, 11),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: selected ? palette.inverse : palette.surfaceMuted,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  _presetIcon(id),
                  size: 20,
                  color: selected ? palette.onInverse : palette.muted,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          _presetLabel(id, row),
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (row['isDefault'] == true) ...[
                          const SizedBox(width: 7),
                          Text(
                            '默认',
                            style: TextStyle(color: palette.faint, fontSize: 10),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      broken ? '该预设当前不可用' : _presetDescription(id, row),
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : locked
                    ? Icons.lock_outline_rounded
                    : Icons.circle_outlined,
                size: 20,
                color: selected ? palette.text : palette.faint,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _applyAgentPreset(String id) async {
    if (_agentPresetBusy) return;
    setState(() => _agentPresetBusy = true);
    try {
      await _client.selectAgentPreset(widget.sessionId, id);
      await _refreshAgentPresets();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已切换 Agent 预设：${_presetLabel(id, _presetRow(id))}',
          ),
        ),
      );
    } catch (exception) {
      if (!mounted) return;
      final message = exception.toString();
      final locked = message.contains('locked') ||
          message.contains('already started') ||
          message.contains('会话已开始');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            locked
                ? '会话已开始，无法切换 Agent 预设；请新建会话'
                : '切换 Agent 预设失败：$exception',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _agentPresetBusy = false);
    }
  }

'''
s = s.replace(marker, methods + marker)
old4 = """              SheetAction(
                icon: Icons.tune_rounded,
                label: '模型与推理强度',
"""
new4 = """              SheetAction(
                icon: Icons.hub_outlined,
                label: 'Agent 预设',
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _showAgentPresetSheet();
                },
              ),
              SheetAction(
                icon: Icons.tune_rounded,
                label: '模型与推理强度',
"""
assert old4 in s
s = s.replace(old4, new4)
old5 = """      if (mounted) {
        setState(() {
          _running = true;
          _waitingForAssistant = true;
"""
new5 = """      unawaited(_refreshAgentPresets());
      if (mounted) {
        setState(() {
          _running = true;
          _waitingForAssistant = true;
"""
assert old5 in s
s = s.replace(old5, new5)
p.write_text(s, encoding='utf-8')
print('agent preset UI added')
