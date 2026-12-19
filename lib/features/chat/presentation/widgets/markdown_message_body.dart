import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_highlight/flutter_highlight.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:highlight/highlight.dart' show highlight;
import 'package:markdown/markdown.dart' as md;

import '../../../../core/theme/theme.dart';

/// Renders assistant Markdown content with GitHub-flavored extensions,
/// Material 3 typography, styled tables/blockquotes, and syntax-highlighted
/// fenced code blocks featuring one-tap copy.
class MarkdownMessageBody extends StatelessWidget {
  const MarkdownMessageBody({
    super.key,
    required this.content,
    this.isStreaming = false,
    this.onTapLink,
  });

  final String content;
  final bool isStreaming;
  final MarkdownTapLinkCallback? onTapLink;

  @override
  Widget build(BuildContext context) {
    if (content.isEmpty) {
      return const SizedBox.shrink();
    }

    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;

    final MarkdownStyleSheet styleSheet = _buildStyleSheet(
      theme: theme,
      colorScheme: colorScheme,
      isDark: isDark,
    );

    return MarkdownBody(
      data: content,
      selectable: !isStreaming,
      fitContent: false,
      extensionSet: md.ExtensionSet.gitHubFlavored,
      styleSheet: styleSheet,
      builders: <String, MarkdownElementBuilder>{
        'code': _CodeBlockBuilder(
          isDark: isDark,
          colorScheme: colorScheme,
          textTheme: theme.textTheme,
        ),
      },
      onTapLink: onTapLink ??
          (String text, String? href, String title) {
            unawaited(_copyLinkFallback(context, href ?? text));
          },
    );
  }

  MarkdownStyleSheet _buildStyleSheet({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required bool isDark,
  }) {
    final TextTheme textTheme = theme.textTheme;
    final Color inlineCodeBackground = isDark
        ? colorScheme.surfaceContainerHigh
        : colorScheme.surfaceContainer;

    return MarkdownStyleSheet.fromTheme(theme).copyWith(
      p: textTheme.bodyLarge?.copyWith(
        color: colorScheme.onSurface,
        height: 1.55,
      ),
      pPadding: const EdgeInsets.only(bottom: 4),
      a: textTheme.bodyLarge?.copyWith(
        color: colorScheme.primary,
        decoration: TextDecoration.underline,
        decorationColor: colorScheme.primary.withAlpha(160),
      ),
      h1: textTheme.headlineSmall?.copyWith(
        color: colorScheme.onSurface,
        fontWeight: FontWeight.w700,
      ),
      h1Padding: const EdgeInsets.only(top: 12, bottom: 4),
      h2: textTheme.titleLarge?.copyWith(
        color: colorScheme.onSurface,
        fontWeight: FontWeight.w700,
      ),
      h2Padding: const EdgeInsets.only(top: 10, bottom: 4),
      h3: textTheme.titleMedium?.copyWith(
        color: colorScheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
      h3Padding: const EdgeInsets.only(top: 8, bottom: 2),
      h4: textTheme.titleSmall?.copyWith(
        color: colorScheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
      h5: textTheme.labelLarge?.copyWith(color: colorScheme.onSurface),
      h6: textTheme.labelLarge?.copyWith(color: colorScheme.onSurfaceVariant),
      strong: const TextStyle(fontWeight: FontWeight.w700),
      em: const TextStyle(fontStyle: FontStyle.italic),
      del: TextStyle(
        decoration: TextDecoration.lineThrough,
        color: colorScheme.onSurfaceVariant,
      ),
      code: textTheme.bodyMedium?.copyWith(
        fontFamily: 'monospace',
        fontSize: 13.5,
        color: colorScheme.onSurface,
        backgroundColor: inlineCodeBackground,
      ),
      // Let `_SyntaxHighlightedCodeBlock` own its container, border, and
      // padding so `<pre>` does not draw a duplicate box around fenced blocks.
      codeblockPadding: EdgeInsets.zero,
      codeblockDecoration: const BoxDecoration(),
      blockquote: textTheme.bodyMedium?.copyWith(
        color: colorScheme.onSurfaceVariant,
        fontStyle: FontStyle.italic,
        height: 1.5,
      ),
      blockquotePadding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
      blockquoteDecoration: BoxDecoration(
        color: isDark
            ? colorScheme.surfaceContainer.withAlpha(140)
            : colorScheme.surfaceContainerLow,
        border: Border(
          left: BorderSide(
            color: colorScheme.primary,
            width: 3.5,
          ),
        ),
        borderRadius: const BorderRadius.only(
          topRight: Radius.circular(10),
          bottomRight: Radius.circular(10),
        ),
      ),
      blockSpacing: 10,
      listIndent: 22,
      listBullet: textTheme.bodyLarge?.copyWith(
        color: colorScheme.primary,
        fontWeight: FontWeight.w600,
      ),
      tableHead: textTheme.labelLarge?.copyWith(
        color: colorScheme.onSurface,
        fontWeight: FontWeight.w700,
      ),
      tableBody: textTheme.bodyMedium?.copyWith(
        color: colorScheme.onSurface,
      ),
      tablePadding: const EdgeInsets.symmetric(vertical: 6),
      tableBorder: TableBorder.all(
        color: colorScheme.outlineVariant,
        borderRadius: BorderRadius.circular(10),
      ),
      tableCellsPadding: const EdgeInsets.symmetric(
        horizontal: 10,
        vertical: 8,
      ),
      tableCellsDecoration: BoxDecoration(
        color: isDark
            ? colorScheme.surfaceContainer.withAlpha(90)
            : colorScheme.surfaceContainerLowest,
      ),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: colorScheme.outlineVariant,
          ),
        ),
      ),
    );
  }

  Future<void> _copyLinkFallback(BuildContext context, String rawUrl) async {
    final String trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      return;
    }
    await Clipboard.setData(ClipboardData(text: trimmed));
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Link copied to clipboard.'),
          duration: Duration(seconds: 2),
        ),
      );
  }
}

