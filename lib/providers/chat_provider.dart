import 'dart:async';
import 'dart:collection';

import 'package:chatbotapp/apis/gemini_client.dart';
import 'package:chatbotapp/apis/gemini_config.dart';
import 'package:chatbotapp/apis/gemini_context.dart';
import 'package:chatbotapp/constants/constants.dart';
import 'package:chatbotapp/hive/chat_draft_store.dart';
import 'package:chatbotapp/hive/chat_history.dart';
import 'package:chatbotapp/hive/chat_repository.dart';
import 'package:chatbotapp/hive/project_repository.dart';
import 'package:chatbotapp/models/chat_archive.dart';
import 'package:chatbotapp/models/chat_attachment.dart';
import 'package:chatbotapp/models/chat_document.dart';
import 'package:chatbotapp/models/chat_image.dart';
import 'package:chatbotapp/models/chat_mode.dart';
import 'package:chatbotapp/models/chat_options.dart';
import 'package:chatbotapp/models/chat_project.dart';
import 'package:chatbotapp/models/message.dart';
import 'package:chatbotapp/models/reply_bookmark.dart';
import 'package:chatbotapp/models/reply_report.dart';
import 'package:chatbotapp/models/source_links.dart';
import 'package:chatbotapp/utilities/chat_error_formatter.dart';
import 'package:chatbotapp/utilities/chat_transcript.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

class ChatProvider extends ChangeNotifier {
  ChatProvider({
    GeminiClient? gemini,
    ChatRepository? repository,
    bool Function()? shouldSaveHistory,
    String? developmentKey,
  }) : _gemini = gemini ?? GeminiClient(),
       _repository = repository ?? ChatRepository(),
       _shouldSaveHistory = shouldSaveHistory ?? _alwaysSave,
       _developmentKey = developmentKey == null
           ? GeminiConfig.developmentKey
           : (GeminiConfig.normalizeKey(developmentKey) ?? '');

  static const maxPromptLength = Constants.maxPromptLength;
  static const _maxContinuationLength = 12000;
  static const _streamUpdateInterval = Duration(milliseconds: 50);
  static const _uuid = Uuid();

  final GeminiClient _gemini;
  final ChatRepository _repository;
  final bool Function() _shouldSaveHistory;
  final String _developmentKey;
  final _projects = ProjectRepository();
  late final _drafts = ChatDraftStore(onWriteStatusChanged: _notify);

  final List<Message> _messages = [];
  final Map<String, ChatAttachment> _sessionAttachments = {};
  _Reply? _reply;
  String _sessionKey = '';
  String _chatId = '';
  String? _projectId;
  int _projectRevision = 0;
  String? _title;
  String? _generationError;
  String? _storageError;
  bool _retryContinuation = false;
  ChatMode _mode = ChatMode.general;
  ChatOptions _options = const ChatOptions();
  int _conversationVersion = 0;
  bool _changingConversation = false;
  bool _sessionOnly = false;
  bool _disposed = false;

  static bool _alwaysSave() => true;

  String get model => _gemini.model;
  String get _apiKey => _sessionKey.isEmpty ? _developmentKey : _sessionKey;
  bool get isConfigured => _apiKey.isNotEmpty;
  bool get hasSessionKey => _sessionKey.isNotEmpty;
  ChatMode get mode => _mode;
  ChatOptions get options => _options;
  String get currentChatId => _chatId;
  ChatProject? get currentProject => _projects.get(_projectId);
  List<ChatProject> get projects => _projects.list();
  int get projectRevision => _projectRevision;
  String? get title => _title;
  int get conversationVersion => _conversationVersion;
  bool get hasMessages => _messages.isNotEmpty;
  bool get isBusy => _reply != null || _changingConversation;
  bool get isChangingConversation => _changingConversation;
  bool get isGenerating => _reply != null;
  bool get canStop => _reply?.canStop ?? false;
  bool get historyOff => _sessionOnly || !_shouldSaveHistory();
  bool get canBranch =>
      hasMessages && !isBusy && !historyOff && _storageError == null;
  String get draftText =>
      historyOff ? '' : _drafts.read(_chatId, projectId: _projectId);
  bool get draftStorageError => _drafts.hasWriteError;
  String? get generationError => _generationError;
  String? get storageError => _storageError;
  Message? get streamingReply => _reply?.draft;
  List<Message> get messages => UnmodifiableListView(_messages);
  bool get hasUnansweredPrompt =>
      !isBusy && _messages.lastOrNull?.role == Role.user;
  bool get canContinueLastReply {
    if (isBusy || _messages.length < 2) return false;
    final last = _messages.last;
    return last.role == Role.assistant &&
        last.status != ReplyStatus.complete &&
        _messages[_messages.length - 2].role == Role.user;
  }

