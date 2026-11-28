import 'package:chatbotapp/constants/constants.dart';
import 'package:chatbotapp/models/prompt_template.dart';
import 'package:chatbotapp/utilities/chat_error_formatter.dart';
import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';

class PromptLibrary {
  static const _uuid = Uuid();

  Box<Map> get _box => Hive.box<Map>(Constants.promptTemplatesBox);

  List<PromptTemplate> list() {
    final box = _box;
    return box.keys
        .whereType<String>()
        .map((id) => PromptTemplate.tryFromMap(id, box.get(id)))
        .nonNulls
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Future<void> save({
    String? id,
    required String name,
    required String body,
  }) async {
    final box = _box;
    if (id != null && !box.containsKey(id)) {
      throw const ChatException('This template is no longer available.');
    }
    final template = PromptTemplate(
      id: id ?? _uuid.v4(),
      name: name,
      body: body,
    );
    await box.put(template.id, template.toMap());
  }

  Future<void> delete(String id) => _box.delete(id);
}
