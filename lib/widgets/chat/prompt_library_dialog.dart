import 'package:chatbotapp/constants/constants.dart';
import 'package:chatbotapp/hive/prompt_library.dart';
import 'package:chatbotapp/models/prompt_template.dart';
import 'package:chatbotapp/utilities/animated_dialog.dart';
import 'package:chatbotapp/utilities/app_snackbar.dart';
import 'package:chatbotapp/utilities/chat_error_formatter.dart';
import 'package:material_ui/material_ui.dart';

class PromptLibraryDialog extends StatefulWidget {
  const PromptLibraryDialog({super.key, required this.draft});

  final String draft;

  @override
  State<PromptLibraryDialog> createState() => _PromptLibraryDialogState();
}

enum _TemplateAction { edit, delete }

class _PromptLibraryDialogState extends State<PromptLibraryDialog> {
  static final _examples = [
    PromptTemplate(
      id: 'compare-sources',
      name: 'Compare sources',
      body:
          'Use the attached source links to answer this question.\n\n'
          '{{question}}\n\n'
          'Compare the evidence, explain disagreements, and name the source for each finding.',
    ),
    PromptTemplate(
      id: 'decision-memo',
      name: 'Decision memo',
      body:
          'Write a brief decision memo for {{decision}}. Compare {{options}} '
          'against these constraints.\n\n{{constraints}}\n\n'
          'Recommend an option and identify what new evidence could change the decision.',
    ),
    PromptTemplate(
      id: 'release-checklist',
      name: 'Release checklist',
      body:
          'Create a release checklist for {{change}} on {{platforms}}. '
          'Cover regression tests, deployment, and how to verify recovery after a failed release.',
    ),
  ];

  final _library = PromptLibrary();
  late List<PromptTemplate> _saved = _library.list();
  String _query = '';
  bool _deleting = false;

  bool _matches(PromptTemplate template) =>
      template.name.toLowerCase().contains(_query) ||
      template.body.toLowerCase().contains(_query);

