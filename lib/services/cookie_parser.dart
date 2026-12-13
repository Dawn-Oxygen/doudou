import 'dart:convert';

/// 从用户粘贴的内容中提取并归一化 Cookie。
///
/// 支持常见的复制来源：
/// - 浏览器开发者工具里复制的纯 Cookie 字符串（`a=b; c=d`）；
/// - `Cookie:` 请求头或多行请求头；
/// - cURL 命令（`-H 'cookie: ...'`、`--cookie '...'`、`-b '...'`）；
/// - Application → Cookies 面板的制表符表格；
/// - Cookie 插件导出的 JSON（`[{name, value, ...}]` 或 `{name: value}`）。
///
/// 返回 `name=value` 以 `; ` 连接的标准 Cookie 头；无法识别时返回 `null`。
String? extractCookie(String input) {
  final text = input.trim();
  if (text.isEmpty) return null;

  final fromJson = _fromJson(text);
  if (fromJson != null) return fromJson;

  final header = RegExp(
    r'''(?:^|\s|;|,|"|')(?:cookie)["']?\s*[:=]\s*["']?([^"'\r\n]+)''',
    caseSensitive: false,
  ).firstMatch(text);
  if (header != null) {
    final parsed = _normalize(header.group(1)!);
    if (parsed != null) return parsed;
  }

  final flag = RegExp(
    r'''(?:--cookie|-b)\s+["']([^"']+)["']''',
    caseSensitive: false,
  ).firstMatch(text);
  if (flag != null) {
    final parsed = _normalize(flag.group(1)!);
    if (parsed != null) return parsed;
  }

  return _normalize(text);
}

/// 解析 Cookie 插件导出的 JSON：数组、单条对象、name→value 映射，
/// 以及 Playwright 存储态里的 `{cookies: [...]}`。
String? _fromJson(String text) {
  final first = text.codeUnitAt(0);
  if (first != 0x5B && first != 0x7B) return null; // [ 或 {
  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return null;
  }
  final pairs = <String>[];
  final seen = <String>{};

  void addPair(Object? name, Object? value) {
    if (name is! String || value is! String) return;
    final key = name.trim();
    final val = value.trim();
    if (val.isEmpty || !_isName(key)) return;
    if (_attributeNames.contains(key.toLowerCase())) return;
    if (!seen.add(key)) return;
    pairs.add('$key=$val');
  }

  void walk(Object? node) {
    if (node is List) {
      for (final item in node) {
        walk(item);
      }
      return;
    }
    if (node is! Map) return;
    final name = node['name'];
    final value = node['value'];
    if (name is String && value is String) {
      addPair(name, value);
      return;
    }
    final cookies = node['cookies'];
    if (cookies is List) walk(cookies);
    for (final entry in node.entries) {
      if (entry.value is String) addPair(entry.key, entry.value);
    }
  }

  walk(decoded);
  if (pairs.isEmpty) return null;
  return pairs.join('; ');
}

final _namePattern = RegExp(r'^[A-Za-z0-9_\-\.]+$');

/// Cookie 头里不会出现、但在表格或完整头信息里可能粘进来的属性名。
const _attributeNames = {
  'path',
  'domain',
  'expires',
  'max-age',
  'secure',
  'httponly',
  'samesite',
  'priority',
  'partitioned',
};

String? _normalize(String input) {
  var text = input.trim();
  while (text.length >= 2 &&
      ((text.startsWith('"') && text.endsWith('"')) ||
          (text.startsWith("'") && text.endsWith("'")))) {
    text = text.substring(1, text.length - 1).trim();
  }

  final pairs = <String>[];
  final seen = <String>{};
  for (var line in text.split(RegExp(r'[;\n]'))) {
    line = line.trim();
    if (line.isEmpty) continue;
    if (line.contains('\t')) {
      final cells = line.split('\t').map((cell) => cell.trim()).toList();
      if (cells.length >= 2 && _isName(cells.first) && cells[1].isNotEmpty) {
        line = '${cells.first}=${cells[1]}';
      }
    }
    final index = line.indexOf('=');
    if (index <= 0) continue;
    final name = line.substring(0, index).trim();
    final value = line.substring(index + 1).trim();
    if (value.isEmpty || !_isName(name)) continue;
    if (_attributeNames.contains(name.toLowerCase())) continue;
    if (!seen.add(name)) continue;
    pairs.add('$name=$value');
  }
  if (pairs.isEmpty) return null;
  return pairs.join('; ');
}

bool _isName(String value) => _namePattern.hasMatch(value);
