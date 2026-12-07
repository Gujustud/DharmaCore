import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:qr/qr.dart';

import 'models.dart';

/// Label printing for Brother PT-P910BT (18mm bin tags + 18mm tool tags).
/// Bin labels: tool name + BIN + QR. Tool tags: name + LBH/TL blanks (or filled).
/// Material labels: code / identity / length, QR = piece id.
/// Android: Bluetooth via Brother SDK. Web/desktop Chrome: system print dialog.
class LabelPrintService {
  static const _channel = MethodChannel('com.sscadcam.dharmacore/label_printer');

  /// Build short bin code from location path (bin number only, e.g. A-A-1-4).
  /// [pathNames] = ordered list from root to leaf, e.g. ["Toolbox A", "Drawer A", "Row 1", "Bin 4"].
  static String pathToBinCode(List<String> pathNames) {
    if (pathNames.isEmpty) return '';
    return pathNames.map((name) {
      final parts = name.trim().split(RegExp(r'\s+'));
      return parts.isEmpty ? name : parts.last;
    }).join('-');
  }

  /// Build path names (root → leaf) for a [location] using [allLocations].
  static List<String> getPathNames(Location location, List<Location> allLocations) {
    final names = <String>[];
    Location? current = location;
    while (current != null) {
      names.insert(0, current.name);
      if (current.parentId == null || current.parentId!.isEmpty) break;
      try {
        current = allLocations.firstWhere((l) => l.id == current!.parentId);
      } catch (_) {
        break;
      }
    }
    return names;
  }

  /// Generate bin code for a bin-type [location] (bin number only for label).
  static String getBinCodeForLocation(Location location, List<Location> allLocations) {
    return pathToBinCode(getPathNames(location, allLocations));
  }

  /// Pixels across 18mm tape for P910 fallback / web (~360 dpi).
  /// Android P910 uses [preferredLabelHeightPx] → 236 (256 minus side margins).
  static const int labelHeightPx = 256;

  /// Pixels across 12mm (~1/2") tape for P910 fallback / web (~360 dpi).
  /// Android P910 uses [preferredLabelHeightPx] → 150 (170 minus side margins).
  static const int labelHeightPx12mm = 170;

  /// P710/P715 18mm: 112-dot printable band at 180 dpi minus 2-dot side margins.
  static const int labelHeightPxP710 = 108;

  /// P710/P715 12mm: 70-dot printable band minus 2-dot side margins.
  static const int labelHeightPx12mmP710 = 66;

  /// Soft cap while laying out bitmaps (before PDF scales to [targetLabelLengthMm]).
  static const int maxLabelWidthPx = 1600;

  static const double tapeHeightMm18 = 18;
  static const double tapeHeightMm12 = 12;
  static const double _dpi = 360;

  /// Fixed along-tape length for the Windows / Chrome → Brother print path.
  ///
  /// Set the P910BT Printing Preferences **Length** once to this value (and
  /// paper **18 mm**). Every PDF page is this long. Labels are padded (or
  /// shrunk only if needed) to that length at full tape height so Windows
  /// does not crop, and short names keep tablet-matching type size.
  static const double targetLabelLengthMm = 70;

  /// Max along-tape length for 18mm tool-tag stickers (physical tag limit).
  static const double targetToolTagLengthMm = 65;

  /// Trim trailing blank tape: keep ink + [rightPad] px only.
  static img.Image _cropLabelToContent(img.Image image, {int rightPad = 16}) {
    final maxX = _contentMaxX(image);
    if (maxX < 0) return image;
    final newW = (maxX + rightPad + 1).clamp(1, image.width);
    if (newW >= image.width) return image;
    return img.copyCrop(image, x: 0, y: 0, width: newW, height: image.height);
  }

  /// Flatten anti-aliased grays to pure B/W for crisp TZe thermal output.
  static img.Image _toStrictBlackWhite(img.Image src, {int threshold = 160}) {
    final white = img.ColorRgba8(255, 255, 255, 255);
    final black = img.ColorRgba8(0, 0, 0, 255);
    for (var y = 0; y < src.height; y++) {
      for (var x = 0; x < src.width; x++) {
        final p = src.getPixel(x, y);
        final lum = (p.r + p.g + p.b) / 3;
        src.setPixel(x, y, lum < threshold ? black : white);
      }
    }
    return src;
  }

  static TextPainter _labelTextPainter(
    String text, {
    required double fontSize,
    FontWeight weight = FontWeight.w700,
    double letterSpacing = 0,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'NotoSans',
          fontWeight: weight,
          fontSize: fontSize,
          letterSpacing: letterSpacing,
          color: const Color(0xFF000000),
          height: 1.05,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxLabelWidthPx.toDouble());
    return painter;
  }

