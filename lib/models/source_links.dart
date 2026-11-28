import 'package:chatbotapp/utilities/chat_error_formatter.dart';

abstract final class SourceLinks {
  static const maxCount = 4;
  static const maxUrlLength = 2048;
  static final _invalidCharacters = RegExp(r'[\x00-\x20\x7f\\]');

  static Uri? tryParse(String value) {
    final text = value.trim();
    if (text.length > maxUrlLength || _invalidCharacters.hasMatch(text)) {
      return null;
    }
    final url = Uri.tryParse(text);
    if (url == null ||
        (url.scheme != 'https' && url.scheme != 'http') ||
        url.host.isEmpty ||
        url.authority.contains('@')) {
      return null;
    }
    final normalized = url.removeFragment().normalizePath();
    final canonical = normalized.path.isEmpty
        ? normalized.replace(path: '/')
        : normalized;
    return canonical.toString().length <= maxUrlLength ? canonical : null;
  }

  static List<String> validate(Iterable<String> values) {
    final links = <String>{};
    for (final value in values) {
      if (value.trim().isEmpty) continue;
      final link = tryParse(value);
      if (link == null) {
        throw const ChatException(
          'Enter full http or https links without embedded credentials.',
        );
      }
      links.add(link.toString());
      if (links.length > maxCount) {
        throw const ChatException('Add up to four source links.');
      }
    }
    return List.unmodifiable(links);
  }

  static List<String> fromStorage(Object? value) => value is List
      ? value
            .take(maxCount)
            .whereType<String>()
            .map(tryParse)
            .nonNulls
            .map((url) => url.toString())
            .toSet()
            .toList()
      : const [];
}