  Future<void> _edit({PromptTemplate? template, String draft = ''}) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) =>
          _TemplateEditor(library: _library, template: template, draft: draft),
    );
    if (mounted && saved == true) setState(() => _saved = _library.list());
  }

  Future<void> _delete(PromptTemplate template) async {
    final confirmed = await showAnimatedConfirmationDialog(
      context: context,
      title: 'Delete template?',
      content: 'Remove “${template.name}” from your prompt library?',
      actionText: 'Delete',
    );
    if (!mounted || !confirmed || _deleting) return;
    setState(() => _deleting = true);
    try {
      await _library.delete(template.id);
    } catch (_) {
      if (mounted) showAppSnackBar(context, 'Could not delete the template.');
    } finally {
      if (mounted) {
        setState(() {
          _saved = _library.list();
          _deleting = false;
        });
      }
    }
  }

  Future<void> _use(PromptTemplate template) async {
    final draft = template.fields.isEmpty
        ? template.render(const {})
        : await showDialog<String>(
            context: context,
            builder: (_) => _FillTemplateDialog(template: template),
          );
    if (draft != null && mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(draft);
    }
  }

  Widget _tile(PromptTemplate template, {required bool saved}) => ListTile(
    contentPadding: const EdgeInsets.only(left: 12, right: 8),
    leading: Icon(saved ? Icons.bookmark_outline : Icons.article_outlined),
    title: Text(template.name, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(template.body, maxLines: 2, overflow: TextOverflow.ellipsis),
    onTap: _deleting ? null : () => _use(template),
    trailing: saved
        ? PopupMenuButton<_TemplateAction>(
            tooltip: 'Manage ${template.name}',
            enabled: !_deleting,
            onSelected: (action) => switch (action) {
              _TemplateAction.edit => _edit(template: template),
              _TemplateAction.delete => _delete(template),
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: _TemplateAction.edit, child: Text('Edit')),
              PopupMenuItem(
                value: _TemplateAction.delete,
                child: Text('Delete'),
              ),
            ],
          )
        : null,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final saved = _saved.where(_matches).toList();
    final examples = _examples.where(_matches).toList();
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: SizedBox(
        width: 560,
        height: 520,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        'Prompt library',
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Expanded(
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            onChanged: (text) => setState(
                              () => _query = text.trim().toLowerCase(),
                            ),
                            textInputAction: TextInputAction.search,
                            decoration: const InputDecoration(
                              labelText: 'Search templates',
                              prefixIcon: Icon(Icons.search_rounded),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            children: [
                              FilledButton.tonalIcon(
                                onPressed: _deleting ? null : () => _edit(),
                                icon: const Icon(Icons.add_rounded),
                                label: const Text('New template'),
                              ),
                              if (widget.draft.trim().isNotEmpty)
                                TextButton(
                                  onPressed: _deleting
                                      ? null
                                      : () => _edit(draft: widget.draft),
                                  child: const Text('Save draft as template'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (saved.isEmpty && examples.isEmpty)
                    const SliverPadding(
                      padding: EdgeInsets.all(20),
                      sliver: SliverToBoxAdapter(
                        child: Text('No templates match your search.'),
                      ),
                    ),
                  if (saved.isNotEmpty) ...[
                    _section(theme, 'Saved templates'),
                    SliverList.builder(
                      itemCount: saved.length,
                      itemBuilder: (_, index) =>
                          _tile(saved[index], saved: true),
                    ),
                  ],
                  if (examples.isNotEmpty) ...[
                    _section(theme, 'Examples'),
                    SliverList.builder(
                      itemCount: examples.length,
                      itemBuilder: (_, index) =>
                          _tile(examples[index], saved: false),
                    ),
                  ],
                  const SliverToBoxAdapter(child: SizedBox(height: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(ThemeData theme, String title) => SliverPadding(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
    sliver: SliverToBoxAdapter(
      child: Semantics(
        header: true,
        child: Text(title, style: theme.textTheme.labelLarge),
      ),
    ),
  );
}

class _TemplateEditor extends StatefulWidget {
  const _TemplateEditor({
    required this.library,
    this.template,
    required this.draft,
  });

  final PromptLibrary library;
  final PromptTemplate? template;
  final String draft;

  @override
  State<_TemplateEditor> createState() => _TemplateEditorState();
}

class _TemplateEditorState extends State<_TemplateEditor> {
  late final _name = TextEditingController(text: widget.template?.name);
  late final _body = TextEditingController(
    text: widget.template?.body ?? widget.draft,
  );
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.library.save(
        id: widget.template?.id,
        name: _name.text,
        body: _body.text,
      );
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ChatException
              ? error.message
              : 'Could not save the template.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(widget.template == null ? 'New template' : 'Edit template'),
      scrollable: true,
      content: SizedBox(
        width: 510,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              enabled: !_saving,
              autofocus: true,
              maxLength: PromptTemplate.maxNameLength,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Name',
                counterText: '',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _body,
              enabled: !_saving,
              minLines: 3,
              maxLines: 6,
              maxLength: Constants.maxPromptLength,
              decoration: const InputDecoration(
                labelText: 'Prompt text',
                alignLabelWithHint: true,
                helperText: 'Use {{field_name}} to add a fill-in field.',
                helperMaxLines: 2,
                counterText: '',
              ),
            ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save template'),
        ),
      ],
    ),
  );
}

class _FillTemplateDialog extends StatefulWidget {
  const _FillTemplateDialog({required this.template});

  final PromptTemplate template;

  @override
  State<_FillTemplateDialog> createState() => _FillTemplateDialogState();
}

class _FillTemplateDialogState extends State<_FillTemplateDialog> {
  late final _fields = {
    for (final field in widget.template.fields) field: TextEditingController(),
  };

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final values = _fields.map(
      (field, controller) => MapEntry(field, controller.text),
    );
    String? preview;
    String? error;
    if (values.values.every((text) => text.trim().isNotEmpty)) {
      try {
        preview = widget.template.render(values);
      } on ChatException catch (problem) {
        error = problem.message;
      }
    }
    return AlertDialog(
      title: Text(widget.template.name),
      scrollable: true,
      content: SizedBox(
        width: 510,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in _fields.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  controller: entry.value,
                  autofocus: entry.key == widget.template.fields.first,
                  minLines: 1,
                  maxLines: 3,
                  maxLength: Constants.maxPromptLength,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: entry.key.replaceAll('_', ' '),
                    counterText: '',
                  ),
                ),
              ),
            if (preview case final text?) ...[
              Text('Preview', style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: SelectableText(text),
                  ),
                ),
              ),
            ],
            if (error != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: TextStyle(color: theme.colorScheme.error),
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
        FilledButton(
          onPressed: preview == null
              ? null
              : () => Navigator.of(context).pop(preview),
          child: const Text('Use in composer'),
        ),
      ],
    );
  }
}
