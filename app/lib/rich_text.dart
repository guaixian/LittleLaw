import 'dart:convert';

import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import 'theme/glass_tokens.dart';
import 'widgets/app_icon.dart';

/// ---------------------------------------------------------------------------
/// Telegram 式消息富文本:数据模型 + Markdown 解析 + 渲染 + 输入工具条。
///
/// 模型:[RichEntity] 的 offset/length 以 Dart String 的 UTF-16 code unit
/// 计(与 TextSelection / substring 一致,emoji 占 2)。
/// [RichEntity.data] 语义:link=url,mention=用户名(不含 @),
/// hashtag=话题名(不含 #),codeBlock=语言名(可空),其余为 null。
///
/// JSON 紧凑格式:单个 entity 为 `[type, offset, length, data?]`,
/// 如 `["bold",0,3]`、`["link",5,4,"https://x.com"]`;
/// [entitiesToJson] 产出其列表,[entitiesFromJson] 容错解析
/// (也接受 map 形式 `{type,offset,length,data}` 与 JSON 字符串,
/// 坏条目跳过,顶层坏数据返回空列表)。
///
/// Markdown:[parseMarkdown] 支持 **粗**、*斜*、__下划线__、~~删除线~~、
/// `等宽`、```lang 代码块、> 引用行、||剧透||、[文字](url),
/// 并自动识别裸 URL / @提及 / #话题。`\*` 等反斜杠转义基本支持;
/// 未闭合标记按纯文本保留,不吞字。
///
/// 已知降级:引用内不解析代码块/嵌套引用;行内代码不支持双反引号;
/// 交叉嵌套(如 **a *b** c*)按最先闭合处理,剩余标记留作纯文本。
/// ---------------------------------------------------------------------------

enum RichEntityType {
  bold,
  italic,
  underline,
  strikethrough,
  code,
  codeBlock,
  quote,
  spoiler,
  link,
  mention,
  hashtag,
}

/// 一段富文本标注。不可变,值相等。
class RichEntity {
  const RichEntity(this.type, this.offset, this.length, [this.data]);

  final RichEntityType type;

  /// UTF-16 code unit 偏移。
  final int offset;
  final int length;

  /// link=url / mention=用户名 / hashtag=话题名 / codeBlock=语言。
  final String? data;

  int get end => offset + length;

  /// 紧凑格式 `[type, offset, length, data?]`。
  List<Object?> toJson() => [type.name, offset, length, ?data];

  /// 容错解析:list 形式或 map 形式;非法返回 null。
  static RichEntity? fromJson(Object? raw) {
    Object? typeRaw, offsetRaw, lengthRaw, dataRaw;
    if (raw is List) {
      if (raw.length < 3) return null;
      typeRaw = raw[0];
      offsetRaw = raw[1];
      lengthRaw = raw[2];
      dataRaw = raw.length > 3 ? raw[3] : null;
    } else if (raw is Map) {
      typeRaw = raw['type'] ?? raw['t'];
      offsetRaw = raw['offset'] ?? raw['o'];
      lengthRaw = raw['length'] ?? raw['l'];
      dataRaw = raw['data'] ?? raw['d'];
    } else {
      return null;
    }
    final type = RichEntityType.values.asNameMap()[typeRaw];
    final offset = offsetRaw is num ? offsetRaw.toInt() : null;
    final length = lengthRaw is num ? lengthRaw.toInt() : null;
    if (type == null || offset == null || length == null) return null;
    if (offset < 0 || length <= 0) return null;
    return RichEntity(type, offset, length, dataRaw is String ? dataRaw : null);
  }

  @override
  bool operator ==(Object other) =>
      other is RichEntity &&
      other.type == type &&
      other.offset == offset &&
      other.length == length &&
      other.data == data;

  @override
  int get hashCode => Object.hash(type, offset, length, data);

  @override
  String toString() => 'RichEntity(${type.name},$offset,$length,$data)';
}

/// entity 列表 → 紧凑 JSON 结构(可直接 jsonEncode 存库/上网)。
List<List<Object?>> entitiesToJson(List<RichEntity> entities) => [
  for (final e in entities) e.toJson(),
];

