import 'package:chatbotapp/models/reply_report.dart';
import 'package:chatbotapp/widgets/chat/source_link_controls.dart';
import 'package:material_ui/material_ui.dart';

class ReplyDetailsButton extends StatelessWidget {
  const ReplyDetailsButton({super.key, required this.reports});

  final List<ReplyReport> reports;

  @override
  Widget build(BuildContext context) {
    if (reports.isEmpty) return const SizedBox.shrink();

    void showDetails() => showDialog<void>(
      context: context,
      builder: (context) => _ReplyDetailsDialog(reports: reports),
    );

    if (reports.any((report) => report.sources.isNotEmpty)) {
      return TextButton.icon(
        onPressed: showDetails,
        icon: const Icon(Icons.link_rounded, size: 18),
        label: const Text('Sources and details'),
      );
    }
    return IconButton(
      onPressed: showDetails,
      tooltip: 'Reply details',
      icon: const Icon(Icons.info_outline_rounded, size: 19),
    );
  }
}

class _ReplyDetailsDialog extends StatelessWidget {
  const _ReplyDetailsDialog({required this.reports});

  final List<ReplyReport> reports;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    return AlertDialog(
      title: const Text('Reply details'),
      scrollable: true,
      content: SizedBox(
        width: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, report) in reports.reversed.indexed) ...[
              if (index > 0) const Divider(height: 28),
              if (reports.length > 1)
                Text(
                  index == 0
                      ? 'Latest request'
                      : 'Earlier request ${reports.length - index}',
                  style: theme.textTheme.labelLarge,
                ),
              Text(
                report.model,
                style: theme.textTheme.titleMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Text(
                'Response time ${(report.elapsedMilliseconds / 1000).toStringAsFixed(2)} s',
                style: theme.textTheme.bodyMedium,
              ),
              if (report.tokens.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text('Reported tokens', style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    for (final metric in ReplyTokenMetric.values)
                      if (report.tokens[metric] case final count?)
                        Text(
                          '${metric.label} ${localizations.formatDecimal(count)}',
                        ),
                  ],
                ),
              ],
              if (report.sources.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text('Source retrieval', style: theme.textTheme.labelLarge),
                for (final source in report.sources)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Icon(switch (source.status) {
                      SourceRetrievalStatus.retrieved =>
                        Icons.check_circle_outline_rounded,
                      SourceRetrievalStatus.unreported =>
                        Icons.help_outline_rounded,
                      _ => Icons.error_outline_rounded,
                    }, size: 20),
                    title: Text(
                      source.url,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(source.status.label),
                    trailing: IconButton(
                      tooltip: 'Copy source link',
                      onPressed: () => copySourceLink(context, source.url),
                      icon: const Icon(Icons.content_copy_rounded, size: 17),
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
