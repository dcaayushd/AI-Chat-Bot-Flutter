import 'package:chatbotapp/models/source_links.dart';
import 'package:chatbotapp/utilities/app_snackbar.dart';
import 'package:chatbotapp/utilities/chat_error_formatter.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class SourceLinksDialog extends StatefulWidget {
  const SourceLinksDialog({super.key, required this.links});

  final List<String> links;

  @override
  State<SourceLinksDialog> createState() => _SourceLinksDialogState();
}

class _SourceLinksDialogState extends State<SourceLinksDialog> {
  late final _text = TextEditingController(text: widget.links.join('\n'));
  String? _error;

  void _save() {
    try {
      final links = SourceLinks.validate(_text.text.split(RegExp(r'[\r\n]+')));
      Navigator.of(context).pop(links);
    } on ChatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Source links'),
    scrollable: true,
    content: SizedBox(
      width: 480,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Gemini can read these public pages and PDFs when you send your message. Enter up to four links, one per line.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _text,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.multiline,
            minLines: 2,
            maxLines: SourceLinks.maxCount,
            maxLength: (SourceLinks.maxUrlLength + 1) * SourceLinks.maxCount,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              labelText: 'Links',
              hintText: 'https://example.com/report',
              alignLabelWithHint: true,
              counterText: '',
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Use links')),
    ],
  );
}

class MessageSourceLinks extends StatelessWidget {
  const MessageSourceLinks({super.key, required this.links});

  final List<String> links;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    children: [
      for (final link in links)
        ActionChip(
          avatar: const Icon(Icons.link_rounded, size: 17),
          tooltip: 'Copy $link',
          label: Text(
            Uri.parse(link).host,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onPressed: () => copySourceLink(context, link),
        ),
    ],
  );
}

Future<void> copySourceLink(BuildContext context, String link) async {
  var message = 'Link copied';
  try {
    await Clipboard.setData(ClipboardData(text: link));
  } catch (_) {
    message = 'Could not copy the link.';
  }
  if (context.mounted) {
    showAppSnackBar(context, message, bottomOffset: 78);
  }
}
