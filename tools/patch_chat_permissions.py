from pathlib import Path

p = Path(r'G:/dsh-harness-mobile-work/app/lib/features/chat/chat_page.dart')
s = p.read_text(encoding='utf-8')
old = """  Future<void> _refreshUsage() async {
    try {
      final projections = await _client.projections(widget.sessionId);
      if (mounted) setState(() => _usageData = projections);
    } catch (_) {
      // Usage is optional; keep the last known projection.
    }
  }
"""
new = """  Future<void> _refreshUsage() async {
    try {
      final projections = await _client.projections(widget.sessionId);
      final values = _mapOf(projections['values']) ?? projections;
      if (mounted) setState(() => _usageData = values);
    } catch (_) {
      // Usage is optional; keep the last known projection.
    }
  }
"""
assert old in s
s = s.replace(old, new)

marker = """  Future<void> _showModelPicker() async {
"""
assert marker in s
methods = """  bool get _autoPresetAvailable {
    final catalog = _mapOf(_permissionData?['catalog']);
    final options = catalog?['options'];
    return options is List &&
        options.any((item) => item is Map && item['value'] == 'auto');
  }

  Future<void> _showPermissionSheet() async {
    await _refreshPermission();
    if (!mounted) return;
    final current = _permissionMode;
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
                padding: const EdgeInsets.fromLTRB(24, 4, 24, 6),
                child: Text(
                  '权限模式',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(
                  '控制 Agent 编辑文件与执行命令前的确认方式。',
                  style: TextStyle(color: palette.muted, fontSize: 12),
                ),
              ),
              for (final option in _permissionOptions)
                InkWell(
                  onTap: () => Navigator.of(sheetContext).pop(option.id),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: option.id == current
                                ? palette.inverse
                                : palette.surfaceMuted,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            option.icon,
                            size: 20,
                            color: option.id == current
                                ? palette.onInverse
                                : palette.muted,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                option.label,
                                style: TextStyle(
                                  color: palette.text,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                option.description,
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
                          option.id == current
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          size: 20,
                          color: option.id == current
                              ? palette.text
                              : palette.faint,
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (selection == null || !mounted) return;
    await _applyPermissionMode(selection);
  }

  Future<void> _applyPermissionMode(String mode) async {
    if (_permissionBusy) return;
    setState(() => _permissionBusy = true);
    var fallback = false;
    try {
      switch (mode) {
        case 'plan':
          await _client.setPermission(
            widget.sessionId,
            preset: 'read-only',
            planMode: true,
          );
        case 'confirm':
          await _client.setPermission(
            widget.sessionId,
            preset: 'workspace-write',
            planMode: false,
          );
        case 'auto':
          if (_autoPresetAvailable) {
            await _client.setPermission(
              widget.sessionId,
              preset: 'auto',
              planMode: false,
            );
          } else {
            await _client.setPermission(
              widget.sessionId,
              preset: 'workspace-write',
              planMode: false,
            );
            fallback = true;
          }
        case 'full':
          await _client.setPermission(
            widget.sessionId,
            preset: 'danger-full-access',
            planMode: false,
          );
      }
      await _refreshPermission();
      await _refreshUsage();
      if (!mounted) return;
      final label = _permissionOptions
          .firstWhere((item) => item.id == mode)
          .label;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            fallback
                ? '当前运行时未提供自动风险审查，已切换到变更前确认'
                : '已切换为「$label」',
          ),
        ),
      );
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('切换权限模式失败：$exception')));
    } finally {
      if (mounted) setState(() => _permissionBusy = false);
    }
  }

  List<_PermissionOption> get _permissionOptions => const [
    _PermissionOption(
      id: 'plan',
      label: '计划模式',
      description: '编辑前先出计划',
      icon: Icons.map_outlined,
    ),
    _PermissionOption(
      id: 'confirm',
      label: '变更前确认',
      description: '改文件前先问我',
      icon: Icons.verified_user_outlined,
    ),
    _PermissionOption(
      id: 'auto',
      label: '自主模式',
      description: '在有风险时询问',
      icon: Icons.auto_awesome_outlined,
    ),
    _PermissionOption(
      id: 'full',
      label: '完全访问',
      description: '减少确认次数',
      icon: Icons.lock_open_rounded,
    ),
  ];

  Future<void> _showUsageCard() async {
    Map<String, dynamic>? values;
    try {
      final raw = await _client.projections(widget.sessionId);
      values = _mapOf(raw['values']) ?? raw;
      if (mounted) setState(() => _usageData = values);
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('读取用量失败：$exception')));
      return;
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _UsageCardSheet(values: values!),
    );
  }

"""
s = s.replace(marker, methods + marker)

old_turn = """      _updateStatus();
    }
  }

  Future<void> _send() async {
"""
new_turn = """      _updateStatus();
      unawaited(_refreshUsage());
    }
  }

  Future<void> _send() async {
"""
assert old_turn in s
s = s.replace(old_turn, new_turn)
p.write_text(s, encoding='utf-8')
print('permission and usage methods added')