  /// Rows (top, bottom-exclusive) that actually contain ink, relative to the
  /// painter origin. Line boxes carry ascent/descent whitespace that wastes
  /// most of a 70-dot 12mm tape.
  static Future<(double, double)> _inkRows(TextPainter painter) async {
    final w = math.max(1, painter.width.ceil());
    final h = math.max(1, painter.height.ceil());
    final recorder = ui.PictureRecorder();
    painter.paint(Canvas(recorder), Offset.zero);
    final picture = recorder.endRecording();
    final image = await picture.toImage(w, h);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    picture.dispose();
    image.dispose();
    if (data == null) return (0.0, h.toDouble());
    int? top;
    var bottom = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (data.getUint8((y * w + x) * 4 + 3) > 96) {
          top ??= y;
          bottom = y + 1;
          break;
        }
      }
    }
    if (top == null) return (0.0, h.toDouble());
    return (top.toDouble(), bottom.toDouble());
  }

  static Future<Uint8List> _canvasLabelToPng({
    required int imageWidth,
    required int imageHeight,
    required void Function(Canvas canvas) paint,
    int rightPad = 12,
  }) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, imageWidth.toDouble(), imageHeight.toDouble()),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    paint(canvas);
    final picture = recorder.endRecording();
    final rendered =
        await picture.toImage(imageWidth, imageHeight);
    final byteData =
        await rendered.toByteData(format: ui.ImageByteFormat.png);
    picture.dispose();
    rendered.dispose();
    final raw = byteData?.buffer.asUint8List() ?? Uint8List(0);
    final decoded = img.decodePng(raw);
    if (decoded == null) return raw;
    final bw = _toStrictBlackWhite(decoded);
    final cropped = _cropLabelToContent(bw, rightPad: rightPad);
    return Uint8List.fromList(img.encodePng(cropped));
  }

  static void _paintQr(
    Canvas canvas, {
    required QrImage qrImage,
    required int moduleCount,
    required int modulePx,
    required double originX,
    required double originY,
  }) {
    final paint = Paint()..color = const Color(0xFF000000);
    for (var row = 0; row < moduleCount; row++) {
      for (var col = 0; col < moduleCount; col++) {
        if (!qrImage.isDark(row, col)) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            originX + col * modulePx,
            originY + row * modulePx,
            modulePx.toDouble(),
            modulePx.toDouble(),
          ),
          paint,
        );
      }
    }
  }

  /// Cross-tape pixel height for the preferred paired Brother (P710→108, P910→256).
  static Future<int> preferredLabelHeightPx({double tapeHeightMm = tapeHeightMm18}) async {
    final fallback =
        tapeHeightMm <= 12.5 ? labelHeightPx12mm : labelHeightPx;
    if (kIsWeb || !androidUseBrotherSdk) return fallback;
    try {
      final dots = await _channel.invokeMethod<int>('preferredTapeDots', {
        'tapeMm': tapeHeightMm.round(),
      });
      if (dots != null && dots >= 48 && dots <= 300) return dots;
    } catch (e) {
      debugPrint('preferredTapeDots: $e');
    }
    return fallback;
  }

  static TextStyle _binLabelTextStyle(double fontSize) => TextStyle(
        fontFamily: 'NotoSans',
        fontWeight: FontWeight.w700,
        fontSize: fontSize,
        color: const Color(0xFF000000),
        height: 1.1,
      );

  static double _measureLabelLine(String text, double fontSize) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: _binLabelTextStyle(fontSize)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    return painter.width;
  }

  /// Split [name] into at most 2 lines that fit [maxWidth] at [fontSize].
  /// Prefers breaks at space / underscore, packing as much as possible on
  /// line 1 while both lines stay within [maxWidth] (QR gap already in that).
  static List<String> _wrapToolNameTwoLines(
    String name,
    double fontSize,
    double maxWidth,
  ) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return [''];
    if (_measureLabelLine(trimmed, fontSize) <= maxWidth) return [trimmed];

    final breakAt = <int>{};
    for (var i = 1; i < trimmed.length; i++) {
      final ch = trimmed[i];
      final prev = trimmed[i - 1];
      if (ch == ' ' || ch == '_' || prev == '_' || prev == ' ' || prev == '-') {
        breakAt.add(i);
      }
    }
    if (breakAt.isEmpty) {
      breakAt.add((trimmed.length / 2).round().clamp(1, trimmed.length - 1));
    }

    String? best1;
    String? best2;
    var bestW1 = -1.0;
    for (final i in breakAt) {
      final a = trimmed.substring(0, i).trim();
      var b = trimmed.substring(i).trim();
      if (a.isEmpty || b.isEmpty) continue;
      if (_measureLabelLine(a, fontSize) > maxWidth) continue;
      if (_measureLabelLine(b, fontSize) > maxWidth) {
        // Ellipsis line 2 until it fits.
        while (b.length > 1 &&
            _measureLabelLine('$b…', fontSize) > maxWidth) {
          b = b.substring(0, b.length - 1);
        }
        b = '$b…';
        if (_measureLabelLine(b, fontSize) > maxWidth) continue;
      }
      // Pack as much as possible on line 1 (still within textMax / QR gap).
      final w1 = _measureLabelLine(a, fontSize);
      if (w1 > bestW1) {
        bestW1 = w1;
        best1 = a;
        best2 = b;
      }
    }

    if (best1 != null && best2 != null) return [best1, best2];

    // Hard mid split + ellipsis fallback.
    var cut = (trimmed.length / 2).floor().clamp(1, trimmed.length - 1);
    var a = trimmed.substring(0, cut).trim();
    var b = trimmed.substring(cut).trim();
    while (a.isNotEmpty && _measureLabelLine(a, fontSize) > maxWidth) {
      a = a.substring(0, a.length - 1);
    }
    while (b.isNotEmpty && _measureLabelLine('$b…', fontSize) > maxWidth) {
      b = b.substring(0, b.length - 1);
    }
    if (b.isNotEmpty) b = '$b…';
    return [
      a.isEmpty ? '…' : a,
      b.isEmpty ? '…' : b,
    ];
  }

  /// Generate label as PNG bytes: BIN + tool name + QR.
  /// Renders bundled NotoSans into a bitmap — Brother PT Bluetooth is raster-only
  /// (no live font/text commands for freeform labels).
  ///
  /// Layout fits a [targetLabelLengthMm] sticker at tape height: **BIN** (and QR)
  /// stay full size; the tool **name** wraps to 2 lines and shrinks if needed.
  /// Canvas is always full Length: text left, QR hard-right (gap grows for
  /// short names instead of packing QR beside the text).
  static Future<Uint8List> generateLabelImage({
    required String toolName,
    required String binCode,
    int? width,
    int? height,
  }) async {
    // TEXT top-aligned. QR vertically centered. Scale layout to [imageHeight]
    // so P710 (112) fills the tape instead of squashing a 256px P910 canvas.
    final imageHeight = height ?? labelHeightPx;
    final s = imageHeight / labelHeightPx; // 1.0 on P910, ~0.44 on P710
    final leftMargin = math.max(6.0, 14.0 * s);
    final rightMargin = math.max(6, (16 * s).round());
    final qrVerticalMargin = math.max(2, (4 * s).round());
    final minGap = math.max(16.0, 72.0 * s);
    // Full-size BIN; name starts large and may shrink to fit Length budget.
    final binFontSize = math.max(22.0, imageHeight * 0.36);
    final nameFontMax = math.max(18.0, imageHeight * 0.28);
    final nameFontMin = math.max(11.0, imageHeight * 0.14);
    final edgePad = math.max(2.0, imageHeight * 0.05);

    // Full along-tape px for Windows Length (70mm) at this tape height.
    final maxAlongPx = math.max(
      80,
      (imageHeight * targetLabelLengthMm / tapeHeightMm18).round(),
    );
    final imageWidth = width ?? maxAlongPx;

    final qrMaxSide = imageHeight - 2 * qrVerticalMargin;

    final binNumber = binCode.contains('-')
        ? binCode.substring(binCode.lastIndexOf('-') + 1)
        : binCode;
    final qrData = '$toolName\nBIN: $binNumber';
    final qrCode = QrCode.fromData(
      data: qrData,
      errorCorrectLevel: QrErrorCorrectLevel.L,
    );
    final qrImage = QrImage(qrCode);
    final qrModuleCount = qrImage.moduleCount;
    final qrModulePixel = (qrMaxSide / qrModuleCount).floor().clamp(1, 40);
    final qrSize = qrModuleCount * qrModulePixel;
    final qrY = (imageHeight - qrSize) / 2;
    // QR pinned to the far right of the Length sticker.
    final qrX = (imageWidth - rightMargin - qrSize).toDouble();

    final binLine = 'BIN: $binNumber';
    final textMax = math.max(40.0, qrX - minGap - leftMargin);

    final binPainter = TextPainter(
      text: TextSpan(text: binLine, style: _binLabelTextStyle(binFontSize)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: textMax);
    final binBlockH = binPainter.height;
    final nameAvailH =
        math.max(8.0, imageHeight - edgePad - binBlockH - edgePad);

    var nameFontSize = nameFontMax;
    var nameLines = <String>[toolName.trim()];
    late TextPainter namePainter;
    for (var attempt = 0; attempt < 24; attempt++) {
      nameLines = _wrapToolNameTwoLines(toolName, nameFontSize, textMax);
      namePainter = TextPainter(
        text: TextSpan(
          children: [
            for (var i = 0; i < nameLines.length; i++)
              TextSpan(
                text: i == 0 ? nameLines[i] : '\n${nameLines[i]}',
                style: _binLabelTextStyle(nameFontSize),
              ),
          ],
        ),
        textDirection: TextDirection.ltr,
        maxLines: nameLines.length,
      )..layout(maxWidth: textMax);
      final widthOk = namePainter.width <= textMax + 0.5;
      final heightOk = namePainter.height <= nameAvailH + 0.5;
      if (widthOk && heightOk) break;
      if (nameFontSize <= nameFontMin + 0.05) break;
      nameFontSize = math.max(nameFontMin, nameFontSize * 0.92);
    }

    return _canvasLabelToPng(
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      rightPad: rightMargin,
      paint: (canvas) {
        binPainter.paint(canvas, Offset(leftMargin, edgePad));
        namePainter.paint(
          canvas,
          Offset(leftMargin, edgePad + binBlockH),
        );
        _paintQr(
          canvas,
          qrImage: qrImage,
          moduleCount: qrModuleCount,
          modulePx: qrModulePixel,
          originX: qrX,
          originY: qrY,
        );
      },
    );
  }

  /// PDF / driver page for [tapeHeightMm] (landscape: length × tape height).
  static PdfPageFormat _labelPageFormat({
    double tapeHeightMm = tapeHeightMm18,
    double lengthMm = targetLabelLengthMm,
  }) {
    return PdfPageFormat(
      lengthMm * PdfPageFormat.mm,
      tapeHeightMm * PdfPageFormat.mm,
      marginAll: 0,
    );
  }

  /// When false (`--dart-define=BROTHER_SDK_PRINT=false`), Android skips the
  /// Brother Bluetooth SDK and uses the system print sheet (useful on web /
  /// Windows only — Android's print sheet cannot see a BT PT-P910BT).
  static const bool androidUseBrotherSdk = bool.fromEnvironment(
    'BROTHER_SDK_PRINT',
    defaultValue: true,
  );

  /// Send a label PNG to the printer (Android Bluetooth) or system print (web).
  ///
  /// [tapeHeightMm] selects Brother tape (18 = bin + tool tags; 12 kept for SDK).
  ///
  /// Android: one-tap via Brother SDK in a separate `:brother_print` process.
  /// PT-P910BT is Bluetooth-only — Android's system print dialog will **not**
  /// list it (Brother Print Service Plugin is Wi‑Fi models only), so we do
  /// **not** fall back to that dialog on Android; errors surface to the UI.
  static Future<void> sendLabelPng(
    Uint8List pngBytes, {
    String jobName = 'label',
    double tapeHeightMm = tapeHeightMm18,
    double lengthMm = targetLabelLengthMm,
    int copies = 1,
    bool halfCut = false,
  }) async {
    final n = copies.clamp(1, 99);
    if (kIsWeb || !androidUseBrotherSdk) {
      await _sendViaSystemPrint(
        pngBytes,
        jobName: jobName,
        tapeHeightMm: tapeHeightMm,
        lengthMm: lengthMm,
        copies: n,
      );
      return;
    }
    // Pass Uint8List directly (becomes byte[] on Android) — not List<int>.
    // copies + halfCut → one strip with half-cuts between labels (P910).
    await _channel.invokeMethod<void>('printLabel', {
      'imageBytes': pngBytes,
      'tapeMm': tapeHeightMm.round(),
      'copies': n,
      'halfCut': halfCut,
    });
  }

  static Future<void> _sendViaSystemPrint(
    Uint8List pngBytes, {
    required String jobName,
    double tapeHeightMm = tapeHeightMm18,
    double lengthMm = targetLabelLengthMm,
    int copies = 1,
  }) async {
    final format = _labelPageFormat(
      tapeHeightMm: tapeHeightMm,
      lengthMm: lengthMm,
    );
    await Printing.layoutPdf(
      name: jobName,
      format: format,
      onLayout: (_) => _pngAsLabelPdf(
        pngBytes,
        tapeHeightMm: tapeHeightMm,
        lengthMm: lengthMm,
        copies: copies,
      ),
    );
  }

  /// Pad (or shrink) a label PNG to the pixel size of [lengthMm] × tape height
  /// so every web page uses the same aspect ratio and Height-fill scale.
  static Uint8List _normalizePngToWebPage(
    Uint8List pngBytes, {
    required double tapeHeightMm,
    required double lengthMm,
  }) {
    final defaultH = tapeHeightMm <= 12.5 ? labelHeightPx12mm : labelHeightPx;
    final decoded = img.decodePng(pngBytes);
    if (decoded == null) return pngBytes;
    final srcH = decoded.height <= 0 ? defaultH : decoded.height;
    final targetW =
        (srcH * lengthMm / tapeHeightMm).round().clamp(1, maxLabelWidthPx);
    if (decoded.width == targetW && decoded.height == srcH) {
      return pngBytes;
    }

    final white = img.ColorRgba8(255, 255, 255, 255);
    final out = img.Image(width: targetW, height: srcH);
    img.fill(out, color: white);

    if (decoded.width <= targetW) {
      // Full height type size (matches tablet); blank tape to the right.
      img.compositeImage(out, decoded, dstX: 0, dstY: 0);
    } else {
      // Wider than Length allows: uniform shrink so QR is not cropped.
      final newH =
          math.max(1, (srcH * targetW / decoded.width).round());
      final scaled = img.copyResize(
        decoded,
        width: targetW,
        height: newH,
        interpolation: img.Interpolation.nearest,
      );
      final dy = ((srcH - newH) / 2).floor();
      img.compositeImage(out, scaled, dstX: 0, dstY: dy);
    }
    return Uint8List.fromList(img.encodePng(out));
  }

  /// Layout a (normalized) label PNG: always fixed Length × tape, fill page.
  static ({
    PdfPageFormat page,
    double drawW,
    double drawH,
    double pageW,
    double pageH,
  }) _webLabelLayout({
    required double tapeHeightMm,
    required double lengthMm,
  }) {
    final page = _labelPageFormat(
      tapeHeightMm: tapeHeightMm,
      lengthMm: lengthMm,
    );
    return (
      page: page,
      drawW: page.width,
      drawH: page.height,
      pageW: page.width,
      pageH: page.height,
    );
  }

  /// Wrap PNG in a PDF for the browser → Brother print dialog.
  /// [copies] > 1 adds one page per sticker (half-cut is a driver setting on web).
  static Future<Uint8List> _pngAsLabelPdf(
    Uint8List pngBytes, {
    double tapeHeightMm = tapeHeightMm18,
    double lengthMm = targetLabelLengthMm,
    int copies = 1,
  }) async {
    final normalized = _normalizePngToWebPage(
      pngBytes,
      tapeHeightMm: tapeHeightMm,
      lengthMm: lengthMm,
    );
    final layout = _webLabelLayout(
      tapeHeightMm: tapeHeightMm,
      lengthMm: lengthMm,
    );
    final doc = pw.Document();
    final image = pw.MemoryImage(normalized);
    final n = copies.clamp(1, 99);
    for (var i = 0; i < n; i++) {
      doc.addPage(
        pw.Page(
          pageFormat: layout.page,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Container(
            width: layout.pageW,
            height: layout.pageH,
            alignment: pw.Alignment.centerLeft,
            child: pw.SizedBox(
              width: layout.drawW,
              height: layout.drawH,
              child: pw.Image(image, fit: pw.BoxFit.fill),
            ),
          ),
        ),
      );
    }
    return doc.save();
  }

  /// Leaf bin number from a path bin code (`A-A-1-191` → `191`).
  static int? leafBinNumber(String binCode) {
    final last = binCode.contains('-')
        ? binCode.substring(binCode.lastIndexOf('-') + 1)
        : binCode;
    final digits = RegExp(r'\d+').firstMatch(last.trim())?.group(0);
    return digits == null ? null : int.tryParse(digits);
  }

  /// Send tool bin label (Android or web system print) — 18mm tape.
  static Future<void> printLabel({
    required String toolName,
    required String binCode,
  }) async {
    final height = await preferredLabelHeightPx(tapeHeightMm: tapeHeightMm18);
    final pngBytes = await generateLabelImage(
      toolName: toolName,
      binCode: binCode,
      height: height,
    );
    await sendLabelPng(pngBytes, jobName: 'tool-$binCode');
  }

  /// Batch bin labels. Web/desktop: **one** multi-page PDF → single print
  /// dialog (pick P910). Android: sequential Bluetooth jobs.
  static Future<void> printBinLabelsBatch(
    List<({String toolName, String binCode})> labels, {
    void Function(int done, int total)? onProgress,
  }) async {
    if (labels.isEmpty) return;
    final height = await preferredLabelHeightPx(tapeHeightMm: tapeHeightMm18);
    final pngs = <Uint8List>[];
    for (var i = 0; i < labels.length; i++) {
      final item = labels[i];
      pngs.add(
        await generateLabelImage(
          toolName: item.toolName,
          binCode: item.binCode,
          height: height,
        ),
      );
      onProgress?.call(i + 1, labels.length);
    }

    final first = leafBinNumber(labels.first.binCode) ?? labels.first.binCode;
    final last = leafBinNumber(labels.last.binCode) ?? labels.last.binCode;
    final jobName = 'bins-$first-$last';

    if (kIsWeb || !androidUseBrotherSdk) {
      final format = _labelPageFormat(
        tapeHeightMm: tapeHeightMm18,
        lengthMm: targetLabelLengthMm,
      );
      await Printing.layoutPdf(
        name: jobName,
        format: format,
        onLayout: (_) => _pngsAsLabelPdf(
          pngs,
          tapeHeightMm: tapeHeightMm18,
          lengthMm: targetLabelLengthMm,
        ),
      );
      return;
    }

    for (var i = 0; i < pngs.length; i++) {
      await sendLabelPng(
        pngs[i],
        jobName: 'tool-${labels[i].binCode}',
        halfCut: i < pngs.length - 1,
      );
    }
  }

  /// One PDF page per label PNG (desktop Chrome → Brother).
  /// Fixed Length pages; pad short labels, shrink only if content exceeds Length.
  static Future<Uint8List> _pngsAsLabelPdf(
    List<Uint8List> pngBytesList, {
    double tapeHeightMm = tapeHeightMm18,
    double lengthMm = targetLabelLengthMm,
  }) async {
    final layout = _webLabelLayout(
      tapeHeightMm: tapeHeightMm,
      lengthMm: lengthMm,
    );
    final doc = pw.Document();
    for (final pngBytes in pngBytesList) {
      final normalized = _normalizePngToWebPage(
        pngBytes,
        tapeHeightMm: tapeHeightMm,
        lengthMm: lengthMm,
      );
      final image = pw.MemoryImage(normalized);
      doc.addPage(
        pw.Page(
          pageFormat: layout.page,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Container(
            width: layout.pageW,
            height: layout.pageH,
            alignment: pw.Alignment.centerLeft,
            child: pw.SizedBox(
              width: layout.drawW,
              height: layout.drawH,
              child: pw.Image(image, fit: pw.BoxFit.fill),
            ),
          ),
        ),
      );
    }
    return doc.save();
  }

  /// Hybrid QR for holder tags: deep link first (future in-app open), then
  /// readable lines any phone camera can show. [binCode] is abbreviated
  /// path like `A-C-2-279` (from [getBinCodeForLocation]).
  static String toolTagQrPayload({
    required String toolId,
    required String toolName,
    String? brand,
    String? modelNumber,
    String? lbh,
    String? tl,
    String? binCode,
  }) {
    final lines = <String>[
      'dharma://tool/${toolId.trim()}',
      toolName.trim(),
    ];
    final b = (brand ?? '').trim();
    final m = (modelNumber ?? '').trim();
    final lbhVal = (lbh ?? '').trim();
    final tlVal = (tl ?? '').trim();
    final bin = (binCode ?? '').trim();
    if (b.isNotEmpty) lines.add('Brand: $b');
    if (m.isNotEmpty) lines.add('Model: $m');
    if (lbhVal.isNotEmpty) lines.add('LBH: $lbhVal');
    if (tlVal.isNotEmpty) lines.add('TL: $tlVal');
    if (bin.isNotEmpty) lines.add('LOCATION: $bin');
    return lines.join('\n');
  }

  /// 18mm holder-tag sticker (max [targetToolTagLengthMm]): name + LBH/TL + QR.
  /// Fixed font sizes — one name line when it fits, two lines only when needed.
  /// Empty [lbh]/[tl] → sharpie blanks. QR = deep link + text (~90% tape height).
  static Future<Uint8List> generateToolTagLabelImage({
    required String toolName,
    required String toolId,
    String? lbh,
    String? tl,
    String? brand,
    String? modelNumber,
    String? binCode,
    int? width,
    int? height,
  }) async {
    final imageHeight = height ?? labelHeightPx;
    final s = imageHeight / labelHeightPx;
    final leftMargin = math.max(6.0, 12.0 * s);
    final rightMargin = math.max(6, (12 * s).round());
    final minGap = math.max(12.0, 28.0 * s);
    final edgePad = math.max(4.0, imageHeight * 0.05);

    final maxAlongPx = math.max(
      80,
      (imageHeight * targetToolTagLengthMm / tapeHeightMm18).round(),
    );
    final imageWidth = width ?? maxAlongPx;

    final lbhVal = (lbh ?? '').trim();
    final tlVal = (tl ?? '').trim();
    final brandVal = (brand ?? '').trim();
    final modelVal = (modelNumber ?? '').trim();
    final lbhLine = lbhVal.isEmpty ? 'LBH: ________' : 'LBH: $lbhVal';
    final tlLine = tlVal.isEmpty ? 'TL:  ________' : 'TL:  $tlVal';
    final brandLine = brandVal.isEmpty ? null : 'Brand: $brandVal';
    final modelLine = modelVal.isEmpty ? null : 'Model: $modelVal';

    final qrMaxSide = math.max(48, (imageHeight * 0.90).round());
    final qrData = toolTagQrPayload(
      toolId: toolId,
      toolName: toolName,
      brand: brand,
      modelNumber: modelNumber,
      lbh: lbh,
      tl: tl,
      binCode: binCode,
    );
    final qrCode = QrCode.fromData(
      data: qrData,
      errorCorrectLevel: QrErrorCorrectLevel.L,
    );
    final qrImage = QrImage(qrCode);
    final qrModuleCount = qrImage.moduleCount;
    final qrModulePixel = (qrMaxSide / qrModuleCount).floor().clamp(1, 40);
    final qrSize = qrModuleCount * qrModulePixel;
    final qrY = (imageHeight - qrSize) / 2;
    final qrX = (imageWidth - rightMargin - qrSize).toDouble();
    final textMax = math.max(40.0, qrX - minGap - leftMargin);

    // Name matches bin-label sizing. Meta (brand/model/LBH/TL) share one field
    // size and equal gaps; shrink name first, then field, until the column fits
    // on the tape (overflow was crushing Model→LBH spacing).
    final nameFontMax = math.max(18.0, imageHeight * 0.26);
    final nameFontMin = math.max(11.0, imageHeight * 0.14);
    final fieldFontMax = math.max(13.0, imageHeight * 0.15);
    final fieldFontMin = math.max(10.0, imageHeight * 0.11);
    // Fit within the QR’s vertical span so we can pin text top/bottom to it.
    final maxBlock = qrSize.toDouble();
    final minGapFloor = math.max(4.0, imageHeight * 0.025).roundToDouble();

    var nameFontSize = nameFontMax;
    var fieldFontSize = fieldFontMax;
    var nameLines = <String>[toolName.trim()];
    late List<TextPainter> namePainters;
    late List<TextPainter> metaPainters;

    List<String> buildMetaLines(double fieldSize) {
      String fitFieldLine(String line) {
        if (_measureLabelLine(line, fieldSize) <= textMax) return line;
        var t = line;
        while (t.length > 1 &&
            _measureLabelLine('$t…', fieldSize) > textMax) {
          t = t.substring(0, t.length - 1);
        }
        return '$t…';
      }

      return [
        if (brandLine != null) fitFieldLine(brandLine),
        if (modelLine != null) fitFieldLine(modelLine),
        lbhLine,
        tlLine,
      ];
    }

    for (var attempt = 0; attempt < 32; attempt++) {
      final metaLines = buildMetaLines(fieldFontSize);
      nameLines = _wrapToolNameTwoLines(toolName, nameFontSize, textMax);
      namePainters = [
        for (final line in nameLines)
          TextPainter(
            text: TextSpan(
              text: line,
              style: _binLabelTextStyle(nameFontSize),
            ),
            textDirection: TextDirection.ltr,
            maxLines: 1,
          )..layout(maxWidth: textMax),
      ];
      metaPainters = [
        for (final line in metaLines)
          TextPainter(
            text: TextSpan(
              text: line,
              style: _binLabelTextStyle(fieldFontSize),
            ),
            textDirection: TextDirection.ltr,
            maxLines: 1,
          )..layout(maxWidth: textMax),
      ];

      // Heights only — gaps are stretched later to match QR top/bottom.
      final linesH = [
        ...namePainters.map((p) => p.height),
        ...metaPainters.map((p) => p.height),
      ].fold<double>(0, (a, b) => a + b);
      final gaps = math.max(0, namePainters.length + metaPainters.length - 1);
      final h = linesH + gaps * minGapFloor;

      final maxW = [
        ...namePainters.map((p) => p.width),
        ...metaPainters.map((p) => p.width),
      ].fold<double>(0, math.max);
      final widthOk = maxW <= textMax + 0.5;
      final heightOk = h <= maxBlock + 0.5;
      if (widthOk && heightOk) break;

      // Shrink name and field together so meta stays readable while
      // the column still matches the QR height.
      final canName = nameFontSize > nameFontMin + 0.05;
      final canField = fieldFontSize > fieldFontMin + 0.05;
      if (!canName && !canField) break;
      if (canName) {
        nameFontSize = math.max(nameFontMin, nameFontSize * 0.94);
      }
      if (canField) {
        fieldFontSize = math.max(fieldFontMin, fieldFontSize * 0.96);
      }
    }

    // Pin first name ink to QR top and last meta ink to QR bottom.
    // Brand→TL use equal *layout* steps (same baseline rhythm) — ink-to-ink
    // gaps look uneven when a line has descenders (e.g. "y" in Harvey).
    // Name→Brand gets a slightly larger visual gap than that meta step.
    final allPainters = [...namePainters, ...metaPainters];
    final nameCount = namePainters.length;
    final metaCount = metaPainters.length;
    final inks = <(double, double)>[
      for (final p in allPainters) await _inkRows(p),
    ];
    final qrBottom = qrY + qrSize;
    final paintYs = List<double>.filled(allPainters.length, 0.0);

    // Name block: first glyph top on the QR top; wrapped name lines share
    // one stride (same font size → equal layout tops).
    if (nameCount > 0) {
      paintYs[0] = qrY - inks[0].$1;
      if (nameCount > 1) {
        final nameStride = namePainters[0].height;
        for (var i = 1; i < nameCount; i++) {
          paintYs[i] = paintYs[0] + i * nameStride;
        }
      }
    }
    final nameInkBottom = nameCount == 0
        ? qrY
        : paintYs[nameCount - 1] + inks[nameCount - 1].$2;

    if (metaCount == 1) {
      paintYs[nameCount] = qrBottom - inks[nameCount].$2;
    } else if (metaCount > 1) {
      // Equal paintY step ⇒ equal baselines for the shared meta style.
      // Keep name→Brand only *slightly* larger than meta leading so Brand→TL
      // gets enough stride (a big name gap was crushing Model under Harvey's y).
      final inkTop0 = inks[nameCount].$1;
      final inkBottomLast = inks[nameCount + metaCount - 1].$2;
      final yLast = qrBottom - inkBottomLast;
      final available = qrBottom - nameInkBottom;
      // Modest name bump — most of [available] goes to even meta leading.
      var nameToMeta = math.min(
        math.max(minGapFloor * 1.8, imageHeight * 0.055),
        available * 0.18,
      );
      var y0 = nameInkBottom + nameToMeta - inkTop0;
      if (yLast <= y0 + (metaCount - 1)) {
        // Not enough room for the bump — fall back to equal split.
        nameToMeta = math.max(0.0, available * 0.12);
        y0 = nameInkBottom + nameToMeta - inkTop0;
      }
      if (yLast <= y0) {
        final packStep = metaPainters[0].height;
        for (var i = 0; i < metaCount; i++) {
          paintYs[nameCount + i] =
              yLast - (metaCount - 1 - i) * packStep;
        }
      } else {
        final step = (yLast - y0) / (metaCount - 1);
        for (var i = 0; i < metaCount; i++) {
          paintYs[nameCount + i] = y0 + i * step;
        }
      }
    }

    return _canvasLabelToPng(
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      rightPad: rightMargin,
      paint: (canvas) {
        for (var i = 0; i < allPainters.length; i++) {
          allPainters[i].paint(canvas, Offset(leftMargin, paintYs[i]));
        }
        _paintQr(
          canvas,
          qrImage: qrImage,
          moduleCount: qrModuleCount,
          modulePx: qrModulePixel,
          originX: qrX,
          originY: qrY,
        );
      },
    );
  }

  /// Print 18mm tool-tag sticker (holder tags). Optional [lbh]/[tl] fill the blanks.
  static Future<void> printToolTagLabel({
    required String toolName,
    required String toolId,
    String? lbh,
    String? tl,
    String? brand,
    String? modelNumber,
    String? binCode,
  }) async {
    final height = await preferredLabelHeightPx(tapeHeightMm: tapeHeightMm18);
    final pngBytes = await generateToolTagLabelImage(
      toolName: toolName,
      toolId: toolId,
      lbh: lbh,
      tl: tl,
      brand: brand,
      modelNumber: modelNumber,
      binCode: binCode,
      height: height,
    );
    await sendLabelPng(
      pngBytes,
      jobName: 'tool-tag',
      tapeHeightMm: tapeHeightMm18,
      lengthMm: targetToolTagLengthMm,
    );
  }

  /// QR payload for a material piece — stable id, not human length text.
  static String materialPieceQrPayload(String pieceId) => 'dharma://piece/$pieceId';

  /// Rightmost non-white x in [image], or -1 if blank.
  static int _contentMaxX(img.Image image) {
    var maxX = -1;
    for (var y = 0; y < image.height; y++) {
      for (var x = image.width - 1; x > maxX; x--) {
        final p = image.getPixel(x, y);
        if (p.r < 250 || p.g < 250 || p.b < 250) {
          maxX = x;
          break;
        }
      }
    }
    return maxX;
  }

  /// Material piece label + QR = piece id.
  /// Typical: identity / REM / P-code / optional LOT (after P).
  /// Identity + REM are bold; P-code + LOT are regular and one size smaller.
  static Future<Uint8List> generateMaterialLabelImage({
    required String line1,
    required String line2,
    String? heatLotLine,
    required String codeLine,
    required String pieceId,
    int? width,
    int? height,
  }) async {
    const leftMargin = 12.0;
    const rightMargin = 14;
    const qrVerticalMargin = 2;
    const primaryFontSize = 66.0;
    const metaFontSize = 52.0;
    const lineGap = 2.0;
    const maxChars = 34;

    final imageHeight = height ?? labelHeightPx;
    final qrMaxSide = imageHeight - 2 * qrVerticalMargin;

    final qrData = materialPieceQrPayload(pieceId);
    final qrCode = QrCode.fromData(
      data: qrData,
      errorCorrectLevel: QrErrorCorrectLevel.L,
    );
    final qrImage = QrImage(qrCode);
    final qrModuleCount = qrImage.moduleCount;
    final qrModulePixel = (qrMaxSide / qrModuleCount).floor().clamp(1, 40);
    final qrSize = qrModuleCount * qrModulePixel;
    // Text must not crowd the QR: scanners need a blank quiet zone of a few
    // modules beside it, and the label reads better with clear separation.
    final gap = math.max(24.0, 3.0 * qrModulePixel);
    final qrY = (imageHeight - qrSize) / 2;

    String trimLine(String s) {
      final t = s.trim();
      if (t.length <= maxChars) return t;
      return '${t.substring(0, maxChars - 1)}…';
    }

    final primary = [
      trimLine(line1),
      trimLine(line2),
    ];
    final meta = <String>[
      trimLine(codeLine),
      if (heatLotLine != null && heatLotLine.trim().isNotEmpty)
        trimLine(heatLotLine),
    ];

    // Reserve space for gap + QR so long identity lines never shove the QR
    // off the right edge of the bitmap (that showed up as a cut-off code).
    final reserved = leftMargin + gap + qrSize + rightMargin;
    final textMax = math.max(40.0, maxLabelWidthPx - reserved);

    final painters = <TextPainter>[
      for (final l in primary)
        _labelTextPainter(
          l,
          fontSize: primaryFontSize,
          weight: FontWeight.w700,
        )..layout(maxWidth: textMax),
      for (final l in meta)
        _labelTextPainter(
          l,
          fontSize: metaFontSize,
          weight: FontWeight.w400,
        )..layout(maxWidth: textMax),
    ];

    var textCol = 40.0;
    var textBlockH = 0.0;
    for (var i = 0; i < painters.length; i++) {
      final p = painters[i];
      if (p.width > textCol) textCol = p.width;
      textBlockH += p.height;
      if (i < painters.length - 1) textBlockH += lineGap;
    }

    final computedWidth =
        (leftMargin + textCol + gap + qrSize + rightMargin).ceil();
    final imageWidth = width ?? computedWidth;
    // Vertically center the text block on the tape.
    final textTop =
        ((imageHeight - textBlockH) / 2).clamp(0.0, imageHeight.toDouble());

    return _canvasLabelToPng(
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      rightPad: rightMargin,
      paint: (canvas) {
        var y = textTop;
        for (final p in painters) {
          p.paint(canvas, Offset(leftMargin, y));
          y += p.height + lineGap;
        }
        _paintQr(
          canvas,
          qrImage: qrImage,
          moduleCount: qrModuleCount,
          modulePx: qrModulePixel,
          originX: leftMargin + textCol + gap,
          originY: qrY,
        );
      },
    );
  }



  /// Fixed-length bag labels for packing small part bags.
  static const double targetBagLabelLengthMm = 50;

  static String _clipLineToWidth(String text, double fontSize, double maxWidth) {
    final t = text.trim();
    if (t.isEmpty) return '';
    if (_measureLabelLine(t, fontSize) <= maxWidth) return t;
    var out = t;
    while (out.length > 1 && _measureLabelLine('$out…', fontSize) > maxWidth) {
      out = out.substring(0, out.length - 1);
    }
    return '$out…';
  }

  /// Generate a fixed-format bag label with up to four left-aligned lines.
  static Future<Uint8List> generateBagLabelImage({
    required List<String> lines,
    int? width,
    int? height,
  }) async {
    final imageHeight = height ?? labelHeightPx;
    final imageWidth = width ??
        math.max(80, (imageHeight * targetBagLabelLengthMm / tapeHeightMm18).round());
    final s = imageHeight / labelHeightPx;
    final leftMargin = math.max(6.0, 14.0 * s);
    final rightMargin = math.max(6.0, 14.0 * s);
    final topPad = math.max(2.0, imageHeight * 0.05);
    final lineGap = math.max(2.0, imageHeight * 0.03);
    final fontSize = math.max(14.0, imageHeight * 0.14);
    final textMax = math.max(24.0, imageWidth - leftMargin - rightMargin);

    final normalized = [
      for (var i = 0; i < 4; i++) i < lines.length ? lines[i] : '',
    ];

    final painters = <TextPainter>[];
    for (final raw in normalized) {
      final line = _clipLineToWidth(raw, fontSize, textMax);
      final p = TextPainter(
        text: TextSpan(text: line, style: _binLabelTextStyle(fontSize)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: textMax);
      painters.add(p);
    }

    return _canvasLabelToPng(
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      rightPad: rightMargin.round(),
      paint: (canvas) {
        var y = topPad;
        for (final p in painters) {
          p.paint(canvas, Offset(leftMargin, y));
          y += p.height + lineGap;
        }
      },
    );
  }

  static Future<void> printBagLabel({
    required String partNumber,
    required String quantity,
    String? material,
    String? po,
    bool includePartNumber = true,
    bool includeQuantity = true,
    bool includeMaterial = false,
    bool includePo = false,
  }) async {
    final lines = <String>[];
    if (includePartNumber) lines.add('Part number: ${partNumber.trim()}');
    if (includeQuantity) lines.add('QTY: ${quantity.trim()}');
    if (includeMaterial) lines.add('Material: ${(material ?? '').trim()}');
    if (includePo) lines.add('PO: ${(po ?? '').trim()}');
    if (lines.isEmpty) lines.add('Part number: ${partNumber.trim()}');

    final height = await preferredLabelHeightPx(tapeHeightMm: tapeHeightMm18);
    final pngBytes = await generateBagLabelImage(
      lines: lines,
      height: height,
    );
    await sendLabelPng(
      pngBytes,
      jobName: 'bag-label',
      tapeHeightMm: tapeHeightMm18,
      lengthMm: targetBagLabelLengthMm,
    );
  }
  static Future<void> printMaterialLabel({
    required String line1,
    required String line2,
    String? heatLotLine,
    required String codeLine,
    required String pieceId,
    String jobName = 'material',
    int copies = 1,
    bool halfCut = true,
  }) async {
    final pngBytes = await generateMaterialLabelImage(
      line1: line1,
      line2: line2,
      heatLotLine: heatLotLine,
      codeLine: codeLine,
      pieceId: pieceId,
    );
    await sendLabelPng(
      pngBytes,
      jobName: jobName,
      copies: copies,
      halfCut: halfCut,
    );
  }

  /// DEBUG: Export a sample label PNG to disk so it can be inspected without printing.
  /// Writes `sample_label.png` into the platform's documents directory and returns the full path.
  static Future<String> exportSampleLabelPng({
    required String toolName,
    required String binCode,
  }) async {
    final bytes =
        await generateLabelImage(toolName: toolName, binCode: binCode);
    final path = await _channel.invokeMethod<String>('exportLabelPng', {
      'imageBytes': bytes.toList(),
      'toolName': toolName,
      'binCode': binCode,
    });
    return path ?? '';
  }
}
