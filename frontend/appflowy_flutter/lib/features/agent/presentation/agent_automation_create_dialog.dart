import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';

enum AutomationCreationMode { assistant, manual }

class AgentAutomationCreateDialog extends StatefulWidget {
  const AgentAutomationCreateDialog({super.key});

  @override
  State<AgentAutomationCreateDialog> createState() =>
      _AgentAutomationCreateDialogState();
}

class _AgentAutomationCreateDialogState
    extends State<AgentAutomationCreateDialog> {
  final description = TextEditingController();

  @override
  void dispose() {
    description.dispose();
    super.dispose();
  }

  void _finish(AutomationCreationMode mode) =>
      Navigator.pop(context, (mode, description.text.trim()));

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      backgroundColor: theme.surfaceColorScheme.primary,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 12, 0),
                child: Row(
                  children: [
                    Icon(Icons.auto_awesome_outlined,
                        size: 18, color: theme.textColorScheme.secondary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text('用助手创建',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700)),
                    ),
                    AFIconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '告诉助手要做什么、何时运行。助手会整理计划，等你确认后再创建。',
                      style: TextStyle(color: theme.textColorScheme.secondary),
                    ),
                    const SizedBox(height: 22),
                    const Text('自动化描述'),
                    const SizedBox(height: 8),
                    TextField(
                      controller: description,
                      maxLines: 4,
                      maxLength: 2000,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: '例如：每周五下午 5 点汇总产品笔记本周的更新，列出重点变化。',
                        border: const OutlineInputBorder(),
                        enabledBorder: OutlineInputBorder(
                          borderSide: BorderSide(
                              color: theme.borderColorScheme.primary),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: theme.borderColorScheme.primary),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    AFOutlinedTextButton.normal(
                      text: '手动配置',
                      onTap: () => _finish(AutomationCreationMode.manual),
                    ),
                    AFFilledTextButton.primary(
                      text: '交给助手',
                      disabled: description.text.trim().isEmpty,
                      onTap: () => _finish(AutomationCreationMode.assistant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