  void rememberDraft(String text) {
    if (!historyOff) _drafts.update(_chatId, text, projectId: _projectId);
  }

  Future<void> flushDrafts() => _drafts.flush();

  Future<ChatProject> saveProject({
    String? id,
    required String name,
    String instructions = '',
    String referenceNotes = '',
  }) async {
    _checkIdle();
    _requireProject(id);
    final project = ChatProject(
      id: id ?? _uuid.v4(),
      name: name,
      instructions: instructions,
      referenceNotes: referenceNotes,
    );
    await _changeConversation(() async {
      await _projects.save(project);
      _projectRevision++;
    });
    return project;
  }

  Future<void> removeProject(String id) async {
    _checkIdle();
    _requireProject(id);
    await _changeConversation(() async {
      // Missing project IDs are treated as unassigned when saved chats are reopened.
      await _projects.delete(id);
      _projectRevision++;
      if (_projectId == id) {
        _projectId = null;
        if (_chatId.isEmpty) _conversationVersion++;
      }
      await _drafts.forget('', projectId: id);
    });
  }

  Future<void> moveChatToProject(String chatId, String? projectId) async {
    _checkIdle();
    _requireProject(projectId);
    await _changeConversation(() async {
      await _repository.moveToProject(chatId, projectId);
      if (_chatId == chatId) _projectId = projectId;
    });
  }

  ChatProject? _requireProject(String? id) {
    if (id == null) return null;
    return _projects.get(id) ??
        (throw const ChatException('This project is no longer available.'));
  }

  int get visibleMessageCount {
    final reply = _reply;
    return reply?.draft != null && reply?.previousAnswer == null
        ? _messages.length + 1
        : _messages.length;
  }

  Message visibleMessageAt(int index) {
    final draft = streamingReply;
    if (draft != null && index == visibleMessageCount - 1) return draft;
    return _messages[index];
  }

  void setSessionKey(String key) {
    final value = GeminiConfig.normalizeKey(key);
    if (value == null && key.trim().isNotEmpty) {
      throw const ChatException('Enter a valid Gemini API key.');
    }
    _sessionKey = value ?? '';
    _notify();
  }

  void setMode(ChatMode mode) {
    if (isBusy || _mode == mode) return;
    _mode = mode;
    _notify();
  }

  Future<void> updateOptions(ChatOptions options) async {
    _checkIdle();
    final value = options.normalized();
    if (_options == value) return;
    if (!historyOff && hasMessages && _repository.getChat(_chatId) != null) {
      await _changeConversation(() async {
        await _repository.saveOptions(_chatId, value);
        _options = value;
      });
    } else {
      _options = value;
      _notify();
    }
  }

  Future<void> send(
    String text, {
    List<ChatImage> images = const [],
    List<ChatDocument> documents = const [],
    List<String> sourceLinks = const [],
  }) async {
    _checkReady();
    final prompt = _validatePrompt(text);
    final links = SourceLinks.validate(sourceLinks);
    final attachments = <ChatAttachment>[...images, ...documents];
    if (prompt.isEmpty && attachments.isEmpty && links.isEmpty) return;
    if (attachments.length > ChatAttachment.maxCount ||
        documents.length > ChatDocument.maxCount ||
        attachments.fold(0, (total, file) => total + file.bytes.length) >
            ChatAttachment.maxRequestBytes) {
      throw const ChatException(
        'Attach up to 4 files, including up to 2 documents, totaling 10 MB or less.',
      );
    }

    if (_chatId.isEmpty) _chatId = _uuid.v4();
    final imageKeys = <String>[];
    final documentKeys = <String>[];
    for (final attachment in attachments) {
      final key = _repository.attachmentKey(_chatId, _uuid.v4());
      _sessionAttachments[key] = attachment;
      (attachment is ChatImage ? imageKeys : documentKeys).add(key);
    }
    _messages.add(
      Message(
        messageId: _uuid.v4(),
        chatId: _chatId,
        role: Role.user,
        text: prompt.isEmpty
            ? switch ((
                attachments.isNotEmpty,
                documents.isNotEmpty,
                links.isNotEmpty,
              )) {
                (true, _, true) =>
                  'Summarize the attached files and source links.',
                (false, _, true) => 'Summarize the attached source links.',
                (_, true, _) => 'Summarize the attached files.',
                _ => 'Describe the attached images.',
              }
            : prompt,
        imagesUrls: imageKeys,
        documentRefs: documentKeys,
        sourceLinks: links,
        timeSent: DateTime.now(),
      ),
    );
    _title ??= ChatHistory.formatTitle(_messages.first.text);
    await _generate(_messages.length - 1, savePrompt: true);
  }

