import 'package:chatbotapp/models/source_links.dart';

enum ReplyTokenMetric {
  input('promptTokenCount', 'Input'),
  output('candidatesTokenCount', 'Output'),
  thinking('thoughtsTokenCount', 'Thinking'),
  tools('toolUsePromptTokenCount', 'Tool input'),
  total('totalTokenCount', 'Total');

  const ReplyTokenMetric(this.key, this.label);

  final String key;
  final String label;

  static Map<ReplyTokenMetric, int> read(Object? value) => value is Map
      ? {
          for (final metric in values)
            if (value[metric.key] case final int count
                when count >= 0 && count <= 0x7fffffff)
              metric: count,
        }
      : const {};
}

enum SourceRetrievalStatus {
  retrieved('Retrieved'),
  unavailable('Unavailable'),
  paywalled('Paywalled'),
  blocked('Blocked'),
  unreported('No status reported');

  const SourceRetrievalStatus(this.label);

  final String label;
}

class SourceRetrieval {
  const SourceRetrieval(this.url, this.status);

  final String url;
  final SourceRetrievalStatus status;

  static SourceRetrieval? tryFromMap(Map map) {
    if (map['url'] case final String text) {
      final url = SourceLinks.tryParse(text);
      if (url != null) {
        final status = SourceRetrievalStatus.values.firstWhere(
          (status) => status.name == map['status'],
          orElse: () => SourceRetrievalStatus.unreported,
        );
        return SourceRetrieval(url.toString(), status);
      }
    }
    return null;
  }

  Map<String, String> toMap() => {'url': url, 'status': status.name};
}

class ReplyReport {
  ReplyReport({
    required this.model,
    required this.elapsedMilliseconds,
    required Map<ReplyTokenMetric, int> tokens,
    required Iterable<SourceRetrieval> sources,
  }) : tokens = Map.unmodifiable(tokens),
       sources = List.unmodifiable(sources.take(maxSources));

  static const maxSources = SourceLinks.maxCount * 2;
  static const maxReports = 8;
  static final _modelPattern = RegExp(r'^[a-zA-Z0-9._/-]+$');

  final String model;
  final int elapsedMilliseconds;
  final Map<ReplyTokenMetric, int> tokens;
  final List<SourceRetrieval> sources;

  static String? readModel(Object? value) =>
      value is String && value.length <= 128 && _modelPattern.hasMatch(value)
      ? value
      : null;

  static ReplyReport? tryFromMap(Map map) {
    final model = readModel(map['model']);
    final elapsed = map['elapsedMs'];
    if (model == null || elapsed is! int || elapsed < 0) return null;
    return ReplyReport(
      model: model,
      elapsedMilliseconds: elapsed,
      tokens: ReplyTokenMetric.read(map['tokens']),
      sources: switch (map['sources']) {
        final List values =>
          values
              .take(maxSources)
              .whereType<Map>()
              .map(SourceRetrieval.tryFromMap)
              .nonNulls,
        _ => const [],
      },
    );
  }

  static List<ReplyReport> fromStorage(Object? value) => value is List
      ? List.unmodifiable(
          value.take(maxReports).whereType<Map>().map(tryFromMap).nonNulls,
        )
      : const [];

  Map<String, Object> toMap() => {
    'model': model,
    'elapsedMs': elapsedMilliseconds,
    if (tokens.isNotEmpty)
      'tokens': {
        for (final entry in tokens.entries) entry.key.key: entry.value,
      },
    if (sources.isNotEmpty)
      'sources': sources.map((source) => source.toMap()).toList(),
  };
}