/// 容错解析:[raw] 可为 List、JSON 字符串或 null;坏数据返回空列表,
/// 列表内坏条目跳过、好条目保留。
List<RichEntity> entitiesFromJson(Object? raw) {
  Object? value = raw;
  if (value is String) {
    if (value.trim().isEmpty) return const [];
    try {
      value = jsonDecode(value);
    } catch (_) {
      return const [];
    }
  }
  if (value is! List) return const [];
  return [for (final item in value) ?RichEntity.fromJson(item)];
}

// ---------------------------------------------------------------------------
// 自动识别:裸 URL / @提及 / #话题
// ---------------------------------------------------------------------------

final _urlRe = RegExp(r'''(?:https?://|www\.)[^\s<>"'，。；：！？、·…）】》」』”’]+''');
final _mentionRe = RegExp(r'@([A-Za-z0-9_一-鿿぀-ヿ가-힯]+)');
final _hashtagRe = RegExp(r'#([A-Za-z0-9_一-鿿぀-ヿ가-힯]+)');
final _wordCharRe = RegExp(r'[A-Za-z0-9_]');
final _allDigitsRe = RegExp(r'^[0-9]+$');

/// 在纯文本中识别裸 URL/@/#。[skip] 区间内(code/link 等)不识别。
/// 结果按 offset 升序、互不重叠(URL 优先于其内部的 @/#)。
List<RichEntity> detectInlineEntities(
  String text, {
  List<RichEntity> skip = const [],
}) {
  final found = <RichEntity>[];

  for (final m in _urlRe.allMatches(text)) {
    var end = m.end;
    // 修剪句尾标点与不配对的右括号。
    while (end > m.start && '.,;:!?'.contains(text[end - 1])) {
      end--;
    }
    for (final pair in const [(')', '('), (']', '['), ('}', '{')]) {
      while (end > m.start &&
          text[end - 1] == pair.$1 &&
          text.substring(m.start, end).split(pair.$2).length <=
              text.substring(m.start, end).split(pair.$1).length - 1) {
        end--;
      }
    }
    if (end <= m.start) continue;
    final raw = text.substring(m.start, end);
    // www. 后必须还有内容;scheme 后同理。
    if (raw == 'www.' || raw.endsWith('://')) continue;
    found.add(
      RichEntity(
        RichEntityType.link,
        m.start,
        end - m.start,
        raw.startsWith('www.') ? 'https://$raw' : raw,
      ),
    );
  }

  void scan(RegExp re, RichEntityType type, String blockers) {
    for (final m in re.allMatches(text)) {
      final name = m.group(1)!;
      if (_allDigitsRe.hasMatch(name)) continue;
      if (m.start > 0) {
        final prev = text[m.start - 1];
        // 邮箱 a@b、词中 # 等不识别。
        if (_wordCharRe.hasMatch(prev) || blockers.contains(prev)) continue;
      }
      found.add(RichEntity(type, m.start, m.end - m.start, name));
    }
  }

  scan(_mentionRe, RichEntityType.mention, '@.');
  scan(_hashtagRe, RichEntityType.hashtag, '#');

  found.sort((a, b) {
    final byStart = a.offset.compareTo(b.offset);
    return byStart != 0 ? byStart : b.length.compareTo(a.length);
  });
  final result = <RichEntity>[];
  var coveredUntil = -1;
  for (final e in found) {
    if (e.offset < coveredUntil) continue;
    final inSkip = skip.any((s) => e.offset < s.end && s.offset < e.end);
    if (inSkip) continue;
    result.add(e);
    coveredUntil = e.end;
  }
  return result;
}

// ---------------------------------------------------------------------------
// Markdown 解析
// ---------------------------------------------------------------------------

/// 解析 Markdown,返回 (纯文本, entities)。entities 按 offset 升序
/// (同 offset 长者在前),offset 以纯文本的 UTF-16 code unit 计。
(String, List<RichEntity>) parseMarkdown(String input) {
  final parser = _Parser()..parseBlocks(input);
  final text = parser.out.toString();
  final skip = parser.entities.where(
    (e) =>
        e.type == RichEntityType.code ||
        e.type == RichEntityType.codeBlock ||
        e.type == RichEntityType.link,
  );
  final all =
      [
        ...parser.entities,
        ...detectInlineEntities(text, skip: [...skip]),
      ]..sort((a, b) {
        final byStart = a.offset.compareTo(b.offset);
        return byStart != 0 ? byStart : b.length.compareTo(a.length);
      });
  return (text, all);
}