  Future<void> retryLastReply({bool afterError = false}) async {
    _checkReady();
    if (afterError && _retryContinuation && canContinueLastReply) {
      await continueLastReply();
      return;
    }
    final index = _messages.lastIndexWhere(
      (message) => message.role == Role.user,
    );
    if (index == -1) return;
    await _generate(index, savePrompt: false);
  }

  Future<void> continueLastReply() async {
    _checkReady();
    if (!canContinueLastReply) return;
    await _generate(_messages.length - 2, savePrompt: false, continuing: true);
  }

  Future<void> restoreReply(String messageId, ReplyRevision revision) async {
    _checkIdle();
    final last = _messages.lastOrNull;
    if (last == null ||
        last.messageId != messageId ||
        !last.previousReplies.contains(revision)) {
      throw const ChatException(
        'This reply version is no longer available to restore.',
      );
    }
    await _changeConversation(() async {
      _messages[_messages.length - 1] = last.selectRevision(revision);
      _generationError = null;
      _retryContinuation = false;
      await _persist();
    });
  }

  Future<void> toggleReplyBookmark(String messageId) async {
    _checkIdle();
    if (historyOff || _storageError != null) {
      throw const ChatException('Bookmarks require a saved conversation.');
    }
    final index = _messages.indexWhere(
      (message) => message.messageId == messageId,
    );
    if (index == -1 || _messages[index].role != Role.assistant) {
      throw const ChatException('This reply is no longer available.');
    }
    await _changeConversation(() async {
      final previous = _messages[index];
      final updated = previous.bookmarkedAt == null
          ? previous.copyWith(bookmarkedAt: DateTime.now())
          : previous.copyWith(clearBookmark: true);
      final snapshot = [..._messages]..[index] = updated;
      await _repository.updateTranscript(_chatId, snapshot);
      if (!_disposed) _messages[index] = updated;
    });
  }

  String _validatePrompt(String text) {
    final prompt = text.trim();
    if (prompt.length > maxPromptLength) {
      throw const ChatException('Keep your message under 24,000 characters.');
    }
    return prompt;
  }

  void _checkIdle() {
    if (isBusy) {
      throw const ChatException('Wait for the current chat action to finish.');
    }
  }

  void _checkReady() {
    _checkIdle();
    if (!isConfigured) {
      throw const ChatException(
        'Set API_KEY in .env for local development or add a session key in Settings.',
      );
    }
  }

