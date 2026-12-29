import 'dart:convert';

import 'package:archive/archive.dart';

/// 真 .xlsx（Office Open XML）编解码，纯离线、无新依赖（复用 archive）。
///
/// 写出：标准 zip 包（[Content_Types].xml / workbook / worksheet /
/// styles），文本用 inlineStr、数字用数值单元格，金额带 0.00 数字格式，
/// Excel / WPS / Numbers 可直接打开编辑。
/// 读入：解析首个工作表，支持 sharedStrings、inlineStr、公式缓存值、
/// 布尔与数值单元格（Excel/WPS 另存的文件均可读）。
class Xlsx {
  /// 数值单元格包装：decimals=2 时套用 0.00 格式（金额）。
  static XlsxNum money(int cents) => XlsxNum(cents / 100, decimals: 2);
  static XlsxNum qty(double v) => XlsxNum(v);

  static String _esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      // XML 1.0 非法控制字符剔除，避免 Excel 报文件损坏
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

  static String _colName(int col) {
    var n = col + 1;
    var s = '';
    while (n > 0) {
      final r = (n - 1) % 26;
      s = String.fromCharCode(65 + r) + s;
      n = (n - 1) ~/ 26;
    }
    return s;
  }

  static String _numText(num v) {
    if (v is int) return '$v';
    if (v == v.roundToDouble() && v.abs() < 1e15) return '${v.toInt()}';
    return v.toString();
  }