class _Parser {
  final StringBuffer out = StringBuffer();
  final List<RichEntity> entities = [];

  /// 块级:代码块 / 引用行 / 普通段落(段内行内解析,可跨行)。
  void parseBlocks(String input) {
    final lines = input.split('\n');
    var first = true;
    void segment(void Function() emit) {
      if (!first) out.write('\n');
      first = false;
      emit();
    }

    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      if (_isFence(line)) {
        final close = _findFenceClose(lines, i + 1);
        if (close < 0) {
          // 未闭合代码块:剩余全部按纯文本,不吞字。
          segment(() => out.write(lines.sublist(i).join('\n')));
          return;
        }
        final lang = line.substring(3).trim().split(RegExp(r'\s+')).first;
        final content = lines.sublist(i + 1, close).join('\n');
        segment(() {
          final start = out.length;
          out.write(content);
          entities.add(
            RichEntity(
              RichEntityType.codeBlock,
              start,
              content.length,
              lang.isEmpty ? null : lang,
            ),
          );
        });
        i = close + 1;
      } else if (line.startsWith('>')) {
        final quoted = <String>[];
        while (i < lines.length && lines[i].startsWith('>')) {
          var s = lines[i].substring(1);
          if (s.startsWith(' ')) s = s.substring(1);
          quoted.add(s);
          i++;
        }
        segment(() {
          final start = out.length;
          parseInline(quoted.join('\n'));
          if (out.length > start) {
            entities.add(
              RichEntity(RichEntityType.quote, start, out.length - start),
            );
          }
        });
      } else {
        final chunk = <String>[];
        while (i < lines.length &&
            !lines[i].startsWith('>') &&
            !_isFence(lines[i])) {
          chunk.add(lines[i]);
          i++;
        }
        segment(() => parseInline(chunk.join('\n')));
      }
    }
  }

  bool _isFence(String line) =>
      line.startsWith('```') && !line.substring(3).contains('`');

  int _findFenceClose(List<String> lines, int from) {
    for (var i = from; i < lines.length; i++) {
      if (lines[i].trim().startsWith('```')) return i;
    }
    return -1;
  }

  static const _escapable = r'\*_~`|>[]()#@';

  /// 行内解析:结果追加到 [out],entity offset 为 out 坐标。
  void parseInline(String src) {
    var i = 0;
    while (i < src.length) {
      final c = src[i];
      if (c == '\\' && i + 1 < src.length && _escapable.contains(src[i + 1])) {
        out.write(src[i + 1]);
        i += 2;
      } else if (c == '`') {
        i = _tryCode(src, i);
      } else if (src.startsWith('**', i)) {
        i = _tryWrap(src, i, '**', RichEntityType.bold);
      } else if (c == '*') {
        i = _tryWrap(src, i, '*', RichEntityType.italic);
      } else if (src.startsWith('__', i)) {
        i = _tryWrap(src, i, '__', RichEntityType.underline);
      } else if (src.startsWith('~~', i)) {
        i = _tryWrap(src, i, '~~', RichEntityType.strikethrough);
      } else if (src.startsWith('||', i)) {
        i = _tryWrap(src, i, '||', RichEntityType.spoiler);
      } else if (c == '[') {
        i = _tryLink(src, i);
      } else {
        out.write(c);
        i++;
      }
    }
  }

  int _tryCode(String src, int i) {
    // 双反引号以上(非块级围栏)按纯文本。
    if (src.startsWith('``', i)) {
      var j = i;
      while (j < src.length && src[j] == '`') {
        j++;
      }
      out.write(src.substring(i, j));
      return j;
    }
    final close = src.indexOf('`', i + 1);
    final newline = src.indexOf('\n', i + 1);
    if (close <= i + 1 || (newline >= 0 && newline < close)) {
      out.write('`');
      return i + 1;
    }
    final start = out.length;
    out.write(src.substring(i + 1, close));
    entities.add(RichEntity(RichEntityType.code, start, close - i - 1));
    return close + 1;
  }

  int _tryWrap(String src, int i, String delim, RichEntityType type) {
    final close = _findCloser(src, i + delim.length, delim);
    if (close < 0) {
      out.write(delim);
      return i + delim.length;
    }
    final start = out.length;
    parseInline(src.substring(i + delim.length, close));
    entities.add(RichEntity(type, start, out.length - start));
    return close + delim.length;
  }

  int _tryLink(String src, int i) {
    final mid = src.indexOf('](', i + 1);
    final close = mid < 0 ? -1 : src.indexOf(')', mid + 2);
    if (mid <= i + 1 || close <= mid + 2) {
      out.write('[');
      return i + 1;
    }
    final url = src.substring(mid + 2, close);
    if (url.contains(RegExp(r'\s'))) {
      out.write('[');
      return i + 1;
    }
    final start = out.length;
    parseInline(src.substring(i + 1, mid));
    entities.add(
      RichEntity(RichEntityType.link, start, out.length - start, url),
    );
    return close + 1;
  }

  /// 找闭合标记;内容为空或首尾空白的候选跳过(避免 `2 * 3 * 4` 误判)。
  int _findCloser(String src, int start, String delim) {
    var j = start;
    while (j < src.length) {
      if (src[j] == '\\') {
        j += 2;
        continue;
      }
      // 斜体闭合搜索跳过嵌套粗体 **...**。
      if (delim == '*' && src.startsWith('**', j)) {
        final close = _findCloser(src, j + 2, '**');
        j = close < 0 ? j + 2 : close + 2;
        continue;
      }
      if (src.startsWith(delim, j)) {
        final content = src.substring(start, j);
        if (content.isEmpty ||
            content.trimLeft() != content ||
            content.trimRight() != content) {
          j += delim.length;
          continue;
        }
        // **粗 *斜***:闭合候选落在 *** 前两颗且内层单星未配对时,
        // 右移一颗,让最后一颗收尾内层斜体。
        if (delim == '**' &&
            j + 2 < src.length &&
            src[j + 2] == '*' &&
            _singleStarCount(content).isOdd) {
          j++;
          continue;
        }
        return j;
      }
      j++;
    }
    return -1;
  }

  int _singleStarCount(String s) {
    var count = 0;
    var i = 0;
    while (i < s.length) {
      if (s[i] == '\\') {
        i += 2;
      } else if (s.startsWith('**', i)) {
        i += 2;
      } else {
        if (s[i] == '*') count++;
        i++;
      }
    }
    return count;
  }
}