  Future<void> _generate(
    int promptIndex, {
    required bool savePrompt,
    bool continuing = false,
  }) async {
    final answerIndex = _messages.length > promptIndex + 1
        ? _messages.length - 1
        : promptIndex + 1;
    final previous = answerIndex < _messages.length
        ? _messages[answerIndex]
        : null;
    final prefix = continuing ? previous!.text : '';
    final reply = _Reply(
      draft: Message(
        messageId: previous?.messageId ?? _uuid.v4(),
        chatId: _chatId,
        role: Role.assistant,
        text: prefix,
        timeSent: DateTime.now(),
        contextLimited: continuing && previous!.contextLimited,
      ),
      previousAnswer: previous,
      prefix: prefix,
    );
    _reply = reply;
    _generationError = null;
    _retryContinuation = false;
    if (historyOff) _sessionOnly = true;
    final key = _apiKey;
    final mode = _mode;
    final options = _options;
    final project = currentProject;
    final links = _messages[promptIndex].sourceLinks;
    final sources = {
      for (final url in links)
        url: SourceRetrieval(url, SourceRetrievalStatus.unreported),
    };
    final tokens = <ReplyTokenMetric, int>{};
    final elapsed = Stopwatch();
    var model = ReplyReport.readModel(_gemini.model) ?? 'Gemini';
    _notify();

    var status = ReplyStatus.complete;
    try {
      if (savePrompt) {
        await _persist();
        await _drafts.flush();
      }
      if (!reply.stopped) {
        final tailStart = (prefix.length - _maxContinuationLength).clamp(
          0,
          prefix.length,
        );
        final context = await GeminiContext.build(
          messages: _messages,
          promptIndex: promptIndex,
          loadAttachment: attachmentFor,
          stopped: () => reply.stopped,
          referenceNotes: project?.referenceNotes ?? '',
          suffix: continuing
              ? [
                  GeminiTurn(Role.assistant, prefix.substring(tailStart)),
                  const GeminiTurn(
                    Role.user,
                    'Continue the preceding reply from its ending. Begin with the next text, preserving spacing and formatting. Avoid repeating earlier text.',
                  ),
                ]
              : const [],
        );
        reply.contextLimited =
            context.limited || tailStart > 0 || reply.draft!.contextLimited;
        if (!reply.stopped) {
          elapsed.start();
          final iterator = StreamIterator<GeminiChunk>(
            _gemini.streamReply(
              apiKey: key,
              mode: mode,
              turns: context.turns,
              abort: reply.abort.future,
              options: options,
              projectInstructions: project?.instructions ?? '',
              projectReference: context.projectReference,
              useUrlContext: links.isNotEmpty,
            ),
          );
          reply.iterator = iterator;
          while (await iterator.moveNext() && !reply.stopped) {
            final chunk = iterator.current;
            model = chunk.modelVersion ?? model;
            // Streaming usage snapshots contain cumulative counts for this request.
            tokens.addAll(chunk.tokens);
            for (final source in chunk.sources) {
              if (sources.containsKey(source.url) ||
                  sources.length < ReplyReport.maxSources) {
                sources[source.url] = source;
              }
            }
            if (chunk.truncated) status = ReplyStatus.truncated;
            final finishedTextNow = chunk.textFinished && !reply.textFinished;
            if (finishedTextNow) reply.textFinished = true;
            if (chunk.text.isNotEmpty) {
              reply.delta.write(chunk.text);
              _publishChunk(reply);
            }
            if (finishedTextNow) _notify();
            if (chunk.finished) break;
          }
        }
      }
      if (reply.stopped) {
        status = ReplyStatus.stopped;
      } else if (reply.delta.toString().trim().isEmpty) {
        _generationError = status == ReplyStatus.truncated
            ? 'Gemini reached its length limit before writing a reply. Try a narrower prompt.'
            : continuing
            ? 'Gemini did not add to this reply. Try again.'
            : 'Gemini returned an empty reply. Try again.';
        status = ReplyStatus.interrupted;
      }
    } catch (error) {
      status = reply.stopped ? ReplyStatus.stopped : ReplyStatus.interrupted;
      if (!reply.stopped) _generationError = formatChatError(error);
    } finally {
      elapsed.stop();
      reply.settling = true;
      reply.cancelTimer();
      reply.abortRequest();
      reply.cancelStream();
      _retryContinuation = continuing && _generationError != null;
      try {
        // Preserve a usable existing reply when a regeneration fails.
        final replacePrevious =
            continuing ||
            status == ReplyStatus.complete ||
            status == ReplyStatus.truncated;
        if (!_disposed &&
            reply.delta.toString().trim().isNotEmpty &&
            (previous == null || replacePrevious)) {
          final outcome = reply.draft!.copyWith(
            text: reply.fullText,
            status: status,
            contextLimited: reply.contextLimited,
            reports: [
              if (continuing) ...previous!.reports,
              ReplyReport(
                model: model,
                elapsedMilliseconds: elapsed.elapsedMilliseconds,
                tokens: tokens,
                sources: sources.values,
              ),
            ],
          );
          final answer = previous?.selectRevision(outcome.revision) ?? outcome;
          if (previous == null) {
            _messages.add(answer);
          } else {
            _messages[answerIndex] = answer;
          }
          reply.draft = null;
          _notify();
          await _persist();
        }
      } finally {
        _reply = null;
        reply.done.complete();
        _notify();
      }
    }
  }

  void _publishChunk(_Reply reply) {
    if (!reply.published) {
      reply.published = true;
      reply.draft = reply.draft!.copyWith(text: reply.fullText);
      _notify();
      return;
    }
    reply.updateTimer ??= Timer(_streamUpdateInterval, () {
      reply.updateTimer = null;
      if (reply.stopped || _disposed) return;
      reply.draft = reply.draft!.copyWith(text: reply.fullText);
      _notify();
    });
  }

  void stopGeneration() {
    final reply = _reply;
    if (reply == null || !reply.canStop) return;
    reply.stop();
    _notify();
  }

  Future<ChatAttachment?> attachmentFor(
    String chatId,
    String reference,
  ) async =>
      (chatId == _chatId ? _sessionAttachments[reference] : null) ??
      await _repository.loadAttachment(chatId, reference);