  /// rows 每格可为 String / num / XlsxNum / null。首行按表头加粗底纹并冻结。
  static List<int> encode(List<List<Object?>> rows,
      {String sheetName = 'Sheet1'}) {
    final maxCols =
        rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    // 列宽按内容估算（中文按 2 宽），封顶防超长文本撑爆
    final widths = List<double>.filled(maxCols, 10);
    for (final row in rows) {
      for (var i = 0; i < row.length; i++) {
        final v = row[i];
        final text = v == null
            ? ''
            : v is XlsxNum
                ? _numText(v.value)
                : '$v';
        var w = 2.0;
        for (final ch in text.runes) {
          w += ch > 0x2E7F ? 2 : 1;
        }
        if (w > widths[i]) widths[i] = w > 42 ? 42 : w;
      }
    }

    final sheet = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n')
      ..write('<worksheet xmlns="http://schemas.openxmlformats.org/'
          'spreadsheetml/2006/main">')
      ..write('<sheetViews><sheetView workbookViewId="0">'
          '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" '
          'state="frozen"/><selection pane="bottomLeft" '
          'activeCell="A2" sqref="A2"/></sheetView></sheetViews>')
      ..write('<sheetFormatPr defaultRowHeight="15"/>');
    if (maxCols > 0) {
      sheet.write('<cols>');
      for (var i = 0; i < maxCols; i++) {
        sheet.write('<col min="${i + 1}" max="${i + 1}" '
            'width="${widths[i].toStringAsFixed(1)}" customWidth="1"/>');
      }
      sheet.write('</cols>');
    }
    sheet.write('<sheetData>');
    for (var r = 0; r < rows.length; r++) {
      sheet.write('<row r="${r + 1}">');
      final row = rows[r];
      for (var c = 0; c < row.length; c++) {
        final v = row[c];
        if (v == null || (v is String && v.isEmpty)) continue;
        final ref = '${_colName(c)}${r + 1}';
        if (v is XlsxNum) {
          final style = v.decimals == 2 ? ' s="2"' : '';
          sheet.write('<c r="$ref"$style><v>${_numText(v.value)}</v></c>');
        } else if (v is num) {
          sheet.write('<c r="$ref"><v>${_numText(v)}</v></c>');
        } else {
          final style = r == 0 ? ' s="1"' : '';
          sheet.write('<c r="$ref"$style t="inlineStr"><is>'
              '<t xml:space="preserve">${_esc('$v')}</t></is></c>');
        }
      }
      sheet.write('</row>');
    }
    sheet.write('</sheetData>');
    if (rows.length > 1 && maxCols > 0) {
      sheet.write('<autoFilter ref="A1:${_colName(maxCols - 1)}${rows.length}"/>');
    }
    sheet.write('</worksheet>');

    final safeSheet = _esc(sheetName.isEmpty ? 'Sheet1' : sheetName);
    final files = <String, String>{
      '[Content_Types].xml': '<?xml version="1.0" encoding="UTF-8" '
          'standalone="yes"?>\n<Types xmlns="http://schemas.openxmlformats.'
          'org/package/2006/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.'
          'openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>'
          '<Override PartName="/xl/workbook.xml" ContentType="application/'
          'vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
          '<Override PartName="/xl/worksheets/sheet1.xml" '
          'ContentType="application/vnd.openxmlformats-officedocument.'
          'spreadsheetml.worksheet+xml"/>'
          '<Override PartName="/xl/styles.xml" ContentType="application/'
          'vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
          '</Types>',
      '_rels/.rels': '<?xml version="1.0" encoding="UTF-8" '
          'standalone="yes"?>\n<Relationships xmlns="http://schemas.'
          'openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.'
          'org/officeDocument/2006/relationships/officeDocument" '
          'Target="xl/workbook.xml"/></Relationships>',
      'xl/workbook.xml': '<?xml version="1.0" encoding="UTF-8" '
          'standalone="yes"?>\n<workbook xmlns="http://schemas.'
          'openxmlformats.org/spreadsheetml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/'
          '2006/relationships"><sheets>'
          '<sheet name="$safeSheet" sheetId="1" r:id="rId1"/>'
          '</sheets></workbook>',
      'xl/_rels/workbook.xml.rels': '<?xml version="1.0" encoding="UTF-8" '
          'standalone="yes"?>\n<Relationships xmlns="http://schemas.'
          'openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.'
          'org/officeDocument/2006/relationships/worksheet" '
          'Target="worksheets/sheet1.xml"/>'
          '<Relationship Id="rId2" Type="http://schemas.openxmlformats.'
          'org/officeDocument/2006/relationships/styles" '
          'Target="styles.xml"/></Relationships>',
      'xl/styles.xml': '<?xml version="1.0" encoding="UTF-8" '
          'standalone="yes"?>\n<styleSheet xmlns="http://schemas.'
          'openxmlformats.org/spreadsheetml/2006/main">'
          '<numFmts count="1"><numFmt numFmtId="164" formatCode="0.00"/>'
          '</numFmts>'
          '<fonts count="2"><font><sz val="11"/><name val="Calibri"/></font>'
          '<font><b/><sz val="11"/><color rgb="FFFFFFFF"/>'
          '<name val="Calibri"/></font></fonts>'
          '<fills count="3"><fill><patternFill patternType="none"/></fill>'
          '<fill><patternFill patternType="gray125"/></fill>'
          '<fill><patternFill patternType="solid">'
          '<fgColor rgb="FF14532D"/><bgColor rgb="FF14532D"/>'
          '</patternFill></fill></fills>'
          '<borders count="1"><border/></borders>'
          '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" '
          'borderId="0"/></cellStyleXfs>'
          '<cellXfs count="3">'
          '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
          '<xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" '
          'applyFont="1" applyFill="1"/>'
          '<xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" '
          'applyNumberFormat="1"/>'
          '</cellXfs>'
          '<cellStyles count="1">'
          '<cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>'
          '</styleSheet>',
      'xl/worksheets/sheet1.xml': sheet.toString(),
    };
    final archive = Archive();
    files.forEach((name, content) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    });
    return ZipEncoder().encode(archive) ?? <int>[];
  }

  static String _unescape(String s) {
    var out = s
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'");
    out = out.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'),
        (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)));
    out = out.replaceAllMapped(
        RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m.group(1)!)));
    return out.replaceAll('&amp;', '&');
  }

  static String _attr(String attrs, String name) {
    final m = RegExp('(?:^|\\s)(?:\\w+:)?$name="([^"]*)"').firstMatch(attrs);
    return m == null ? '' : _unescape(m.group(1)!);
  }

  static int _colIndex(String ref) {
    var idx = 0;
    for (final ch in ref.runes) {
      if (ch >= 65 && ch <= 90) {
        idx = idx * 26 + (ch - 64);
      } else if (ch >= 97 && ch <= 122) {
        idx = idx * 26 + (ch - 96);
      } else {
        break;
      }
    }
    return idx - 1;
  }

  /// 解析首个工作表为文本行（数值格转十进制文本，整数不带 .0）。
  /// 非 xlsx / 损坏抛 FormatException（中文提示）。
  static List<List<String>> decode(List<int> bytes) {
    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw const FormatException('不是有效的 xlsx 文件');
    }
    final parts = <String, String>{};
    for (final f in archive.files) {
      if (!f.isFile) continue;
      try {
        parts[f.name.replaceAll('\\', '/')] =
            utf8.decode(f.content as List<int>, allowMalformed: true);
      } catch (_) {
        // 二进制部件（图片等）忽略
      }
    }
    // 共享字符串
    final shared = <String>[];
    final ss = parts['xl/sharedStrings.xml'];
    if (ss != null) {
      for (final si in RegExp(r'<(?:\w+:)?si(?:\s[^>]*)?>(.*?)</(?:\w+:)?si>',
              dotAll: true)
          .allMatches(ss)) {
        final buf = StringBuffer();
        for (final t in RegExp(r'<(?:\w+:)?t(?:\s[^>]*)?>(.*?)</(?:\w+:)?t>',
                dotAll: true)
            .allMatches(si.group(1)!)) {
          buf.write(_unescape(t.group(1)!));
        }
        shared.add(buf.toString());
      }
    }
    // 首个工作表路径：workbook.xml 的 sheet r:id -> workbook rels Target
    var sheetPath = 'xl/worksheets/sheet1.xml';
    final workbook = parts['xl/workbook.xml'] ?? '';
    final rels = parts['xl/_rels/workbook.xml.rels'] ?? '';
    final sheetTag =
        RegExp(r'<(?:\w+:)?sheet\s([^>]*?)/?>').firstMatch(workbook);
    if (sheetTag != null) {
      final rid = _attr(sheetTag.group(1)!, 'id');
      for (final rel in RegExp(r'<Relationship\s([^>]*?)/?>').allMatches(rels)) {
        if (_attr(rel.group(1)!, 'Id') == rid) {
          var target = _attr(rel.group(1)!, 'Target');
          if (target.startsWith('/')) target = target.substring(1);
          sheetPath = target.startsWith('xl/') ? target : 'xl/$target';
          break;
        }
      }
    }
    var sheetXml = parts[sheetPath];
    if (sheetXml == null) {
      final candidates = parts.keys
          .where((k) => k.startsWith('xl/worksheets/') && k.endsWith('.xml'))
          .toList()
        ..sort();
      if (candidates.isEmpty) {
        throw const FormatException('xlsx 里没有工作表');
      }
      sheetXml = parts[candidates.first];
    }
    final rows = <List<String>>[];
    for (final rowMatch in RegExp(
            r'<(?:\w+:)?row(?:\s[^>]*)?>(.*?)</(?:\w+:)?row>',
            dotAll: true)
        .allMatches(sheetXml!)) {
      final cells = <int, String>{};
      var maxCol = -1;
      var nextCol = 0;
      for (final cellMatch in RegExp(
              r'<(?:\w+:)?c\s([^>]*?)(?:/>|>(.*?)</(?:\w+:)?c>)',
              dotAll: true)
          .allMatches(rowMatch.group(1)!)) {
        final attrs = cellMatch.group(1)!;
        final inner = cellMatch.group(2) ?? '';
        final ref = _attr(attrs, 'r');
        final col = ref.isEmpty ? nextCol : _colIndex(ref);
        nextCol = col + 1;
        final type = _attr(attrs, 't');
        var value = '';
        if (type == 'inlineStr') {
          final buf = StringBuffer();
          for (final t in RegExp(r'<(?:\w+:)?t(?:\s[^>]*)?>(.*?)</(?:\w+:)?t>',
                  dotAll: true)
              .allMatches(inner)) {
            buf.write(_unescape(t.group(1)!));
          }
          value = buf.toString();
        } else {
          final vMatch =
              RegExp(r'<(?:\w+:)?v>(.*?)</(?:\w+:)?v>', dotAll: true)
                  .firstMatch(inner);
          final raw = vMatch == null ? '' : _unescape(vMatch.group(1)!).trim();
          if (type == 's') {
            final i = int.tryParse(raw) ?? -1;
            value = (i >= 0 && i < shared.length) ? shared[i] : '';
          } else if (type == 'b') {
            value = raw == '1' ? 'TRUE' : 'FALSE';
          } else if (type == 'str' || type == 'e') {
            value = raw;
          } else if (raw.isNotEmpty) {
            final n = double.tryParse(raw);
            value = n == null
                ? raw
                : (n == n.roundToDouble() && n.abs() < 1e15
                    ? '${n.toInt()}'
                    : '$n');
          }
        }
        cells[col] = value;
        if (col > maxCol) maxCol = col;
      }
      rows.add(List<String>.generate(maxCol + 1, (i) => cells[i] ?? ''));
    }
    // 去掉尾部全空行
    while (rows.isNotEmpty && rows.last.every((c) => c.trim().isEmpty)) {
      rows.removeLast();
    }
    if (rows.isEmpty) throw const FormatException('xlsx 工作表是空的');
    return rows;
  }
}

class XlsxNum {
  final double value;
  final int decimals;
  const XlsxNum(this.value, {this.decimals = 0});
}
