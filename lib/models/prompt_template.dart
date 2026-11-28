import 'package:chatbotapp/constants/constants.dart';
import 'package:chatbotapp/utilities/chat_error_formatter.dart';

class PromptTemplate {
  const PromptTemplate._(this.id, this.name, this.body, this.fields);

  factory PromptTemplate({
    required String id,
    required String name,
    required String body,
  }) {
    final title = name.trim();
    final text = body.trim();
    if (title.isEmpty || title.length > maxNameLength) {
      throw const ChatException('Enter a name of up to 80 characters.');
    }
    if (text.isEmpty || text.length > Constants.maxPromptLength) {
      throw const ChatException('Enter a prompt of up to 24,000 characters.');
    }
    final fields = <String>{
      for (final match in _placeholder.allMatches(text))
        if (match[1] == null) match[2]!,
    };
    if (fields.length > maxFields) {
      throw const ChatException('Use up to eight different fill-in fields.');
    }
    return PromptTemplate._(id, title, text, List.unmodifiable(fields));
  }

  static const maxFields = 8;
  static const maxNameLength = 80;
  static final _placeholder = RegExp(
    r'(\\)?\{\{[ \t]*([a-zA-Z][a-zA-Z0-9_]{0,31})[ \t]*\}\}',
  );

  final String id;
  final String name;
  final String body;
  final List<String> fields;

  static PromptTemplate? tryFromMap(String id, Object? value) {
    if (value case {'name': final String name, 'body': final String body}) {
      try {
        return PromptTemplate(id: id, name: name, body: body);
      } on ChatException {
        return null;
      }
    }
    return null;
  }

  Map<String, String> toMap() => {'name': name, 'body': body};

  String render(Map<String, String> values) {
    final fieldsValues = {
      for (final field in fields) field: values[field]?.trim() ?? '',
    };
    if (fieldsValues.values.any((value) => value.isEmpty)) {
      throw const ChatException('Fill in each field.');
    }
    final prompt = StringBuffer();
    var offset = 0;
    const tooLong = ChatException(
      'The filled prompt exceeds 24,000 characters.',
    );
    for (final match in _placeholder.allMatches(body)) {
      final replacement = match[1] == null
          ? fieldsValues[match[2]]!
          : match[0]!.substring(1);
      if (prompt.length + match.start - offset + replacement.length >
          Constants.maxPromptLength) {
        throw tooLong;
      }
      prompt
        ..write(body.substring(offset, match.start))
        ..write(replacement);
      offset = match.end;
    }
    if (prompt.length + body.length - offset > Constants.maxPromptLength) {
      throw tooLong;
    }
    prompt.write(body.substring(offset));
    return prompt.toString();
  }
}
