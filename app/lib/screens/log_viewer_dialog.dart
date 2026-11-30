import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_log.dart';
import '../theme.dart';

Future<void> showLogViewer(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const LogViewerDialog(),
  );
}

class LogViewerDialog extends StatefulWidget {
  const LogViewerDialog({super.key});

  @override
  State<LogViewerDialog> createState() => _LogViewerDialogState();
}

class _LogViewerDialogState extends State<LogViewerDialog> {
  String? _log;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    setState(() => _log = AppLog.readCombined());
  }

  Future<void> _copy() async {
    final log = _log;
    if (log == null || log.trim().isEmpty) {
      _showMessage('Лог пока пуст');
      return;
    }
    await Clipboard.setData(ClipboardData(text: log));
    if (!mounted) return;
    _showMessage('Лог скопирован');
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = size.width.clamp(320.0, 760.0).toDouble();
    final height = size.height.clamp(360.0, 640.0).toDouble();

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: kSidebar,
      child: SizedBox(
        width: width,
        height: height,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Лог ошибок',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Обновить',
                    onPressed: _refresh,
                    icon: const Icon(Icons.refresh),
                  ),
                  IconButton(
                    tooltip: 'Закрыть',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              if (AppLog.path != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    AppLog.path!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: kTextMuted),
                  ),
                ),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: kRail,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      _log == null || _log!.trim().isEmpty
                          ? 'Лог пока пуст'
                          : _log!,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _copy,
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Копировать'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () {
                      AppLog.clear();
                      _refresh();
                    },
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Очистить'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
