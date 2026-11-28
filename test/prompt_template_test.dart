import 'package:chatbotapp/models/prompt_template.dart';
import 'package:chatbotapp/utilities/chat_error_formatter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fills named fields once and preserves escaped placeholders', () {
    final template = PromptTemplate(
      id: 'report',
      name: ' Report ',
      body: r'Compare {{topic}} with {{baseline}}. Cite {{ topic }} and keep \{{literal}}.',
    );
    expect(template.name, 'Report');
    expect(template.fields, ['topic', 'baseline']);
    expect(
      template.render({'topic': ' Flutter ', 'baseline': '{{topic}}'}),
      'Compare Flutter with {{topic}}. Cite Flutter and keep {{literal}}.',
    );
    expect(
      () => template.render({'topic': 'Flutter'}),
      throwsA(isA<ChatException>()),
    );
  });

  test('bounds the expanded prompt when one field is used repeatedly', () {
    final template = PromptTemplate(
      id: 'repeated',
      name: 'Repeated',
      body: '{{value}} {{value}}',
    );
    expect(
      () => template.render({'value': 'a' * 12000}),
      throwsA(isA<ChatException>()),
    );
    expect(template.render({'value': 'a' * 11999}), hasLength(23999));
  });
}
