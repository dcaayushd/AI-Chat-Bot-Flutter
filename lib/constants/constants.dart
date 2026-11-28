class Constants {
  static const String appName = 'AI Chatbot';
  static const String appTitle = 'AI Chatbot';
  static const String chatHistoryBox = 'chat_history';
  static const String userBox = 'user_box';
  static const String settingsBox = 'settings';

  static const String chatMessagesBox = 'chat_messages_';
  static const String chatImagesBox = 'chat_images';
  static const String chatDraftsBox = 'chat_drafts';
  static const String chatProjectsBox = 'chat_projects';
  static const String promptTemplatesBox = 'prompt_templates';
  static const maxPromptLength = 24000;

  static const String geminiDB = 'gemini.db';
  static const String geminiModel = 'gemini-3.5-flash-lite';
  static const String assistantSystemInstruction =
      'You are AI Chatbot, a helpful assistant. Give clear, accurate, and concise answers. '
      'Use Markdown when it improves readability. State uncertainty when evidence is limited. '
      'Ask a focused clarifying question when essential details are missing.';
}
