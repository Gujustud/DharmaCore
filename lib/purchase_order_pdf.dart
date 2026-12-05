import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'packing_slip_pdf.dart' show PackingSlipCompany;

class PurchaseOrderPdfLine {
  PurchaseOrderPdfLine({
    required this.quantity,
    required this.description,
    this.unitPrice,
  });

  final num quantity;
  final String description;
  final double? unitPrice;
}

class PurchaseOrderPdfData {
  PurchaseOrderPdfData({
    required this.poNumber,
    required this.poDate,
    required this.supplierLines,
    required this.jobLabel,
    required this.shipTo,
    required this.notes,
    required this.lines,
  });

  final String poNumber;
  final DateTime poDate;
  final List<String> supplierLines;
  final String jobLabel;
  final String shipTo;
  final String notes;
  final List<PurchaseOrderPdfLine> lines;
}

Future<Uint8List> buildPurchaseOrderPdf(PurchaseOrderPdfData data) async {
  final logoBytes = await rootBundle.load('assets/ss_cadcam_logo.png');
  final logo = pw.MemoryImage(logoBytes.buffer.asUint8List());
  final dateFmt = DateFormat('MMM d, yyyy');
  final baseData = await rootBundle.load('fonts/NotoSans-Regular.ttf');
  final boldData = await rootBundle.load('fonts/NotoSans-Bold.ttf');
  final base = pw.Font.ttf(baseData);
  final bold = pw.Font.ttf(boldData);
  final theme = pw.ThemeData.withFont(base: base, bold: bold);

  final doc = pw.Document(
    title: data.poNumber,
    author: PackingSlipCompany.name,
    theme: theme,
  );

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.letter,
      margin: const pw.EdgeInsets.all(0.6 * PdfPageFormat.inch),
      theme: theme,
      build: (context) => [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'PURCHASE ORDER',
                    style: pw.TextStyle(
                      fontSize: 18,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 6),
                  pw.Text(
                    PackingSlipCompany.name,
                    style: pw.TextStyle(
                      fontSize: 11,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  for (final line in PackingSlipCompany.addressLines)
                    pw.Text(line, style: const pw.TextStyle(fontSize: 10)),
                  pw.Text(
                    PackingSlipCompany.phone,
                    style: const pw.TextStyle(fontSize: 10),
                  ),
                  pw.Text(
                    PackingSlipCompany.email,
                    style: const pw.TextStyle(fontSize: 10),
                  ),
                ],
              ),
            ),
            pw.SizedBox(
              width: 110,
              child: pw.Image(logo, height: 48),
            ),
          ],
        ),
        pw.SizedBox(height: 18),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'Supplier',
                    style: pw.TextStyle(
                      fontSize: 10,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  if (data.supplierLines.isEmpty)
                    pw.Text('—', style: const pw.TextStyle(fontSize: 11))
                  else
                    for (final line in data.supplierLines)
                      pw.Text(line, style: const pw.TextStyle(fontSize: 11)),
                ],
              ),
            ),
            pw.SizedBox(
              width: 200,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  _meta('PO #', data.poNumber),
                  _meta('Date', dateFmt.format(data.poDate)),
                  if (data.jobLabel.isNotEmpty) _meta('Job', data.jobLabel),
                ],
              ),
            ),
          ],
        ),
        if (data.shipTo.trim().isNotEmpty) ...[
          pw.SizedBox(height: 12),
          pw.Text(
            'Ship to',
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.Text(data.shipTo.trim(), style: const pw.TextStyle(fontSize: 11)),
        ],
        pw.SizedBox(height: 16),
        pw.TableHelper.fromTextArray(
          headers: const ['Qty', 'Description', 'Unit'],
          data: [
            for (final line in data.lines)
              [
                '${line.quantity}',
                line.description,
                line.unitPrice == null
                    ? ''
                    : line.unitPrice!.toStringAsFixed(2),
              ],
          ],
          headerStyle: pw.TextStyle(
            fontWeight: pw.FontWeight.bold,
            fontSize: 10,
          ),
          cellStyle: const pw.TextStyle(fontSize: 10),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
          cellAlignments: {
            0: pw.Alignment.centerLeft,
            1: pw.Alignment.centerLeft,
            2: pw.Alignment.centerRight,
          },
          columnWidths: {
            0: const pw.FixedColumnWidth(50),
            1: const pw.FlexColumnWidth(4),
            2: const pw.FixedColumnWidth(60),
          },
          border: pw.TableBorder.all(color: PdfColors.grey600, width: 0.4),
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        ),
        if (data.notes.trim().isNotEmpty) ...[
          pw.SizedBox(height: 16),
          pw.Text(
            'Notes',
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.Text(data.notes.trim(), style: const pw.TextStyle(fontSize: 10)),
        ],
      ],
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          'Page ${context.pageNumber}/${context.pagesCount}',
          style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
        ),
      ),
    ),
  );

  return doc.save();
}

pw.Widget _meta(String label, String value) {
  return pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 4),
    child: pw.RichText(
      text: pw.TextSpan(
        children: [
          pw.TextSpan(
            text: '$label: ',
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
          pw.TextSpan(
            text: value,
            style: const pw.TextStyle(fontSize: 10),
          ),
        ],
      ),
    ),
  );
}