class _CodeBlockBuilder extends MarkdownElementBuilder {
  _CodeBlockBuilder({
    required this.isDark,
    required this.colorScheme,
    required this.textTheme,
  });

  final bool isDark;
  final ColorScheme colorScheme;
  final TextTheme textTheme;

  @override
  Widget? visitElementAfter(md.Element element, TextStyle? preferredStyle) {
    final String rawCode = element.textContent;
    final String? classAttribute = element.attributes['class'];
    final bool hasLanguageClass =
        classAttribute != null && classAttribute.startsWith('language-');
    final bool isFencedBlock = rawCode.contains('\n') || hasLanguageClass;

    // Return null for inline `<code>` spans so flutter_markdown renders them
    // naturally inside the surrounding paragraph text.
    if (!isFencedBlock) {
      return null;
    }

    final String rawLanguage = hasLanguageClass
        ? classAttribute.substring('language-'.length).trim()
        : '';
    final String normalizedCode = rawCode.endsWith('\n')
        ? rawCode.substring(0, rawCode.length - 1)
        : rawCode;

    return _SyntaxHighlightedCodeBlock(
      code: normalizedCode,
      rawLanguage: rawLanguage,
      isDark: isDark,
      colorScheme: colorScheme,
      textTheme: textTheme,
    );
  }
}

class _SyntaxHighlightedCodeBlock extends StatefulWidget {
  const _SyntaxHighlightedCodeBlock({
    required this.code,
    required this.rawLanguage,
    required this.isDark,
    required this.colorScheme,
    required this.textTheme,
  });

  final String code;
  final String rawLanguage;
  final bool isDark;
  final ColorScheme colorScheme;
  final TextTheme textTheme;

  @override
  State<_SyntaxHighlightedCodeBlock> createState() =>
      _SyntaxHighlightedCodeBlockState();
}

