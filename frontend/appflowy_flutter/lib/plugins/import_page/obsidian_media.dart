part of 'obsidian_import_service.dart';

const _embedKey = 'obsidian-import-embed';
final _imageSize = RegExp(r'^([1-9]\d*)(?:x([1-9]\d*))?$');

class _VaultAssets {
  final _paths = <String, String>{};
  final _names = <String, List<String>>{};

  String _key(String path) => Platform.isWindows ? path.toLowerCase() : path;

  void add(String path) {
    final key = _key(p.split(path).join('/'));
    _paths[key] = path;
    (_names[p.posix.basename(key)] ??= []).add(key);
  }

  String? resolve(String note, String target, {bool wiki = false}) {
    final path = target.split('#').first;
    if (wiki) {
      // Wikilinks can contain literal percent signs; Markdown URLs are encoded.
      final file = _resolve(note, path, wiki: true);
      if (file != null) return file;
    }
    try {
      return _resolve(
        note,
        Uri.decodeComponent(path.split('?').first),
        wiki: wiki,
      );
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  String? _resolve(String note, String path, {required bool wiki}) {
    if (path.isEmpty ||
        path.contains(':') ||
        path.contains('\\') ||
        p.posix.isAbsolute(path)) {
      return null;
    }
    final relative = p.posix.normalize(
      p.posix.join(p.posix.dirname(p.split(note).join('/')), path),
    );
    final nearby = _paths[_key(relative)];
    if (nearby != null ||
        !wiki ||
        path.startsWith('./') ||
        path.startsWith('../')) {
      return nearby;
    }
    final key = _key(p.posix.normalize(path));
    final fromRoot = _paths[key];
    if (fromRoot != null) return fromRoot;

    // An Obsidian wikilink can use a shortest unique path anywhere in the vault.
    final candidates = _names[p.posix.basename(key)];
    if (candidates == null) return null;
    String? match;
    for (final candidate in candidates) {
      if (!candidate.endsWith('/$key')) continue;
      if (match != null) return null;
      match = candidate;
    }
    return _paths[match];
  }
}

typedef _Embed = ({String path, double? width, double? height});

class _ObsidianEmbedSyntax extends md.InlineSyntax {
  _ObsidianEmbedSyntax(this.element)
      : super(r'!\[\[([^|\]\r\n]+)(?:\|([^\]\r\n]*))?\]\]', startCharacter: 33);

  final md.Element? Function(String target, String label, String? size) element;

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final label = match[0]!;
    parser
        .addNode(element(match[1]!.trim(), label, match[2]) ?? md.Text(label));
    return true;
  }
}

class _VaultImageSyntax extends md.ImageSyntax {
  _VaultImageSyntax(this.element);

  final md.Element? Function(String target, String label) element;

  @override
  md.Element createNode(
    String destination,
    String? title, {
    required List<md.Node> Function() getChildren,
  }) {
    final image =
        super.createNode(destination, title, getChildren: getChildren);
    final src = image.attributes['src']!;
    final alt = image.attributes['alt']!;
    return element(src, alt.isEmpty ? src : alt) ?? image;
  }
}

Future<({DocumentDataPB? content, int attachments})> _prepareNote(
  Directory vault,
  String note,
  String markdown,
  _VaultAssets assets,
  Future<({String url, bool local})> Function(File) store,
) async {
  if (markdown.trim().isEmpty) return (content: null, attachments: 0);
  final embeds = <_Embed>[];
  md.Element? mark(String? path, String label, [String? size]) {
    if (path == null) return null;
    final match = size == null ? null : _imageSize.firstMatch(size.trim());
    double? dimension(String? value) {
      final number = value == null ? null : double.tryParse(value);
      return number != null && number.isFinite ? number : null;
    }

    // Carry the embed through the Markdown decoder without disturbing adjacent text.
    final index = embeds.length;
    final embed = (
      path: path,
      width: dimension(match?[1]),
      height: dimension(match?[2]),
    );
    embeds.add(embed);
    return md.Element.text('span', label)..attributes[_embedKey] = '$index';
  }

  final document = customMarkdownToDocument(
    markdown,
    inlineSyntaxes: [
      _ObsidianEmbedSyntax(
        (target, label, size) =>
            mark(assets.resolve(note, target, wiki: true), label, size),
      ),
      _VaultImageSyntax(
        (target, label) => mark(assets.resolve(note, target), label),
      ),
    ],
  );
  final stored = <String, ({String url, bool local})>{};
  Future<Node> media(_Embed embed) async {
    var saved = stored[embed.path];
    if (saved == null) {
      final path =
          await File(p.join(vault.path, embed.path)).resolveSymbolicLinks();
      if (!p.isWithin(vault.path, path)) {
        throw StateError('附件不在仓库内：${embed.path}');
      }
      saved = stored[embed.path] = await store(File(path));
    }
    final name = p.basename(embed.path);
    final extension = p.extension(name).toLowerCase();
    final image = extension.isNotEmpty &&
        defaultImageExtensions.contains(extension.substring(1));
    return image
        ? customImageNode(
            url: saved.url,
            name: name,
            width: embed.width,
            height: embed.height,
            type:
                saved.local ? CustomImageType.local : CustomImageType.internal,
          )
        : fileNode(
            url: saved.url,
            name: name,
            type: saved.local ? FileUrlType.local : FileUrlType.cloud,
          );
  }

  Future<void> rewrite(Node parent) async {
    for (final node in parent.children) {
      if (node.children.isNotEmpty) await rewrite(node);
      final delta = node.delta;
      if (delta == null || delta.isEmpty) continue;
      final link = delta.first.attributes?[BuiltInAttributeKey.href];
      if (node.type == ParagraphBlockKeys.type &&
          node.children.isEmpty &&
          link is String &&
          delta.every(
            (op) => op.attributes?[BuiltInAttributeKey.href] == link,
          )) {
        final path = assets.resolve(note, link);
        if (path != null) {
          final block = await media((path: path, width: null, height: null));
          node.insertBefore(block);
          node.unlink();
          continue;
        }
      }
      if (!delta.any((op) => op.attributes?.containsKey(_embedKey) == true)) {
        continue;
      }

      Node? firstText;
      var text = Delta();
      void flushText() {
        if (text.isEmpty) return;
        final block = firstText == null
            ? node.copyWith(
                children: const [],
                attributes: {
                  ...node.attributes,
                  blockComponentDelta: text.toJson(),
                },
              )
            : paragraphNode(delta: text);
        node.insertBefore(block);
        firstText ??= block;
        text = Delta();
      }

      for (final op in delta) {
        final index = op.attributes?[_embedKey];
        if (index is! int || index < 0 || index >= embeds.length) {
          text.add(op);
          continue;
        }
        flushText();
        node.insertBefore(await media(embeds[index]));
      }
      flushText();
      if (node.children.isEmpty) {
        node.unlink();
      } else if (firstText case final block?) {
        for (final child in node.children) {
          block.insert(child);
        }
        node.unlink();
      } else {
        node.updateAttributes({blockComponentDelta: const []});
      }
    }
  }

  await rewrite(document.root);
  final content = DocumentDataPBFromTo.fromDocument(document);
  if (content == null) throw StateError('无法转换 Markdown 内容');
  return (content: content, attachments: stored.length);
}