// ---------------------------------------------------------------------------
// 渲染
// ---------------------------------------------------------------------------

/// 富文本消息正文。codeBlock/quote 块级渲染,其余行内 TextSpan 组合;
/// spoiler 默认遮罩,点击显现;[entities] 为空时自动识别裸 URL/@/#。
class RichMessageText extends StatefulWidget {
  const RichMessageText({
    super.key,
    required this.text,
    this.entities,
    this.baseStyle,
    this.linkColor,
    this.onLinkTap,
    this.onMentionTap,
    this.onHashtagTap,
    this.onCopyCode,
    this.selectable = false,
  });

  final String text;
  final List<RichEntity>? entities;
  final TextStyle? baseStyle;

  /// 链接/提及/话题色;默认皮肤 accent。
  final Color? linkColor;

  /// 参数为完整 URL(www. 已补 https://)。
  final void Function(String url)? onLinkTap;

  /// 参数为用户名,不含 @。
  final void Function(String username)? onMentionTap;

  /// 参数为话题名,不含 #。
  final void Function(String tag)? onHashtagTap;

  /// 代码块复制后回调(已写入剪贴板),参数为代码原文。
  final void Function(String code)? onCopyCode;

  /// 是否包裹 SelectionArea(默认关,避免与气泡长按菜单冲突)。
  final bool selectable;

  @override
  State<RichMessageText> createState() => _RichMessageTextState();
}

class _RichMessageTextState extends State<RichMessageText> {
  final Set<int> _revealedSpoilers = {};
  final Set<int> _copiedBlocks = {};
  List<TapGestureRecognizer> _recognizers = [];