  Future<ChatImage?> imageFor(String chatId, String reference) async {
    final attachment = await attachmentFor(chatId, reference);
    return attachment is ChatImage ? attachment : null;
  }

  Future<void> _persist() async {
    if (_disposed) return;
    if (historyOff) {
      _sessionOnly = true;
      return;
    }
    try {
      await _repository.save(
        chatId: _chatId,
        messages: _messages,
        mode: _mode,
        options: _options,
        newAttachments: _sessionAttachments,
        projectId: currentProject?.id,
      );
      _sessionAttachments.clear();
      _storageError = null;
    } catch (_) {
      _storageError = 'This chat could not be saved to this device.';
    }
  }

  Future<void> newChat({String? projectId}) => _changeConversation(() async {
    _useConversation(projectId: _requireProject(projectId)?.id);
  });

  Future<void> openChat(String chatId) async {
    if (chatId == _chatId) return;
    await _changeConversation(() async {
      final chat = _repository.getChat(chatId);
      if (chat == null) {
        throw const ChatException('This chat is no longer available.');
      }
      final messages = await _repository.loadMessages(chat);
      _useConversation(
        chatId: chatId,
        title: chat.displayTitle,
        messages: messages,
        mode: ChatMode.fromName(chat.mode),
        options: ChatOptions.fromMap(chat.options),
        projectId: _projects.get(chat.projectId)?.id,
      );
    });
  }

  Future<void> branchFrom(String messageId) async {
    final index = _branchIndex(messageId);
    await _branchMessages(_messages.take(index + 1));
  }

  Future<void> editPromptInBranch(String messageId, String text) async {
    _checkReady();
    final index = _branchIndex(messageId);
    final selected = _messages[index];
    final prompt = _validatePrompt(text);
    if (selected.role != Role.user || prompt.isEmpty) {
      throw const ChatException('Enter a prompt for the new branch.');
    }
    final branchId = await _branchMessages([
      ..._messages.take(index),
      selected.copyWith(text: prompt, timeSent: DateTime.now()),
    ]);
    if (!_disposed && _chatId == branchId && !isBusy) {
      await _generate(index, savePrompt: false);
    }
  }

  int _branchIndex(String messageId) {
    if (!canBranch || _repository.getChat(_chatId) == null) {
      throw const ChatException('Branching requires a saved conversation.');
    }
    final index = _messages.indexWhere(
      (message) => message.messageId == messageId,
    );
    if (index == -1) {
      throw const ChatException('This message is no longer available.');
    }
    return index;
  }

  Future<String> _branchMessages(Iterable<Message> prefix) async {
    final chatId = _uuid.v4();
    await _changeConversation(() async {
      final mode = _mode;
      final options = _options;
      final projectId = currentProject?.id;
      final source = _title ?? 'Conversation';
      final title = 'Branch · ${String.fromCharCodes(source.runes.take(68))}';
      final messages = await _repository.saveBranch(
        chatId: chatId,
        title: title,
        prefix: prefix,
        mode: mode,
        options: options,
        projectId: projectId,
      );
      if (!_disposed) {
        _useConversation(
          chatId: chatId,
          title: title,
          messages: messages,
          mode: mode,
          options: options,
          projectId: projectId,
        );
      }
    });
    return chatId;
  }

  Future<void> deleteChat(String chatId) => _changeConversation(() async {
    await _repository.delete(chatId);
    try {
      await _drafts.forget(chatId);
    } finally {
      if (_chatId == chatId) _useConversation(projectId: currentProject?.id);
    }
  }, stopReply: _chatId == chatId);

  Future<void> clearAllChats() {
    final chatId = _chatId;
    final activeIsSaved =
        chatId.isNotEmpty && _repository.getChat(chatId) != null;
    return _changeConversation(() async {
      final hadSavedChat =
          chatId.isNotEmpty && _repository.getChat(chatId) != null;
      final hadNewDraft = chatId.isEmpty && draftText.isNotEmpty;
      try {
        await _repository.clear();
        await _drafts.clear();
      } finally {
        if (hadNewDraft ||
            (hadSavedChat && _repository.getChat(chatId) == null)) {
          _useConversation(projectId: currentProject?.id);
        }
      }
    }, stopReply: activeIsSaved || !historyOff);
  }

