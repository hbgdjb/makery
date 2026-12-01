/// Splits a long assistant reply into independently renderable Markdown
/// chunks at safe top-level blank lines.
///
/// Boundaries only land on a blank line that is outside fenced code blocks and
/// where the next non-empty line starts a new top-level block. Lists,
/// blockquotes, tables, indented code and HTML continue in the same chunk, so a
/// split never breaks Markdown structure. A single huge block (one fence or one
/// paragraph) stays whole; correctness wins over laziness there.
library;

List<String> splitMarkdownChunks(String text, {int target = 3500}) {
  if (target <= 0 || text.length <= target) return <String>[text];
  final lines = text.split('\n');
  final chunks = <String>[];
  var buffer = <String>[];
  var length = 0;
  var fence = '';

  for (var i = 0; i < lines.length; i += 1) {
    final line = lines[i];
    final fenceMarker = _fenceMarker(line);
    if (fenceMarker != null) {
      if (fence.isEmpty) {
        fence = fenceMarker;
      } else if (fenceMarker[0] == fence[0] &&
          fenceMarker.length >= fence.length) {
        fence = '';
      }
    }
    buffer.add(line);
    length += line.length + 1;
    if (fence.isNotEmpty) continue;
    // Split only after enough content and only on a blank line.
    if (line.trim().isNotEmpty || length < target) continue;
    final next = _nextNonEmpty(lines, i + 1);
    if (next == null || !_startsTopLevelBlock(next)) continue;
    final chunk = _trimBlankEdges(buffer);
    if (chunk.isEmpty) {
      buffer = <String>[];
      length = 0;
      continue;
    }
    chunks.add(chunk.join('\n'));
    buffer = <String>[];
    length = 0;
  }

  final tail = _trimBlankEdges(buffer);
  if (tail.isNotEmpty) chunks.add(tail.join('\n'));
  if (chunks.length <= 1) return <String>[text];
  return chunks;
}

/// Returns a fence marker (` ``` ` / `~~~`, three or more) when the line opens
/// or closes a fenced code block.
String? _fenceMarker(String line) {
  final trimmed = line.trimLeft();
  if (trimmed.length < 3) return null;
  final match = RegExp(r'^(`{3,}|~{3,})').firstMatch(trimmed);
  return match?.group(1);
}

String? _nextNonEmpty(List<String> lines, int start) {
  for (var i = start; i < lines.length; i += 1) {
    if (lines[i].trim().isNotEmpty) return lines[i].trim();
  }
  return null;
}

/// Whether [line] can begin a fresh top-level Markdown block. Conservative: any
/// construct that might continue a previous block returns false.
bool _startsTopLevelBlock(String line) {
  if (line.isEmpty) return false;
  final first = line.codeUnitAt(0);
  if (first == 0x20 || first == 0x09) return false; // indented continuation
  final char = line[0];
  if (char == '>' || char == '|' || char == '<') return false;
  if (char == '-' || char == '*' || char == '+') {
    // A horizontal rule is a new block; a list marker is not a safe boundary.
    return RegExp(r'^([-*_])\s*\1\s*\1').hasMatch(line.trim());
  }
  if (RegExp(r'^\d+[.)]\s').hasMatch(line)) return false;
  return true;
}

List<String> _trimBlankEdges(List<String> lines) {
  var start = 0;
  var end = lines.length;
  while (start < end && lines[start].trim().isEmpty) {
    start += 1;
  }
  while (end > start && lines[end - 1].trim().isEmpty) {
    end -= 1;
  }
  return lines.sublist(start, end);
}