  @override
  void didUpdateWidget(RichMessageText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      _revealedSpoilers.clear();
      _copiedBlocks.clear();
    }
  }

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers = [];

    final palette = GlassPalette.of(context);
    final base = DefaultTextStyle.of(context).style.merge(widget.baseStyle);
    final style = base.color == null
        ? base.copyWith(color: palette.textPrimary)
        : base;
    final linkColor = widget.linkColor ?? palette.accent;

    final text = widget.text;
    var entities = (widget.entities == null || widget.entities!.isEmpty)
        ? detectInlineEntities(text)
        : widget.entities!;
    entities = [
      for (final e in entities)
        if (e.offset >= 0 && e.length > 0 && e.offset < text.length) e,
    ];

    final blocks = <RichEntity>[];
    var blockCoveredUntil = -1;
    final sortedBlocks =
        entities
            .where(
              (e) =>
                  e.type == RichEntityType.codeBlock ||
                  e.type == RichEntityType.quote,
            )
            .toList()
          ..sort((a, b) => a.offset.compareTo(b.offset));
    for (final b in sortedBlocks) {
      if (b.offset < blockCoveredUntil) continue; // 重叠块只取先到者
      blocks.add(b);
      blockCoveredUntil = b.end;
    }

    Widget inline(int start, int end) => RichText(
      text: TextSpan(
        style: style,
        children: _inlineSpans(start, end, entities, palette, style, linkColor),
      ),
    );

    final pieces = <Widget>[];
    var cursor = 0;
    for (final block in blocks) {
      if (block.offset > cursor) {
        var s = cursor, e = block.offset;
        if (cursor > 0 && text[s] == '\n') s++;
        if (e > s && text[e - 1] == '\n') e--;
        if (e > s) pieces.add(inline(s, e));
      }
      pieces.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: block.type == RichEntityType.codeBlock
              ? _codeBlock(block, palette, style)
              : _quoteBlock(block, entities, palette, style, linkColor, inline),
        ),
      );
      cursor = block.end.clamp(0, text.length);
    }
    if (cursor < text.length) {
      var s = cursor;
      if (blocks.isNotEmpty && text[s] == '\n') s++;
      if (s < text.length) pieces.add(inline(s, text.length));
    }
    if (pieces.isEmpty) pieces.add(inline(0, text.length));

    final body = pieces.length == 1
        ? pieces.single
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: pieces,
          );
    return widget.selectable ? SelectionArea(child: body) : body;
  }

  Widget _blockShell({
    required GlassPalette palette,
    required Color barColor,
    required Color background,
    required Widget child,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: Container(
              width: 3,
              decoration: BoxDecoration(
                color: barColor,
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(8),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
            child: child,
          ),
        ],
      ),
    );
  }

  Widget _quoteBlock(
    RichEntity block,
    List<RichEntity> entities,
    GlassPalette palette,
    TextStyle style,
    Color linkColor,
    Widget Function(int, int) inline,
  ) {
    return _blockShell(
      palette: palette,
      barColor: linkColor,
      background: linkColor.withValues(alpha: 0.08),
      child: inline(block.offset, block.end.clamp(0, widget.text.length)),
    );
  }

  Widget _codeBlock(RichEntity block, GlassPalette palette, TextStyle style) {
    final code = widget.text.substring(
      block.offset,
      block.end.clamp(0, widget.text.length),
    );
    final copied = _copiedBlocks.contains(block.offset);
    final mono = style.copyWith(
      fontFamily: 'monospace',
      fontFamilyFallback: const ['Menlo', 'Consolas', 'Courier New'],
      fontSize: (style.fontSize ?? 15) * 0.92,
    );
    return _blockShell(
      palette: palette,
      barColor: palette.textMuted,
      background: palette.textPrimary.withValues(alpha: 0.06),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                block.data ?? '代码',
                style: style.copyWith(
                  fontSize: 11,
                  color: palette.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 10),
              Tooltip(
                message: '复制代码',
                child: Semantics(
                  button: true,
                  label: '复制代码',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () async {
                      await Clipboard.setData(ClipboardData(text: code));
                      widget.onCopyCode?.call(code);
                      if (mounted) {
                        setState(() => _copiedBlocks.add(block.offset));
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: AppGlyph(
                        copied
                            ? Icons.check_rounded
                            : Icons.content_copy_rounded,
                        size: 14,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          RichText(
            text: TextSpan(text: code, style: mono),
          ),
        ],
      ),
    );
  }

  /// [start,end) 区间内的行内 spans:按 entity 边界切分后逐段合并样式,
  /// 相邻同样式段合并,长文本 span 数与 entity 数同阶。
  List<TextSpan> _inlineSpans(
    int start,
    int end,
    List<RichEntity> entities,
    GlassPalette palette,
    TextStyle base,
    Color linkColor,
  ) {
    final relevant = entities
        .where(
          (e) =>
              e.type != RichEntityType.codeBlock &&
              e.type != RichEntityType.quote &&
              e.offset < end &&
              start < e.end,
        )
        .toList();
    final bounds = <int>{start, end};
    for (final e in relevant) {
      bounds.add(e.offset.clamp(start, end));
      bounds.add(e.end.clamp(start, end));
    }
    final sorted = bounds.toList()..sort();

    final spans = <TextSpan>[];
    String? lastKey;
    for (var k = 0; k + 1 < sorted.length; k++) {
      final s = sorted[k], e = sorted[k + 1];
      if (e <= s) continue;
      final active = relevant
          .where((x) => x.offset <= s && e <= x.end)
          .toList();
      final (style, recognizer, key) = _spanStyle(
        active,
        palette,
        base,
        linkColor,
      );
      final chunk = widget.text.substring(s, e);
      if (spans.isNotEmpty && key == lastKey) {
        final prev = spans.removeLast();
        spans.add(
          TextSpan(
            text: (prev.text ?? '') + chunk,
            style: prev.style,
            recognizer: prev.recognizer,
          ),
        );
      } else {
        spans.add(TextSpan(text: chunk, style: style, recognizer: recognizer));
        lastKey = key;
      }
    }
    return spans;
  }

  (TextStyle, TapGestureRecognizer?, String) _spanStyle(
    List<RichEntity> active,
    GlassPalette palette,
    TextStyle base,
    Color linkColor,
  ) {
    bool has(RichEntityType t) => active.any((e) => e.type == t);
    RichEntity? first(RichEntityType t) {
      for (final e in active) {
        if (e.type == t) return e;
      }
      return null;
    }

    var style = base;
    if (has(RichEntityType.code)) {
      style = style.copyWith(
        fontFamily: 'monospace',
        fontFamilyFallback: const ['Menlo', 'Consolas', 'Courier New'],
        fontSize: (base.fontSize ?? 15) * 0.92,
        backgroundColor: palette.textPrimary.withValues(alpha: 0.08),
      );
    }
    if (has(RichEntityType.bold)) {
      style = style.copyWith(fontWeight: FontWeight.bold);
    }
    if (has(RichEntityType.italic)) {
      style = style.copyWith(fontStyle: FontStyle.italic);
    }
    final decorations = <TextDecoration>[
      if (has(RichEntityType.underline)) TextDecoration.underline,
      if (has(RichEntityType.strikethrough)) TextDecoration.lineThrough,
    ];

    final link = first(RichEntityType.link);
    final mention = first(RichEntityType.mention);
    final hashtag = first(RichEntityType.hashtag);
    if (link != null) {
      style = style.copyWith(color: linkColor);
      decorations.add(TextDecoration.underline);
    } else if (mention != null || hashtag != null) {
      style = style.copyWith(color: linkColor, fontWeight: FontWeight.w600);
    }
    if (decorations.isNotEmpty) {
      style = style.copyWith(decoration: TextDecoration.combine(decorations));
    }

    final spoiler = first(RichEntityType.spoiler);
    final spoilerHidden =
        spoiler != null && !_revealedSpoilers.contains(spoiler.offset);
    if (spoiler != null) {
      style = spoilerHidden
          // 透明字 + 模糊影 + 底色块,模拟 Telegram 剧透遮罩。
          ? style.copyWith(
              color: Colors.transparent,
              backgroundColor: palette.textPrimary.withValues(alpha: 0.12),
              shadows: [
                Shadow(
                  color: (base.color ?? palette.textPrimary).withValues(
                    alpha: 0.55,
                  ),
                  blurRadius: 7,
                ),
              ],
            )
          : style.copyWith(
              backgroundColor: palette.textPrimary.withValues(alpha: 0.08),
            );
    }

    TapGestureRecognizer? recognizer;
    String actionKey = '';
    void Function()? onTap;
    if (spoilerHidden) {
      actionKey = 'spoiler@${spoiler.offset}';
      onTap = () => setState(() => _revealedSpoilers.add(spoiler.offset));
    } else if (link != null && widget.onLinkTap != null) {
      final url = link.data ?? widget.text.substring(link.offset, link.end);
      actionKey = 'link@$url';
      onTap = () => widget.onLinkTap!(url);
    } else if (mention != null && widget.onMentionTap != null) {
      final name =
          mention.data ??
          widget.text.substring(mention.offset + 1, mention.end);
      actionKey = 'mention@$name';
      onTap = () => widget.onMentionTap!(name);
    } else if (hashtag != null && widget.onHashtagTap != null) {
      final tag =
          hashtag.data ??
          widget.text.substring(hashtag.offset + 1, hashtag.end);
      actionKey = 'hashtag@$tag';
      onTap = () => widget.onHashtagTap!(tag);
    }
    if (onTap != null) {
      recognizer = TapGestureRecognizer()..onTap = onTap;
      _recognizers.add(recognizer);
    }

    final key = '${style.hashCode}|$actionKey';
    return (style, recognizer, key);
  }
}

// ---------------------------------------------------------------------------
// 输入格式化工具条
// ---------------------------------------------------------------------------

/// 把 controller 选区用 Markdown 标记包裹;无选区插入 [placeholder] 并选中它;
/// 已被同一标记包裹时改为去包裹(切换)。选区始终落在内层文字上。
void wrapSelectionWithMarkdown(
  TextEditingController controller,
  String prefix,
  String suffix, {
  String placeholder = '文本',
}) {
  final text = controller.text;
  var sel = controller.selection;
  if (!sel.isValid) {
    sel = TextSelection.collapsed(offset: text.length);
  }
  final start = sel.start, end = sel.end;

  // 已包裹 → 去包裹。
  if (start >= prefix.length &&
      end + suffix.length <= text.length &&
      text.substring(start - prefix.length, start) == prefix &&
      text.substring(end, end + suffix.length) == suffix &&
      start < end) {
    final inner = text.substring(start, end);
    controller.value = TextEditingValue(
      text: text.replaceRange(
        start - prefix.length,
        end + suffix.length,
        inner,
      ),
      selection: TextSelection(
        baseOffset: start - prefix.length,
        extentOffset: end - prefix.length,
      ),
    );
    return;
  }

  final inner = start == end ? placeholder : text.substring(start, end);
  controller.value = TextEditingValue(
    text: text.replaceRange(start, end, '$prefix$inner$suffix'),
    selection: TextSelection(
      baseOffset: start + prefix.length,
      extentOffset: start + prefix.length + inner.length,
    ),
  );
}

class _FormatAction {
  const _FormatAction(this.label, this.icon, this.apply);
  final String label;
  final IconData icon;
  final void Function(TextEditingController) apply;
}

TextSelection _validSelection(TextEditingController c) => c.selection.isValid
    ? c.selection
    : TextSelection.collapsed(offset: c.text.length);

void _applyLink(TextEditingController c) {
  final text = c.text;
  final sel = _validSelection(c);
  if (sel.start == sel.end) {
    const placeholder = '链接文字';
    const inserted = '[$placeholder](https://)';
    c.value = TextEditingValue(
      text: text.replaceRange(sel.start, sel.end, inserted),
      selection: TextSelection(
        baseOffset: sel.start + 1,
        extentOffset: sel.start + 1 + placeholder.length,
      ),
    );
  } else {
    final inner = text.substring(sel.start, sel.end);
    const url = 'https://';
    c.value = TextEditingValue(
      text: text.replaceRange(sel.start, sel.end, '[$inner]($url)'),
      selection: TextSelection(
        baseOffset: sel.start + inner.length + 3,
        extentOffset: sel.start + inner.length + 3 + url.length,
      ),
    );
  }
}

void _applyQuote(TextEditingController c) {
  final text = c.text;
  final sel = _validSelection(c);
  if (text.isEmpty) {
    const placeholder = '引用';
    c.value = const TextEditingValue(
      text: '> $placeholder',
      selection: TextSelection(baseOffset: 2, extentOffset: 2 + 2),
    );
    return;
  }
  final lineStart = sel.start == 0
      ? 0
      : text.lastIndexOf('\n', sel.start - 1) + 1;
  var lineEnd = text.indexOf('\n', sel.end);
  if (lineEnd < 0) lineEnd = text.length;
  final block = text.substring(lineStart, lineEnd);
  final quoted = block.split('\n').map((l) => '> $l').join('\n');
  c.value = TextEditingValue(
    text: text.replaceRange(lineStart, lineEnd, quoted),
    selection: TextSelection(
      baseOffset: sel.start + 2,
      extentOffset: sel.end + (quoted.length - block.length),
    ),
  );
}

void _applyCodeBlock(TextEditingController c) {
  final text = c.text;
  final sel = _validSelection(c);
  final inner = sel.start == sel.end
      ? '代码'
      : text.substring(sel.start, sel.end);
  final before = sel.start > 0 && text[sel.start - 1] != '\n' ? '\n' : '';
  final after = sel.end < text.length && text[sel.end] != '\n' ? '\n' : '';
  final inserted = '$before```\n$inner\n```$after';
  final innerStart = sel.start + before.length + 4;
  c.value = TextEditingValue(
    text: text.replaceRange(sel.start, sel.end, inserted),
    selection: TextSelection(
      baseOffset: innerStart,
      extentOffset: innerStart + inner.length,
    ),
  );
}

final _formatActions = <_FormatAction>[
  _FormatAction(
    '粗体',
    Icons.format_bold_rounded,
    (c) => wrapSelectionWithMarkdown(c, '**', '**', placeholder: '粗体'),
  ),
  _FormatAction(
    '斜体',
    Icons.format_italic_rounded,
    (c) => wrapSelectionWithMarkdown(c, '*', '*', placeholder: '斜体'),
  ),
  _FormatAction(
    '下划线',
    Icons.format_underlined_rounded,
    (c) => wrapSelectionWithMarkdown(c, '__', '__', placeholder: '下划线'),
  ),
  _FormatAction(
    '删除线',
    Icons.format_strikethrough_rounded,
    (c) => wrapSelectionWithMarkdown(c, '~~', '~~', placeholder: '删除线'),
  ),
  _FormatAction(
    '等宽代码',
    Icons.code_rounded,
    (c) => wrapSelectionWithMarkdown(c, '`', '`', placeholder: '代码'),
  ),
  _FormatAction('代码块', Icons.terminal_rounded, _applyCodeBlock),
  _FormatAction('引用', Icons.format_quote_rounded, _applyQuote),
  _FormatAction(
    '剧透',
    Icons.visibility_off_rounded,
    (c) => wrapSelectionWithMarkdown(c, '||', '||', placeholder: '剧透'),
  ),
  _FormatAction('链接', Icons.link_rounded, _applyLink),
];

/// 输入格式化工具条:横排玻璃风小按钮,点击以 Markdown 标记包裹选区。
class FormatToolbar extends StatelessWidget {
  const FormatToolbar({super.key, required this.controller, this.onChanged});

  final TextEditingController controller;

  /// 每次格式化后回调(父级可借此刷新发送按钮/预览)。
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = GlassPalette.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final action in _formatActions) ...[
            Tooltip(
              message: action.label,
              child: Semantics(
                button: true,
                label: action.label,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    action.apply(controller);
                    onChanged?.call();
                  },
                  child: Container(
                    width: 34,
                    height: 30,
                    decoration: BoxDecoration(
                      color: palette.cardTop.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: palette.cardBorder),
                    ),
                    child: Center(
                      child: AppGlyph(
                        action.icon,
                        size: 17,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }
}