  Future<void> _changeConversation(
    Future<void> Function() action, {
    bool stopReply = true,
  }) async {
    if (_changingConversation) {
      throw const ChatException('A chat action is already in progress.');
    }
    _changingConversation = true;
    _notify();
    try {
      final reply = _reply;
      if (reply != null && stopReply) {
        stopGeneration();
        await reply.done.future;
      }
      await _drafts.flush();
      if (!_disposed) await action();
    } finally {
      _changingConversation = false;
      _notify();
    }
  }

  void _useConversation({
    String chatId = '',
    String? title,
    List<Message> messages = const [],
    ChatMode mode = ChatMode.general,
    ChatOptions options = const ChatOptions(),
    String? projectId,
  }) {
    _chatId = chatId;
    _projectId = projectId;
    _title = title;
    _messages
      ..clear()
      ..addAll(messages);
    _sessionAttachments.clear();
    _sessionOnly = false;
    _mode = mode;
    _options = options;
    _generationError = null;
    _retryContinuation = false;
    _storageError = null;
    _conversationVersion++;
  }

  Future<List<ChatHistory>> searchChats(
    List<ChatHistory> chats,
    String query,
  ) => _repository.search(chats, query);

  List<ReplyBookmark> findBookmarks(
    Iterable<ChatHistory> chats,
    String query,
  ) => _repository.findBookmarks(chats, query);

  Future<void> renameChat(String chatId, String title) async {
    await _repository.rename(chatId, title);
    if (_chatId == chatId) {
      _title = _repository.getChat(chatId)?.displayTitle;
      _notify();
    }
  }

  Future<void> togglePin(String chatId) => _repository.togglePin(chatId);

  String exportCurrentChat() {
    final title = _sessionOnly
        ? null
        : _repository.getChat(_chatId)?.displayTitle;
    return transcriptAsMarkdown(title ?? 'Conversation', _messages);
  }

  Future<String> exportSavedChat(ChatHistory chat) async {
    final messages = await _repository.loadMessages(chat);
    return transcriptAsMarkdown(chat.displayTitle, messages);
  }

  Future<Uint8List> exportCurrentArchive() {
    _checkIdle();
    final chatId = _chatId;
    final sessionFiles = Map<String, ChatAttachment>.of(_sessionAttachments);
    return ChatArchive.encode(
      title: _title ?? 'Conversation',
      mode: _mode,
      options: _options,
      messages: List.of(_messages),
      loadAttachment: (owner, reference) async =>
          (owner == chatId ? sessionFiles[reference] : null) ??
          await _repository.loadAttachment(owner, reference),
    );
  }

  Future<Uint8List> exportSavedArchive(String chatId) async {
    final chat = _repository.getChat(chatId);
    if (chat == null)
      throw const ChatException('This chat is no longer available.');
    return ChatArchive.encode(
      title: chat.displayTitle,
      mode: ChatMode.fromName(chat.mode),
      options: ChatOptions.fromMap(chat.options),
      messages: await _repository.loadMessages(chat),
      loadAttachment: _repository.loadAttachment,
    );
  }

  Future<void> importArchive(ChatArchive archive, {String? projectId}) async {
    _checkIdle();
    final destination = _requireProject(projectId)?.id;
    await _changeConversation(
      () => _repository.restoreArchive(
        chatId: _uuid.v4(),
        archive: archive,
        projectId: destination,
      ),
    );
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _reply?.stop();
    unawaited(_drafts.flush());
    _gemini.close();
    super.dispose();
  }
}

class _Reply {
  _Reply({
    required this.draft,
    required this.previousAnswer,
    required this.prefix,
  });

  final Message? previousAnswer;
  final String prefix;
  final Completer<void> abort = Completer<void>();
  final Completer<void> done = Completer<void>();
  final StringBuffer delta = StringBuffer();
  bool published = false;
  bool contextLimited = false;
  Message? draft;
  Timer? updateTimer;
  StreamIterator<GeminiChunk>? iterator;
  bool stopped = false;
  bool settling = false;
  bool textFinished = false;

  String get fullText => '$prefix$delta';
  bool get canStop => !stopped && !settling && !textFinished;

  void stop() {
    if (!canStop) return;
    stopped = true;
    cancelTimer();
    abortRequest();
    cancelStream();
  }

  void cancelStream() {
    final stream = iterator;
    iterator = null;
    if (stream != null) unawaited(stream.cancel().onError((_, __) {}));
  }

  void abortRequest() {
    if (!abort.isCompleted) abort.complete();
  }

  void cancelTimer() {
    updateTimer?.cancel();
    updateTimer = null;
  }
}