class _SyntaxHighlightedCodeBlockState
    extends State<_SyntaxHighlightedCodeBlock> {
  static const Map<String, String> _languageAliases = <String, String>{
    'js': 'javascript',
    'jsx': 'javascript',
    'mjs': 'javascript',
    'cjs': 'javascript',
    'ts': 'typescript',
    'tsx': 'typescript',
    'py': 'python',
    'py3': 'python',
    'sh': 'bash',
    'shell': 'bash',
    'zsh': 'bash',
    'yml': 'yaml',
    'html': 'xml',
    'htm': 'xml',
    'svg': 'xml',
    'c++': 'cpp',
    'cc': 'cpp',
    'cxx': 'cpp',
    'c#': 'cs',
    'csharp': 'cs',
    'kt': 'kotlin',
    'rb': 'ruby',
    'rs': 'rust',
    'md': 'markdown',
    'docker': 'dockerfile',
    'objc': 'objectivec',
    'ps1': 'powershell',
    'txt': 'plaintext',
    'text': 'plaintext',
    'plain': 'plaintext',
  };

  static final Map<String, String?> _resolvedLanguageCache =
      <String, String?>{};

  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copyCode() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) {
      return;
    }
    _resetTimer?.cancel();
    setState(() {
      _copied = true;
    });
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) {
        return;
      }
      setState(() {
        _copied = false;
      });
    });
  }

  String? _resolveSafeLanguage(String rawLanguage) {
    final String normalized = rawLanguage.trim().toLowerCase();
    final String candidate = normalized.isEmpty
        ? 'plaintext'
        : (_languageAliases[normalized] ?? normalized);

    if (_resolvedLanguageCache.containsKey(candidate)) {
      return _resolvedLanguageCache[candidate];
    }

    String? resolved;
    try {
      highlight.parse('', language: candidate);
      resolved = candidate;
    } catch (_) {
      try {
        highlight.parse('', language: 'plaintext');
        resolved = 'plaintext';
      } catch (_) {
        resolved = null;
      }
    }

    if (_resolvedLanguageCache.length < 128) {
      _resolvedLanguageCache[candidate] = resolved;
    }
    return resolved;
  }

  Map<String, TextStyle> _buildHighlightTheme() {
    final Map<String, TextStyle> base =
        widget.isDark ? atomOneDarkTheme : githubTheme;
    final Map<String, TextStyle> copy = Map<String, TextStyle>.of(base);
    final TextStyle? rootStyle = copy['root'];
    copy['root'] = (rootStyle ?? const TextStyle()).copyWith(
      backgroundColor: Colors.transparent,
    );
    return copy;
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = widget.colorScheme;
    final bool isDark = widget.isDark;
    final String headerLabel = widget.rawLanguage.trim().isNotEmpty
        ? widget.rawLanguage.trim().toLowerCase()
        : 'code';
    final String? safeLanguage = _resolveSafeLanguage(widget.rawLanguage);

    final Color containerBackground = isDark
        ? colorScheme.surfaceContainerLowest
        : colorScheme.surfaceContainerLow;
    final Color headerBackground = isDark
        ? colorScheme.surfaceContainer
        : colorScheme.surfaceContainerHigh.withAlpha(140);

    const TextStyle codeTextStyle = TextStyle(
      fontFamily: 'monospace',
      fontSize: 13,
      height: 1.5,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Container(
        width: double.infinity,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: containerBackground,
          borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: headerBackground,
                border: Border(
                  bottom: BorderSide(color: colorScheme.outlineVariant),
                ),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.code_rounded,
                    size: 14,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      headerLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: widget.textTheme.labelSmall?.copyWith(
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: widget.code.isEmpty
                          ? null
                          : () {
                              unawaited(_copyCode());
                            },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          child: _copied
                              ? Row(
                                  key: const ValueKey<String>('copied'),
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(
                                      Icons.check_rounded,
                                      size: 14,
                                      color: colorScheme.primary,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Copied',
                                      style:
                                          widget.textTheme.labelSmall?.copyWith(
                                        color: colorScheme.primary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                )
                              : Row(
                                  key: const ValueKey<String>('copy'),
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(
                                      Icons.content_copy_rounded,
                                      size: 14,
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Copy',
                                      style:
                                          widget.textTheme.labelSmall?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (widget.code.isEmpty)
              const SizedBox(height: 28)
            else
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: safeLanguage != null
                    ? HighlightView(
                        widget.code,
                        language: safeLanguage,
                        theme: _buildHighlightTheme(),
                        padding: const EdgeInsets.all(14),
                        tabSize: 2,
                        textStyle: codeTextStyle,
                      )
                    : Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          widget.code,
                          style: codeTextStyle.copyWith(
                            color: colorScheme.onSurface,
                          ),
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}
