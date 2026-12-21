import 'package:flutter/material.dart';

import '../../services/app_log.dart';
import '../../services/gamebanana_client.dart';
import '../../services/mod_notes.dart';
import '../../utils/html_text.dart';

/// The readme files of a pak mod, plus its GameBanana description when it
/// came from the marketplace: where those authors write their keys.
///
/// Everything is shown as plain, selectable text. The files load first and
/// the description after, so a slow or failed fetch never hides them.
class ModNotesDialog extends StatefulWidget {
  final String modName;

  /// The mod's folder in the library.
  final String dirPath;

  /// Text files relative to [dirPath], as [ModNotes.find] returned them.
  final List<String> notePaths;

  /// GameBanana mod id, or null for a mod that did not come from there.
  final int? marketplaceId;

  /// Only for tests; the dialog makes and closes its own otherwise.
  final GameBananaClient? client;

  const ModNotesDialog({
    super.key,
    required this.modName,
    required this.dirPath,
    required this.notePaths,
    this.marketplaceId,
    this.client,
  });

  @override
  State<ModNotesDialog> createState() => _ModNotesDialogState();
}

class _ModNotesDialogState extends State<ModNotesDialog> {
  late final Future<List<ModNote>> _notes;
  Future<String?>? _description;
  GameBananaClient? _ownClient;

  @override
  void initState() {
    super.initState();
    final paths = widget.notePaths.length > ModNotes.maxFiles
        ? widget.notePaths.sublist(0, ModNotes.maxFiles)
        : widget.notePaths;
    _notes = ModNotes.read(widget.dirPath, paths);

    final id = widget.marketplaceId;
    if (id != null && id > 0) _description = _loadDescription(id);
  }

  Future<String?> _loadDescription(int id) async {
    if (id <= 0) throw ArgumentError.value(id, 'id');
    final client = widget.client ?? (_ownClient = GameBananaClient());

    try {
      final html = await client.description(id);
      return html == null ? null : htmlToPlainText(html);
    } catch (e) {
      AppLog.warn('Could not load the description of GameBanana mod $id', details: '$e');
      rethrow;
    }
  }

  @override
  void dispose() {
    _ownClient?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final description = _description;

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.description_outlined, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Text('Keys & notes: ${widget.modName}', style: const TextStyle(fontSize: 18)),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              FutureBuilder<List<ModNote>>(future: _notes, builder: _buildNotes),
              if (description != null)
                FutureBuilder<String?>(future: description, builder: _buildDescription),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ],
    );
  }

  Widget _buildNotes(BuildContext context, AsyncSnapshot<List<ModNote>> snapshot) {
    if (snapshot.hasError) return const _QuietLine('Could not read the files of this mod');
    final notes = snapshot.data;
    if (notes == null) return const LinearProgressIndicator();
    if (notes.isEmpty) return const _QuietLine('The text files of this mod are gone');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [for (final note in notes) _NoteSection(note: note)],
    );
  }

  Widget _buildDescription(BuildContext context, AsyncSnapshot<String?> snapshot) {
    final Widget body;
    if (snapshot.hasError) {
      body = const _QuietLine('Could not load the GameBanana description');
    } else if (snapshot.connectionState != ConnectionState.done) {
      body = const _QuietLine('Loading the GameBanana description');
    } else {
      final text = snapshot.data;
      body = text == null || text.isEmpty
          ? const _QuietLine('This mod has no description on GameBanana')
          : SelectableText(text);
    }

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Heading('GameBanana description'),
          const SizedBox(height: 6),
          body,
        ],
      ),
    );
  }
}

/// One file: its name, then its text or why it cannot be shown.
class _NoteSection extends StatelessWidget {
  final ModNote note;

  const _NoteSection({required this.note});

  @override
  Widget build(BuildContext context) {
    final text = note.text;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Heading(note.name),
          const SizedBox(height: 6),
          if (text == null)
            const _QuietLine('This file uses an encoding Modlinq cannot read')
          else
            SelectableText(text, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
          if (note.truncated)
            const _QuietLine('Only the first 64 KB of this file are shown'),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  final String text;

  const _Heading(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold));
  }
}

class _QuietLine extends StatelessWidget {
  final String text;

  const _QuietLine(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(fontStyle: FontStyle.italic, color: Theme.of(context).hintColor),
    );
  }
}
